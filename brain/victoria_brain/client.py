#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import copy
import itertools
import json
import logging
import os
import queue
import re
import secrets
import shutil
import socket
import subprocess
import threading
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Dict, Optional

from .config import AppConfig, normalize_provider_name, validate_llm_update
from .engine import AssistantEngine
from .i18n import t
from .protocol import IPCMessage
from .setup_portal import SetupPortalServer
from .smarthome.live import HomeAssistantLiveClient, device_payload
from .speech import BaseSTTEngine, BaseTTSEngine
from .speech.vad import SileroVADListener, SileroVADUnavailable
from .timers import AlarmScheduler, format_duration
from .wake import (
    SherpaWakeWordListener,
    WakePhraseMatcher,
    WakeWordListener,
    WakeWordUnavailable,
    enrollment_prompts_for,
    resolve_sherpa_kws_dir,
    resolve_wake_model,
)

logger = logging.getLogger(__name__)


class DaemonClient:
    def __init__(
        self,
        engine: AssistantEngine,
        host: str = "127.0.0.1",
        port: int = 48123,
        auth_token: Optional[str] = None,
        tts_engine: Optional[BaseTTSEngine] = None,
        stt_engine: Optional[BaseSTTEngine] = None,
        config: Optional[AppConfig] = None,
    ):
        self.engine = engine
        self.host = host
        self.port = port
        self.auth_token = (
            auth_token
            or (config.daemon.auth_token if config and config.daemon else None)
            or os.environ.get("VICTORIA_AUTH_TOKEN", "")
        )
        self.tts_engine = tts_engine
        self.stt_engine = stt_engine
        self.config = config
        self._sock: Optional[socket.socket] = None
        self._send_lock = threading.Lock()
        self._wake_lock = threading.Lock()
        self._tts_queue: queue.PriorityQueue[tuple[int, int, Optional[str]]] = (
            queue.PriorityQueue()
        )
        self._tts_seq = itertools.count()
        self._tts_worker_thread: Optional[threading.Thread] = None
        self._tts_worker_lock = threading.Lock()
        self._tts_stream_seq = itertools.count(1)
        self._tts_chunk_done = threading.Event()
        self._tts_has_more_chunks = False
        self._wake_partial_buf = bytearray()
        self._wake_partial_frames = 0
        self._ipc_executor = ThreadPoolExecutor(
            max_workers=3, thread_name_prefix="victoria-ipc"
        )
        self._utterance_executor = ThreadPoolExecutor(
            max_workers=1, thread_name_prefix="victoria-utterance"
        )
        self._spotify_pause_lock = threading.Lock()
        self._spotify_paused_for_assistant = False
        self._pulse_ducked = False
        self._pulse_socket = "/run/victoria-pulse/native"
        self._suppress_spotify_resume = False
        self._spotify_pause_gen = 0
        self._last_suppressed_gen = 0
        self._config_lock = threading.Lock()
        self._oauth_lock = threading.Lock()
        self._oauth_stop = threading.Event()
        self._oauth_poll_stop: Optional[threading.Event] = None
        self._oauth_generation = 0
        self._media_status_lock = threading.Lock()
        self._media_status_inflight = False
        self._download_lock = threading.Lock()
        self._active_downloads: set[str] = set()
        self._usb_import_lock = threading.Lock()
        self._ota_lock = threading.Lock()
        self._setup_portal: Optional[SetupPortalServer] = None
        self._wake_listener: Optional[WakeWordListener] = None
        self._vad_listener: Optional[SileroVADListener] = None
        self._phrase_matcher: Optional[WakePhraseMatcher] = None
        self._phrase_gate = False
        self._wake_pending = False
        self._wake_pending_at = 0.0
        self._utterance_buffer: list[str] = []
        self._followup_until = 0.0
        self._followup_timer: Optional[threading.Timer] = None
        self._continue_conversation = False
        self._last_wake_prompt_at = 0.0
        self._utterance_busy = False
        self._continuation_pending = False
        self._partial_busy = False
        self._last_partial_text = ""
        self._listen_gen = 0
        self._tts_gen = 0
        self._wake_timeout_timer: Optional[threading.Timer] = None
        self._enroll_prompts: list[tuple[str, str]] = []
        self._enroll_step = 0

        self._running = False
        self._stopped = False
        self._thread: Optional[threading.Thread] = None
        self._media_poll_stop = threading.Event()
        self._media_poll_thread: Optional[threading.Thread] = None
        self._last_media_sig: Optional[tuple] = None
        self._last_media_sent_at: float = 0.0

        db = getattr(self.engine, "db", None)
        self._alarm_scheduler: Optional[AlarmScheduler] = (
            AlarmScheduler(db=db, on_due=self._on_alarm_due) if db else None
        )

        self._ha_live: Optional[HomeAssistantLiveClient] = self._build_ha_live()
        if self.config is not None and hasattr(self.engine, "kodi_enabled_fn"):
            self.engine.kodi_enabled_fn = lambda: bool(
                self.config and self.config.kodi.enabled
            )

    def _build_ha_live(self) -> Optional[HomeAssistantLiveClient]:
        if (
            self.config
            and self.config.smarthome.provider == "homeassistant"
            and self.config.smarthome.ha_token
        ):
            return HomeAssistantLiveClient(
                base_url=self.config.smarthome.ha_url,
                token=self.config.smarthome.ha_token,
                on_state=self._on_ha_state,
                on_connected=self._on_ha_connected,
            )
        return None

    def _restart_ha_live(self) -> None:
        with self._config_lock:
            if self._ha_live:
                self._ha_live.stop()
            self._ha_live = self._build_ha_live()
            if self._ha_live and self._sock is not None:
                self._ha_live.start()

    def start(self, auto_reconnect: bool = True) -> None:
        self._running = True
        self._thread = threading.Thread(
            target=self._run_loop, args=(auto_reconnect,), daemon=True
        )
        self._thread.start()

    def stop(self) -> None:
        self._running = False
        self._stopped = True
        self._oauth_stop.set()
        with self._oauth_lock:
            if self._oauth_poll_stop is not None:
                self._oauth_poll_stop.set()
        self._stop_media_poller()
        self._stop_setup_portal()
        self._stop_wake_word()
        if self._alarm_scheduler:
            self._alarm_scheduler.stop()
        if self._ha_live:
            self._ha_live.stop()
        spotify = getattr(self.engine, "spotify_client", None)
        if spotify is not None and hasattr(spotify, "close"):
            try:
                spotify.close()
            except Exception:
                logger.debug("Failed to close Spotify client", exc_info=True)
        hooks = getattr(getattr(self.engine, "hooks", None), "_hooks", None)
        if hooks:
            for hook in hooks:
                player = getattr(hook, "player", None)
                if player is not None and hasattr(player, "stop"):
                    try:
                        player.stop()
                    except Exception:
                        logger.debug("Failed to stop media player", exc_info=True)
        with self._wake_lock:
            if self._wake_timeout_timer is not None:
                self._wake_timeout_timer.cancel()
                self._wake_timeout_timer = None
        with self._tts_worker_lock:
            if (
                self._tts_worker_thread is not None
                and self._tts_worker_thread.is_alive()
            ):
                self._tts_queue.put((0, next(self._tts_seq), None, self._tts_gen))
        self._ipc_executor.shutdown(wait=False)
        self._utterance_executor.shutdown(wait=False)
        if self._sock:
            try:
                self._sock.close()
            except OSError:
                pass

    def _run_loop(self, auto_reconnect: bool) -> None:
        while self._running:
            try:
                self._sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                self._sock.connect((self.host, self.port))
                payload = {"client": "victoria-brain"}
                if self.auth_token:
                    payload["auth_token"] = self.auth_token
                self._send_message(IPCMessage("client_hello", payload))
                self._send_device_list()
                self._send_timers()
                self._start_wake_word()
                if self._alarm_scheduler:
                    self._alarm_scheduler.start()
                if self._ha_live:
                    self._ha_live.start()
                if (
                    self.config
                    and os.path.exists("/etc/systemd/system/victoria-webhost.service")
                    and (
                        self.config.webhost.enabled
                        or self.config.webhost.sftp_enabled
                        or self.config.webhost.developer_ssh_enabled
                    )
                ):
                    threading.Thread(
                        target=self._sync_webhost_service, daemon=True
                    ).start()
                self._start_media_poller()
                self._read_stream(self._sock)
            except (ConnectionRefusedError, OSError):
                if not auto_reconnect or not self._running:
                    break
                time.sleep(1.0)
            finally:
                self._stop_media_poller()
                self._stop_wake_word()
                if self._ha_live:
                    self._ha_live.stop()
                if self._sock:
                    try:
                        self._sock.close()
                    except OSError:
                        pass
                    self._sock = None

    def _send_message(self, msg: IPCMessage) -> None:
        sock = self._sock
        if sock:
            try:
                with self._send_lock:
                    sock.sendall(msg.to_line())
            except OSError:
                pass

    def _send_device_list(self) -> None:
        db = getattr(self.engine, "db", None)
        if db is None:
            return
        try:
            devices = db.list_devices()
        except Exception:
            logger.warning(
                "Failed to list smart home devices for GUI sync", exc_info=True
            )
            return
        self._send_message(IPCMessage("device_list", {"devices": devices}))

    def _on_ha_state(
        self, entity_id: str, state: str, attributes: Dict[str, Any]
    ) -> None:
        db = getattr(self.engine, "db", None)
        if db is None:
            return
        payload = device_payload(entity_id, state, attributes)
        if payload is None:
            return

        existed = db.get_device(entity_id) is not None
        try:
            db.upsert_device(
                device_id=payload["id"],
                name=payload["name"],
                device_type=payload["device_type"],
                state=payload["state"],
                room=payload["room"],
                attributes=payload["attributes"],
            )
        except Exception:
            logger.warning(
                "Failed to persist Home Assistant state for %s",
                entity_id,
                exc_info=True,
            )
            return

        if existed:
            self._send_message(
                IPCMessage(
                    "device_state_changed",
                    {
                        "id": entity_id,
                        "state": payload["state"],
                        "attributes": payload["attributes"],
                    },
                )
            )
        else:
            self._send_device_list()

    def _on_ha_connected(self) -> None:
        threading.Thread(target=self._sync_ha_devices, daemon=True).start()

    def _sync_ha_devices(self) -> None:
        manager = getattr(self.engine, "smarthome_manager", None)
        db = getattr(self.engine, "db", None)
        if manager is None or db is None:
            return
        try:
            devices = manager.list_devices()
        except Exception:
            logger.warning("Failed to sync Home Assistant devices", exc_info=True)
            return

        rows = [
            {
                "device_id": device.id,
                "name": device.name,
                "device_type": str(device.device_type),
                "state": device.state,
                "room": device.room,
                "attributes": device.attributes,
            }
            for device in devices
        ]
        try:
            db.upsert_devices(rows)
        except Exception:
            logger.warning(
                "Failed to persist Home Assistant devices",
                exc_info=True,
            )
        self._send_device_list()

    def _apply_device_command(self, payload: Dict[str, Any]) -> None:
        manager = getattr(self.engine, "smarthome_manager", None)
        if manager is None or not manager.is_configured:
            return
        device_id = str(payload.get("device_id", "")).strip()
        state = str(payload.get("state", "")).strip().lower()
        if not device_id or not state:
            return
        brightness = payload.get("brightness")
        if brightness is not None:
            try:
                brightness = int(brightness)
            except (TypeError, ValueError):
                brightness = None
        if not manager.set_device_state(device_id, state, brightness=brightness):
            logger.warning(
                "Direct smart home command failed for %s -> %s", device_id, state
            )
            return
        self._send_device_list()

    def _handle_media_command(self, action: str) -> None:
        client = getattr(self.engine, "spotify_client", None)
        if client is None or not getattr(client, "is_configured", False):
            return
        try:
            if action in ("play", "resume"):
                client.resume()
            elif action == "pause":
                client.pause()
            elif action == "next":
                client.next_track()
            elif action == "previous":
                client.previous_track()
            else:
                return
        except Exception:
            logger.warning("Media command failed: %s", action, exc_info=True)
            return
        self._send_media_status()

    def _handle_timer_command(self, payload: Dict[str, Any]) -> None:
        db = getattr(self.engine, "db", None)
        if db is None:
            return
        action = str(payload.get("action", "")).strip().lower()
        if action == "set":
            try:
                seconds = int(payload.get("seconds") or 0)
            except (TypeError, ValueError):
                return
            if seconds <= 0:
                return
            lang = "en"
            if self.config and getattr(self.config, "i18n", None):
                lang = self.config.i18n.default_language or "en"
            db.add_alarm(
                label=format_duration(seconds, lang),
                trigger_at=time.time() + seconds,
            )
            if self._alarm_scheduler:
                self._alarm_scheduler.notify()
        elif action == "cancel":
            try:
                alarm_id = int(payload.get("id") or 0)
            except (TypeError, ValueError):
                return
            if alarm_id <= 0:
                return
            db.update_alarm_status(alarm_id, "cancelled")
            if self._alarm_scheduler:
                self._alarm_scheduler.notify()
        else:
            return
        self._send_timers()

    def _send_timers(self) -> None:
        db = getattr(self.engine, "db", None)
        if db is None:
            return
        try:
            alarms = db.get_pending_alarms()
        except Exception:
            logger.warning("Failed to list active timers", exc_info=True)
            return
        timers = [
            {
                "id": alarm["id"],
                "label": alarm["label"],
                "trigger_at": alarm["trigger_at"],
            }
            for alarm in alarms
        ]
        self._send_message(IPCMessage("timer_update", {"timers": timers}))

    def _send_media_status(self) -> None:
        client = getattr(self.engine, "spotify_client", None)
        if client is None:
            return
        with self._media_status_lock:
            if self._media_status_inflight:
                return
            self._media_status_inflight = True
        try:
            state = client.get_playback_state()
        except Exception:
            logger.warning("Failed to read Spotify playback state", exc_info=True)
            return
        finally:
            with self._media_status_lock:
                self._media_status_inflight = False
        self._emit_media_state(state)

    def _emit_media_state(self, state: Any) -> None:
        track = getattr(state, "current_track", None)
        self._last_media_sig = (
            state.is_configured,
            state.is_playing,
            track.id if track else None,
            track.title if track else None,
            state.device_id,
            state.volume_percent,
        )
        self._last_media_sent_at = time.monotonic()
        self._send_message(IPCMessage("media_status", state.to_dict()))

    def _start_media_poller(self) -> None:
        self._stop_media_poller()
        stop_event = threading.Event()
        self._media_poll_stop = stop_event
        self._last_media_sig = None
        self._media_poll_thread = threading.Thread(
            target=self._poll_media_loop, args=(stop_event,), daemon=True
        )
        self._media_poll_thread.start()

    def _stop_media_poller(self) -> None:
        self._media_poll_stop.set()
        thread = self._media_poll_thread
        if thread and thread.is_alive() and thread is not threading.current_thread():
            thread.join(timeout=1.0)
        self._media_poll_thread = None

    def _poll_media_loop(self, stop_event: Optional[threading.Event] = None) -> None:
        ev = stop_event or self._media_poll_stop
        while self._running and not ev.is_set():
            client = getattr(self.engine, "spotify_client", None)
            if client is not None and getattr(client, "is_configured", False):
                try:
                    state = client.get_playback_state()
                    track = getattr(state, "current_track", None)
                    sig = (
                        state.is_configured,
                        state.is_playing,
                        track.id if track else None,
                        track.title if track else None,
                        state.device_id,
                        state.volume_percent,
                    )
                    now = time.monotonic()
                    elapsed = now - self._last_media_sent_at
                    if (
                        sig != self._last_media_sig
                        or (state.is_playing and elapsed >= 15.0)
                        or elapsed >= 60.0
                    ):
                        self._emit_media_state(state)
                except Exception:
                    logger.debug("Spotify background poll failed", exc_info=True)
            ev.wait(5.0)

    def _start_wake_word(self) -> None:
        self._stop_wake_word(send_disable=False)
        if not self.config or not self.config.wake.enabled:
            return

        wake = self.config.wake
        phrase = (wake.phrase or "").strip()
        extra_aliases: list[str] = []
        if phrase:
            db = getattr(self.engine, "db", None)
            if db is not None:
                raw_aliases = db.get_setting("wake_aliases")
                if raw_aliases:
                    try:
                        parsed_aliases = json.loads(raw_aliases)
                        if isinstance(parsed_aliases, list):
                            extra_aliases = [str(a) for a in parsed_aliases if a]
                    except json.JSONDecodeError:
                        pass
            self._phrase_matcher = WakePhraseMatcher(
                phrase, extra_aliases=extra_aliases
            )

        if (
            wake.engine in ("sherpa", "sherpa_onnx", "auto")
            and self.config.audio.sample_rate == 16000
        ):
            sherpa_dir = resolve_sherpa_kws_dir(wake.model_path)
            if sherpa_dir:
                sherpa_phrases: list[str] = []
                if phrase:
                    sherpa_phrases.append(phrase)
                sherpa_phrases.extend(extra_aliases)
                if not sherpa_phrases:
                    sherpa_phrases.append("Hey Victoria")
                sherpa_threshold = (
                    0.45 if wake.engine == "auto" else float(wake.threshold)
                )
                try:
                    self._wake_listener = SherpaWakeWordListener(
                        model_dir=sherpa_dir,
                        phrases=sherpa_phrases,
                        threshold=sherpa_threshold,
                        on_detect=self._on_wake_word,
                    )
                except WakeWordUnavailable as exc:
                    logger.warning(
                        "Sherpa KWS unavailable (%s); falling back to openWakeWord",
                        exc,
                    )
                else:
                    self._send_message(IPCMessage("wake_monitor", {"enabled": True}))
                    return

        if wake.engine in ("openwakeword", "auto"):
            resolved_model = resolve_wake_model(phrase, wake.model_path)
            if self.config.audio.sample_rate != 16000:
                logger.warning(
                    "Wake word requires 16000 Hz audio (configured: %d); "
                    "using transcript phrase gate",
                    self.config.audio.sample_rate,
                )
            elif not resolved_model:
                logger.info(
                    "No ONNX wake model matches '%s'; using transcript phrase gate",
                    phrase,
                )
            else:
                try:
                    self._wake_listener = WakeWordListener(
                        model_path=resolved_model,
                        threshold=wake.threshold,
                        on_detect=self._on_wake_word,
                    )
                except WakeWordUnavailable as exc:
                    logger.warning(
                        "Wake word model unavailable (%s); using transcript "
                        "phrase gate for '%s'",
                        exc,
                        phrase,
                    )
                else:
                    self._send_message(IPCMessage("wake_monitor", {"enabled": True}))
                    return

        if self._phrase_matcher is None:
            logger.warning(
                "Wake word is enabled but no model or phrase is configured; "
                "wake gating is disabled"
            )
            return
        self._phrase_gate = True
        logger.info("Wake phrase gate enabled for '%s'", phrase)
        if self.config.audio.sample_rate == 16000:
            try:
                self._vad_listener = SileroVADListener(
                    on_start=self._on_vad_start,
                    on_utterance=self._on_vad_utterance,
                    on_partial=self._on_vad_partial,
                    silence_frames=max(15, min(35, self.config.audio.silence_frames)),
                    partial_interval_frames=self._desired_partial_interval_frames(),
                )
            except SileroVADUnavailable as exc:
                logger.info(
                    "Silero VAD unavailable (%s); using daemon energy trigger",
                    exc,
                )
            else:
                self._send_message(IPCMessage("wake_monitor", {"enabled": True}))

    def _desired_partial_interval_frames(self) -> int:
        # ~1.45s live updates to stay within cloud STT rate limits without stalling CPU.
        return 45 if getattr(self.stt_engine, "uses_cloud", False) else 48

    def _on_vad_start(self) -> None:
        with self._wake_lock:
            manual = self._wake_pending and not self._enroll_prompts
        if manual:
            self._send_message(
                IPCMessage(
                    "trigger_detected",
                    {"trigger_type": "silero_vad", "confidence": 1.0},
                )
            )

    def _on_vad_partial(self, pcm_bytes: bytes) -> None:
        if (
            self._partial_busy
            or self._utterance_busy
            or self._enroll_prompts
            or self.stt_engine is None
            or not hasattr(self.stt_engine, "transcribe_bytes_partial")
        ):
            return
        with self._wake_lock:
            active_listen = (
                self._wake_pending or time.monotonic() <= self._followup_until
            )
            gen = self._listen_gen
        if not active_listen:
            return
        self._partial_busy = True
        threading.Thread(
            target=self._run_vad_partial,
            args=(pcm_bytes, gen),
            daemon=True,
        ).start()

    def _run_vad_partial(self, pcm_bytes: bytes, gen: int) -> None:
        try:
            text = self.stt_engine.transcribe_bytes_partial(pcm_bytes)  # type: ignore[union-attr]
            text = (text or "").strip()
            if not text or text == self._last_partial_text:
                return
            with self._wake_lock:
                if gen != self._listen_gen:
                    return
                active_listen = (
                    self._wake_pending or time.monotonic() <= self._followup_until
                )
            if not active_listen or self._utterance_busy:
                return
            self._last_partial_text = text
            self._send_message(IPCMessage("partial_transcript", {"text": text}))
        finally:
            self._partial_busy = False

    def _on_vad_utterance(self, pcm_bytes: bytes, continuation: bool) -> None:
        self._last_partial_text = ""
        if (
            self._utterance_busy
            and not continuation
            and not self._continuation_pending
            and not self._wake_pending
            and not self._enroll_prompts
        ):
            logger.info("[INFO] Dropping overlapping utterance while busy")
            return
        self._continuation_pending = continuation
        self._utterance_executor.submit(
            self._run_vad_utterance, pcm_bytes, continuation
        )

    def _run_vad_utterance(self, pcm_bytes: bytes, continuation: bool) -> None:
        self._utterance_busy = True
        try:
            self._process_audio_utterance(
                pcm_bytes, continuation=continuation, pre_segmented=True
            )
        finally:
            self._utterance_busy = False

    def _stop_wake_word(self, send_disable: bool = True) -> None:
        if self._wake_listener is not None:
            self._wake_listener.stop()
            self._wake_listener = None
        if self._vad_listener is not None:
            self._vad_listener.stop()
            self._vad_listener = None
        self._phrase_matcher = None
        self._phrase_gate = False
        with self._wake_lock:
            self._wake_pending = False
            self._wake_pending_at = 0.0
            self._utterance_buffer = []
            self._followup_until = 0.0
        self._last_wake_gate_tts_at: Optional[float] = None
        self._enroll_prompts = []
        self._enroll_step = 0
        if send_disable and self._sock is not None:
            self._send_message(IPCMessage("wake_monitor", {"enabled": False}))

    def _start_wake_enroll(self, phrase: str) -> None:
        clean = phrase.strip()
        if clean and self.config:
            self.config.wake.phrase = clean
            self.config.save()
            self._start_wake_word()
        target = clean or (self.config.wake.phrase if self.config else "hey victoria")
        if self._phrase_matcher is None:
            self._phrase_matcher = WakePhraseMatcher(target)
        self._enroll_prompts = enrollment_prompts_for(target)
        self._enroll_step = 0
        self._send_message(
            IPCMessage(
                "wake_enroll_status",
                {
                    "step": 0,
                    "total": len(self._enroll_prompts),
                    "prompt": self._enroll_prompts[0][0],
                    "heard": "",
                    "learned_alias": "",
                    "done": False,
                },
            )
        )

    def _stop_wake_enroll(self) -> None:
        self._enroll_prompts = []
        self._enroll_step = 0

    def _handle_wake_enroll_sample(self, transcribed: str) -> None:
        if not self._enroll_prompts or self._enroll_step >= len(self._enroll_prompts):
            self._stop_wake_enroll()
            return
        total = len(self._enroll_prompts)
        prompt, suffix = self._enroll_prompts[self._enroll_step]
        learned = ""
        if transcribed and self._phrase_matcher is not None:
            alias = self._phrase_matcher.learn_alias_from_sample(
                transcribed, expected_suffix=suffix
            )
            if alias:
                learned = alias
                db = getattr(self.engine, "db", None)
                if db is not None:
                    existing: list[str] = []
                    raw = db.get_setting("wake_aliases")
                    if raw:
                        try:
                            parsed = json.loads(raw)
                            if isinstance(parsed, list):
                                existing = [str(a) for a in parsed if a]
                        except json.JSONDecodeError:
                            pass
                    if alias not in existing:
                        existing.append(alias)
                        db.set_setting("wake_aliases", json.dumps(existing))
        self._enroll_step += 1
        done = self._enroll_step >= total
        next_prompt = "" if done else self._enroll_prompts[self._enroll_step][0]
        if done:
            self._enroll_prompts = []
        self._send_message(
            IPCMessage(
                "wake_enroll_status",
                {
                    "step": self._enroll_step,
                    "total": total,
                    "prompt": next_prompt if not done else prompt,
                    "heard": transcribed,
                    "learned_alias": learned,
                    "done": done,
                },
            )
        )

    def _on_wake_word(self, confidence: float) -> None:
        self._continue_conversation = False
        self._cancel_tts_playback()
        with self._wake_lock:
            self._wake_pending = True
            self._wake_pending_at = time.monotonic()
            # A new utterance must not inherit a partial command.
            self._utterance_buffer = []
        self._send_message(
            IPCMessage("wake_detected", {"confidence": float(confidence)})
        )
        threading.Thread(target=self._pause_spotify_for_assistant, daemon=True).start()

    def _language(self) -> str:
        if self.config and getattr(self.config, "i18n", None):
            return self.config.i18n.default_language or "en"
        return "en"

    def _handle_voice_query(self, text: str, wake_triggered: bool = False) -> None:
        from .db import normalize_query

        if not normalize_query(text):
            self._send_message(IPCMessage("utterance_rejected", {}))
            self._resume_spotify_after_assistant()
            return

        with self._wake_lock:
            in_followup = time.monotonic() <= self._followup_until
            if in_followup:
                wake_triggered = True
                self._followup_until = 0.0

        if self._phrase_matcher is not None:
            remainder = self._phrase_matcher.extract(text)
            if remainder is not None:
                text = remainder
                self._pause_spotify_for_assistant()
                if not text.strip():
                    now_mono = time.monotonic()
                    with self._wake_lock:
                        self._followup_until = now_mono + 15.0
                        if self._followup_timer is not None:
                            self._followup_timer.cancel()
                        deadline = self._followup_until

                        def _on_followup_expired(
                            expected_deadline: float = deadline,
                        ) -> None:
                            with self._wake_lock:
                                if (
                                    self._followup_until != expected_deadline
                                    or self._wake_pending
                                ):
                                    return
                                self._followup_until = 0.0
                                self._followup_timer = None
                            self._resume_spotify_after_assistant()

                        self._followup_timer = threading.Timer(
                            15.5, _on_followup_expired
                        )
                        self._followup_timer.daemon = True
                        self._followup_timer.start()
                        recently_prompted = (now_mono - self._last_wake_prompt_at) < 4.0
                        if not recently_prompted:
                            self._last_wake_prompt_at = now_mono
                    if recently_prompted:
                        return
                    ack = (
                        "Tôi đang nghe."
                        if self._language().lower().startswith("vi")
                        else "Listening."
                    )
                    self._send_message(
                        IPCMessage(
                            "assistant_response",
                            {
                                "query": self._phrase_matcher.phrase or "hey",
                                "response": ack,
                                "source": "wake_prompt",
                                "latency_ms": 0.0,
                            },
                        )
                    )
                    if self.tts_engine:
                        self._enqueue_tts(ack, priority=0)
                    return
            elif self._phrase_gate and not wake_triggered:
                logger.info("Ignoring utterance without wake phrase: %s", text)
                phrase = self._phrase_matcher.phrase or "the wake phrase"
                response = t(
                    "errors.wake_phrase_required",
                    lang=self._language(),
                    phrase=phrase,
                )
                self._send_message(
                    IPCMessage(
                        "assistant_response",
                        {
                            "query": text,
                            "response": response,
                            "source": "wake_gate",
                            "latency_ms": 0.0,
                        },
                    )
                )
                return

        if wake_triggered:
            self._pause_spotify_for_assistant()
        text = text.strip()
        if not text:
            self._send_message(IPCMessage("utterance_rejected", {}))
            self._resume_spotify_after_assistant()
            return
        self._send_message(IPCMessage("utterance_transcribed", {"text": text}))
        self._process_and_reply(text)

    def _process_audio_utterance(
        self,
        audio_bytes: bytes,
        *,
        continuation: bool = False,
        pre_segmented: bool = False,
    ) -> None:
        with self._wake_lock:
            wake_triggered = self._wake_pending
            listen_gen = self._listen_gen
            if self._followup_timer is not None:
                self._followup_timer.cancel()
                self._followup_timer = None
        transcribed = ""
        if audio_bytes and self.stt_engine:
            try:
                if pre_segmented:
                    transcribed = self.stt_engine.transcribe_bytes(
                        audio_bytes, vad_filter=False
                    )
                else:
                    transcribed = self.stt_engine.transcribe_bytes(audio_bytes)
            except Exception:
                logger.warning("Failed to transcribe utterance", exc_info=True)
        with self._wake_lock:
            if self._listen_gen != listen_gen:
                return
        if self._enroll_prompts:
            with self._wake_lock:
                self._wake_pending = False
            self._handle_wake_enroll_sample(transcribed)
            return
        if continuation:
            with self._wake_lock:
                if transcribed:
                    self._utterance_buffer.append(transcribed)
                if len(self._utterance_buffer) < 4:
                    return
                transcribed = " ".join(self._utterance_buffer).strip()
                self._utterance_buffer = []
            if transcribed:
                with self._wake_lock:
                    self._wake_pending = False
                self._handle_voice_query(transcribed, wake_triggered=wake_triggered)
            return
        with self._wake_lock:
            if self._utterance_buffer:
                if transcribed:
                    self._utterance_buffer.append(transcribed)
                transcribed = " ".join(self._utterance_buffer).strip()
                self._utterance_buffer = []
        if transcribed:
            with self._wake_lock:
                self._wake_pending = False
            self._handle_voice_query(transcribed, wake_triggered=wake_triggered)
        else:
            with self._wake_lock:
                self._wake_pending = False
            self._send_message(IPCMessage("utterance_rejected", {}))
            self._resume_spotify_after_assistant()

    MAX_LINE_LENGTH = 5 * 1024 * 1024

    _ORDERED_IPC_TYPES = frozenset({"utterance_audio", "utterance_transcribed"})
    _ASYNC_IPC_TYPES = frozenset(
        {
            "text_query",
            "config_update",
            "media_command",
            "timer_command",
            "device_command",
            "get_devices",
            "get_timers",
            "documents_import",
            "documents_list",
            "document_get",
            "start_setup_portal",
            "stop_setup_portal",
            "wake_enroll_start",
            "kodi_command",
            "ota_command",
        }
    )

    def _read_stream(self, sock: socket.socket) -> None:
        with sock.makefile("r", encoding="utf-8") as f:
            while self._running:
                try:
                    line = f.readline(self.MAX_LINE_LENGTH + 1)
                except UnicodeDecodeError as exc:
                    logger.warning("Ignoring non-UTF-8 IPC line: %s", exc)
                    continue
                if not line:
                    break
                if len(line) > self.MAX_LINE_LENGTH:
                    logger.error(
                        "IPC message exceeded max allowed length (%d bytes)",
                        self.MAX_LINE_LENGTH,
                    )
                    break
                try:
                    msg = IPCMessage.from_line(line)
                except (json.JSONDecodeError, ValueError) as exc:
                    logger.warning("Ignoring malformed IPC line: %s", exc)
                    continue
                if not msg:
                    continue
                if msg.msg_type in self._ORDERED_IPC_TYPES:
                    is_continuation = bool(msg.payload.get("continuation", False))
                    if (
                        msg.msg_type == "utterance_audio"
                        and self._utterance_busy
                        and not is_continuation
                        and not self._continuation_pending
                        and not self._wake_pending
                        and not self._enroll_prompts
                    ):
                        logger.info("[INFO] Dropping overlapping utterance while busy")
                        continue
                    if msg.msg_type == "utterance_audio":
                        self._continuation_pending = is_continuation
                    self._utterance_executor.submit(self._run_ordered_message, msg)
                elif msg.msg_type in self._ASYNC_IPC_TYPES:
                    self._ipc_executor.submit(self._handle_message, msg)
                else:
                    self._handle_message(msg)

    def _run_ordered_message(self, msg: IPCMessage) -> None:
        self._utterance_busy = True
        try:
            self._handle_message(msg)
        finally:
            self._utterance_busy = False

    def _handle_message(self, msg: IPCMessage) -> None:
        if msg.msg_type == "auth_error":
            logger.error(
                "Daemon IPC authentication rejected: %s", msg.payload.get("message")
            )
            self.stop()
        elif msg.msg_type == "ping":
            self._send_message(IPCMessage("pong", {}))
        elif msg.msg_type == "utterance_transcribed":
            query = msg.payload.get("text", "")
            if query:
                self._handle_voice_query(query)
        elif msg.msg_type == "text_query":
            query = msg.payload.get("text", "")
            if query:
                self._process_and_reply(query)
        elif msg.msg_type == "get_devices":
            self._send_device_list()
        elif msg.msg_type == "get_media_status":
            threading.Thread(target=self._send_media_status, daemon=True).start()
        elif msg.msg_type == "get_timers":
            self._send_timers()
        elif msg.msg_type == "speak_test":
            self._speak_test(msg.payload)
        elif msg.msg_type == "media_command":
            action = str(msg.payload.get("action", ""))
            self._ipc_executor.submit(self._handle_media_command, action)
        elif msg.msg_type == "timer_command":
            self._handle_timer_command(msg.payload)
        elif msg.msg_type == "device_command":
            self._apply_device_command(msg.payload)
        elif msg.msg_type == "stop_audio":
            self._continue_conversation = False
            self._cancel_tts_playback()
        elif msg.msg_type == "playback_done":
            self._tts_chunk_done.set()
            if self._tts_has_more_chunks:
                return
            if self._vad_listener is not None:
                self._vad_listener.reset()
            with self._wake_lock:
                pending = self._wake_pending
                should_continue = self._continue_conversation and not pending
                open_wake_gate = False
                if should_continue:
                    self._continue_conversation = False
                    now_mono = time.monotonic()
                    self._followup_until = now_mono + 10.0
                    if self._wake_listener is not None:
                        self._wake_pending = True
                        self._wake_pending_at = now_mono
                        self._utterance_buffer = []
                        open_wake_gate = True
                    if self._followup_timer is not None:
                        self._followup_timer.cancel()
                    deadline = self._followup_until
                    followup_opened_wake = open_wake_gate

                    def _on_conv_followup_expired(
                        expected_deadline: float = deadline,
                        opened_wake: bool = followup_opened_wake,
                    ) -> None:
                        cancel_gate = False
                        with self._wake_lock:
                            if self._followup_until != expected_deadline:
                                return
                            if self._wake_pending and not opened_wake:
                                return
                            self._followup_until = 0.0
                            self._followup_timer = None
                            if opened_wake and self._wake_pending:
                                self._wake_pending = False
                                self._wake_pending_at = 0.0
                                self._utterance_buffer = []
                                cancel_gate = True
                        if cancel_gate:
                            self._send_message(IPCMessage("cancel_listening", {}))
                        else:
                            self._send_message(IPCMessage("utterance_rejected", {}))
                        self._resume_spotify_after_assistant()

                    self._followup_timer = threading.Timer(
                        10.5, _on_conv_followup_expired
                    )
                    self._followup_timer.daemon = True
                    self._followup_timer.start()
                followup_expired = time.monotonic() > self._followup_until
            if should_continue:
                if open_wake_gate:
                    self._send_message(IPCMessage("wake_detected", {"confidence": 1.0}))
                self._send_message(
                    IPCMessage(
                        "trigger_detected",
                        {"trigger_type": "followup", "confidence": 1.0},
                    )
                )
            elif not pending and followup_expired:
                threading.Thread(
                    target=self._resume_spotify_after_assistant, daemon=True
                ).start()
        elif msg.msg_type == "start_listening":
            self._continue_conversation = False
            self._cancel_tts_playback()
            self._continuation_pending = False
            with self._wake_lock:
                self._listen_gen += 1
                gen = self._listen_gen
                self._wake_pending = True
                self._wake_pending_at = time.monotonic()
                self._utterance_buffer = []
                self._schedule_wake_timeout_locked(gen)
            if self._vad_listener is not None:
                self._vad_listener.reset()
            threading.Thread(
                target=self._pause_spotify_for_assistant, daemon=True
            ).start()
            if self._wake_listener is not None:
                self._send_message(IPCMessage("wake_detected", {"confidence": 1.0}))
        elif msg.msg_type == "cancel_listening":
            self._continue_conversation = False
            self._cancel_tts_playback()
            self._continuation_pending = False
            with self._wake_lock:
                self._listen_gen += 1
                self._wake_pending = False
                self._wake_pending_at = 0.0
                self._utterance_buffer = []
                self._followup_until = 0.0
                if self._followup_timer is not None:
                    self._followup_timer.cancel()
                    self._followup_timer = None
                if self._wake_timeout_timer is not None:
                    self._wake_timeout_timer.cancel()
                    self._wake_timeout_timer = None
            if self._vad_listener is not None:
                self._vad_listener.reset()
            threading.Thread(
                target=self._resume_spotify_after_assistant, daemon=True
            ).start()
        elif msg.msg_type == "utterance_rejected":
            with self._wake_lock:
                if self._wake_pending:
                    self._wake_pending = False
                    self._wake_pending_at = 0.0
                    self._utterance_buffer = []
                    self._wake_partial_buf.clear()
                    self._wake_partial_frames = 0
                    if self._wake_timeout_timer is not None:
                        self._wake_timeout_timer.cancel()
                        self._wake_timeout_timer = None
            if self._vad_listener is not None:
                self._vad_listener.reset()
        elif msg.msg_type == "audio_frame":
            resume = False
            with self._wake_lock:
                if (
                    self._wake_pending
                    and time.monotonic() - self._wake_pending_at > 38.0
                ):
                    logger.warning("Wake capture timed out; resuming wake listening")
                    self._wake_pending = False
                    self._utterance_buffer = []
                    self._wake_partial_buf.clear()
                    self._wake_partial_frames = 0
                    resume = True
                pending = self._wake_pending
                if (
                    not pending
                    and self._followup_until > 0.0
                    and time.monotonic() > self._followup_until
                ):
                    # The follow-up window closed without a command; the pause
                    # taken for the wake prompt must not outlive it.
                    self._followup_until = 0.0
                    resume = True
            if resume:
                threading.Thread(
                    target=self._resume_spotify_after_assistant, daemon=True
                ).start()
            playing = bool(msg.payload.get("playing", False))
            feed_target = None
            if self._wake_listener is not None and not pending:
                feed_target = self._wake_listener
            elif self._vad_listener is not None and not playing:
                feed_target = self._vad_listener
            if feed_target is not None:
                timestamp = msg.payload.get("timestamp", 0.0)
                if timestamp and time.time() - float(timestamp) > 1.0:
                    return
                data = msg.payload.get("data_base64", "")
                if data:
                    try:
                        feed_target.feed(base64.b64decode(data))
                    except Exception:
                        logger.warning("Malformed audio frame", exc_info=True)
            elif pending and not playing and not self._utterance_busy:
                data = msg.payload.get("data_base64", "")
                if data:
                    try:
                        raw = base64.b64decode(data)
                        self._wake_partial_buf.extend(raw)
                        # Cap live preview buffer to last 12 seconds (~384 KB)
                        if len(self._wake_partial_buf) > 384000:
                            del self._wake_partial_buf[:-384000]
                        self._wake_partial_frames += 1
                        step = (
                            45 if getattr(self.stt_engine, "uses_cloud", False) else 48
                        )
                        if self._wake_partial_frames >= step:
                            self._wake_partial_frames = 0
                            self._on_vad_partial(bytes(self._wake_partial_buf))
                    except Exception:
                        pass
        elif msg.msg_type == "utterance_audio":
            self._wake_partial_buf.clear()
            self._wake_partial_frames = 0
            b64_data = msg.payload.get("data_base64", "")
            continuation = bool(msg.payload.get("continuation", False))
            try:
                audio_bytes = base64.b64decode(b64_data) if b64_data else b""
            except Exception:
                logger.warning("Malformed utterance_audio base64", exc_info=True)
                audio_bytes = b""
            self._process_audio_utterance(
                audio_bytes, continuation=continuation, pre_segmented=False
            )
        elif msg.msg_type == "config_update":
            ok, message = self._apply_config_update(msg.payload)
            if self.config:
                self._send_message(
                    IPCMessage(
                        "config_response",
                        {"success": ok, "message": message},
                    )
                )
        elif msg.msg_type == "start_oauth":
            provider = msg.payload.get("provider", "google")
            if provider == "google":
                threading.Thread(target=self._start_google_oauth, daemon=True).start()
        elif msg.msg_type == "documents_import":
            self._handle_documents_import()
        elif msg.msg_type == "documents_list":
            self._send_documents_list()
        elif msg.msg_type == "document_get":
            try:
                doc_id = int(msg.payload.get("id", 0))
            except (TypeError, ValueError):
                doc_id = 0
            if doc_id > 0:
                self._send_document_content(doc_id)
        elif msg.msg_type == "usb_storage_changed":
            hooks = getattr(getattr(self.engine, "hooks", None), "_hooks", None)
            if hooks:
                for hook in hooks:
                    player = getattr(hook, "player", None)
                    if player is not None and hasattr(player, "invalidate_cache"):
                        player.invalidate_cache()
            if (
                msg.payload.get("mounted")
                and int(msg.payload.get("doc_count", 0) or 0) > 0
            ):
                threading.Thread(
                    target=self._auto_import_usb_documents, daemon=True
                ).start()
        elif msg.msg_type == "start_setup_portal":
            page = str(msg.payload.get("page", "") or "").strip("/")
            self._start_setup_portal(page=page)
        elif msg.msg_type == "stop_setup_portal":
            self._stop_setup_portal()
        elif msg.msg_type == "wake_enroll_start":
            self._start_wake_enroll(str(msg.payload.get("phrase", "")))
        elif msg.msg_type == "wake_enroll_stop":
            self._stop_wake_enroll()
        elif msg.msg_type == "download_binary":
            binary_id = str(msg.payload.get("id", "") or "").strip()
            if binary_id:
                threading.Thread(
                    target=self._handle_download_binary,
                    args=(binary_id,),
                    daemon=True,
                ).start()
        elif msg.msg_type == "kodi_command":
            action = str(msg.payload.get("action", "") or "").strip()
            if action:
                if (
                    action.lower() == "launch"
                    and self.config is not None
                    and not self.config.kodi.enabled
                ):
                    self._send_message(
                        IPCMessage(
                            "config_response",
                            {
                                "success": False,
                                "message": "Kodi is disabled in settings.",
                            },
                        )
                    )
                    return
                from .hooks.kodi import control_kodi

                ok, message = control_kodi(action)
                if (
                    ok
                    and action.lower() == "launch"
                    and getattr(self.engine, "spotify_client", None)
                ):
                    try:
                        self.engine.spotify_client.pause()
                    except Exception:
                        pass
                self._send_message(
                    IPCMessage(
                        "config_response",
                        {"success": ok, "message": message},
                    )
                )
        elif msg.msg_type == "ota_command":
            action = str(msg.payload.get("action", "") or "").strip().lower()
            tag = msg.payload.get("tag")
            self._handle_ota_command(
                action, str(tag).strip() if tag is not None else None
            )

    def _handle_ota_command(self, action: str, tag: Optional[str] = None) -> None:
        from .ota import (
            check_for_update,
            find_usb_update_bundle,
            read_installed_version,
            trigger_ota_install,
        )

        if action == "status":
            current = read_installed_version()
            usb_bundle = find_usb_update_bundle()
            if usb_bundle is not None and usb_bundle.sha256_path is not None:
                notes = (
                    usb_bundle.release_notes
                    or f"Local USB update package: {usb_bundle.bundle_path.name}"
                )
                self._send_message(
                    IPCMessage(
                        "ota_status",
                        {
                            "state": "available",
                            "current_version": current,
                            "latest_version": usb_bundle.version,
                            "release_notes": notes,
                            "asset_size_bytes": usb_bundle.size_bytes,
                            "message": (
                                f"Victoria {usb_bundle.version} found on USB "
                                f"({usb_bundle.bundle_path.name}). Ready to install."
                            ),
                            "source": "usb",
                        },
                    )
                )
                return
            self._send_message(
                IPCMessage(
                    "ota_status",
                    {
                        "state": "idle",
                        "current_version": current,
                        "latest_version": "",
                        "release_notes": "",
                        "asset_size_bytes": 0,
                        "message": "",
                    },
                )
            )
            return

        if not self._ota_lock.acquire(blocking=False):
            return
        try:
            current = read_installed_version()
            if action == "check":
                self._send_message(
                    IPCMessage(
                        "ota_status",
                        {
                            "state": "checking",
                            "current_version": current,
                            "latest_version": "",
                            "release_notes": "",
                            "asset_size_bytes": 0,
                            "message": "Checking USB and update server...",
                        },
                    )
                )
                result = check_for_update()
                self._send_message(
                    IPCMessage(
                        "ota_status",
                        {
                            "state": result.state,
                            "current_version": result.current_version,
                            "latest_version": result.latest_version,
                            "release_notes": result.release_notes,
                            "asset_size_bytes": result.asset_size_bytes,
                            "message": result.message,
                            "source": result.source,
                        },
                    )
                )
            elif action == "install":
                usb_bundle = find_usb_update_bundle()
                use_usb = (
                    usb_bundle is not None
                    and usb_bundle.sha256_path is not None
                    and (not tag or tag in ("usb", "latest", usb_bundle.version))
                )
                target = (
                    usb_bundle.version
                    if use_usb and usb_bundle is not None
                    else (tag or "latest")
                )
                self._send_message(
                    IPCMessage(
                        "ota_status",
                        {
                            "state": "installing",
                            "current_version": current,
                            "latest_version": target,
                            "release_notes": "",
                            "asset_size_bytes": (
                                usb_bundle.size_bytes
                                if use_usb and usb_bundle is not None
                                else 0
                            ),
                            "message": (
                                f"Installing local USB update ({usb_bundle.bundle_path.name})..."
                                if use_usb and usb_bundle is not None
                                else f"Starting update to {target}..."
                            ),
                            "source": "usb" if use_usb else "github",
                        },
                    )
                )
                if use_usb and usb_bundle is not None:
                    ok, message = trigger_ota_install(
                        tag=usb_bundle.version,
                        bundle_path=usb_bundle.bundle_path,
                        sha256_path=usb_bundle.sha256_path,
                    )
                else:
                    ok, message = trigger_ota_install(tag=target)
                self._send_message(
                    IPCMessage(
                        "ota_status",
                        {
                            "state": "installing" if ok else "error",
                            "current_version": current,
                            "latest_version": target,
                            "release_notes": "",
                            "asset_size_bytes": 0,
                            "message": message,
                        },
                    )
                )
        finally:
            self._ota_lock.release()

    def _handle_download_binary(self, binary_id: str) -> None:
        from .downloader import download_binary

        with self._download_lock:
            if binary_id in self._active_downloads:
                return
            self._active_downloads.add(binary_id)

        try:
            self._send_message(
                IPCMessage(
                    "download_binary_status",
                    {
                        "id": binary_id,
                        "state": "downloading",
                        "progress": 0,
                        "speed_bps": 0,
                        "message": f"Downloading {binary_id}...",
                    },
                )
            )

            def emit_progress(pct: int, speed_bps: int) -> None:
                self._send_message(
                    IPCMessage(
                        "download_binary_status",
                        {
                            "id": binary_id,
                            "state": "downloading",
                            "progress": pct,
                            "speed_bps": speed_bps,
                            "message": f"Downloading {binary_id}...",
                        },
                    )
                )

            ok, message = download_binary(binary_id, on_progress=emit_progress)
            self._send_message(
                IPCMessage(
                    "download_binary_status",
                    {
                        "id": binary_id,
                        "state": "installed" if ok else "error",
                        "progress": 100 if ok else 0,
                        "speed_bps": 0,
                        "message": message,
                    },
                )
            )
        finally:
            with self._download_lock:
                self._active_downloads.discard(binary_id)

    def _sync_webhost_service(
        self, stop_ssh_if_disabled: bool = False
    ) -> Optional[str]:
        """Apply [webhost] settings to nginx, sshd SFTP chroot, and systemd."""
        if not self.config:
            return None
        from .webhost import WebHostManager

        try:
            WebHostManager().apply(
                self.config.webhost,
                run_systemctl=os.path.exists(
                    "/etc/systemd/system/victoria-webhost.service"
                ),
                stop_ssh_if_disabled=stop_ssh_if_disabled,
            )
            return None
        except Exception as exc:
            logger.warning("Failed to apply webhost settings: %s", exc)
            return f"Failed to apply webhost settings: {exc}"

    def _sync_nas_service(self) -> Optional[str]:
        """Apply [nas] settings to Samba and systemd."""
        if not self.config:
            return None
        if os.path.exists("/etc/systemd/system/victoria-nas-sync.service"):
            try:
                res = subprocess.run(
                    ["systemctl", "restart", "victoria-nas-sync.service"],
                    capture_output=True,
                    text=True,
                    timeout=15,
                    check=False,
                )
                if res.returncode != 0:
                    err = (res.stderr or res.stdout).strip() or f"exit {res.returncode}"
                    logger.warning("Failed to apply NAS settings: %s", err)
                    return f"Failed to apply NAS settings: {err}"
                return None
            except Exception as exc:
                logger.warning("Failed to apply NAS settings: %s", exc)
                return f"Failed to apply NAS settings: {exc}"
        from .nas import NasManager

        try:
            smbd_installed = any(
                os.path.exists(p)
                for p in (
                    "/etc/systemd/system/smbd.service",
                    "/lib/systemd/system/smbd.service",
                    "/usr/lib/systemd/system/smbd.service",
                )
            )
            NasManager().apply(
                self.config.nas,
                run_systemctl=smbd_installed,
            )
            return None
        except Exception as exc:
            logger.warning("Failed to apply NAS settings: %s", exc)
            return f"Failed to apply NAS settings: {exc}"

    def _sync_device_name(self) -> None:
        """Apply device pretty name to host OS / Bluetooth on the appliance."""
        if not self.config or not os.path.exists(
            "/etc/systemd/system/victoria-brain.service"
        ):
            return
        name = (self.config.device.name or "").strip()
        if not name or "\n" in name or "\r" in name:
            return
        for cmd in (
            ["hostnamectl", "set-hostname", "--pretty", name],
            ["bluetoothctl", "system-alias", name],
        ):
            try:
                res = subprocess.run(
                    cmd,
                    capture_output=True,
                    text=True,
                    timeout=5,
                    check=False,
                )
                if res.returncode != 0 and cmd[0] == "hostnamectl":
                    subprocess.run(
                        ["sudo", "-n", *cmd],
                        capture_output=True,
                        text=True,
                        timeout=5,
                        check=False,
                    )
            except (OSError, subprocess.SubprocessError):
                pass

    def _sync_soloist_service(self) -> None:
        """Write Soloist env file and restart soloist.service on the appliance."""
        if not self.config or not os.path.exists("/etc/systemd/system/soloist.service"):
            return
        key = (self.config.spotify.soloist_api_key or "").strip()
        if "\n" in key or "\r" in key:
            logger.warning("Rejected invalid Soloist API key containing newlines")
            return
        device_name = self.config.effective_spotify_device_name
        if "\n" in device_name or "\r" in device_name:
            logger.warning("Rejected invalid Soloist device name containing newlines")
            return
        lines = [f"SOLOIST_DEVICE_NAME={device_name}"]
        if key:
            lines.append(f"SOLOIST_API_KEY={key}")
        content = "\n".join(lines) + "\n"
        try:
            with open("/etc/default/soloist", "w", encoding="utf-8") as f:
                f.write(content)
        except OSError:
            subprocess.run(
                ["sudo", "-n", "tee", "/etc/default/soloist"],
                input=content,
                text=True,
                capture_output=True,
                timeout=5,
                check=False,
            )
        action = "restart" if key else "stop"
        try:
            res = subprocess.run(
                ["systemctl", action, "soloist.service"],
                capture_output=True,
                timeout=5,
                check=False,
            )
            if res.returncode != 0:
                res = subprocess.run(
                    ["sudo", "-n", "systemctl", action, "soloist.service"],
                    capture_output=True,
                    timeout=5,
                    check=False,
                )
            if res.returncode != 0:
                logger.warning(
                    "Failed to %s soloist.service: %s",
                    action,
                    (res.stderr or b"").decode("utf-8", errors="replace").strip(),
                )
        except Exception:
            logger.warning("Failed to %s soloist.service", action, exc_info=True)

    def _sync_audio_output(self) -> None:
        """Rebuild ALSA playback config and restart audio services."""
        if not os.path.exists("/etc/systemd/system/victoria-audio-hotplug.service"):
            return
        try:
            res = subprocess.run(
                ["systemctl", "start", "victoria-audio-hotplug.service"],
                capture_output=True,
                timeout=15,
                check=False,
            )
            if res.returncode != 0:
                res = subprocess.run(
                    [
                        "sudo",
                        "-n",
                        "systemctl",
                        "start",
                        "victoria-audio-hotplug.service",
                    ],
                    capture_output=True,
                    timeout=15,
                    check=False,
                )
            if res.returncode != 0:
                logger.warning(
                    "Failed to apply audio output: %s",
                    (res.stderr or b"").decode("utf-8", errors="replace").strip(),
                )
        except Exception:
            logger.warning("Failed to apply audio output", exc_info=True)

    def _sync_local_llm(
        self, previous_provider: str, previous_ollama_url: Optional[str] = None
    ) -> None:
        """Start or stop the bundled LLM server when local-LLM usage changes."""
        if not self.config:
            return
        from .cli import is_local_ollama_url

        provider = normalize_provider_name(self.config.brain.default_provider)
        current_url = self.config.providers.ollama.base_url
        prev_url = current_url if previous_ollama_url is None else previous_ollama_url
        prev_should_run = normalize_provider_name(
            previous_provider
        ) == "local" and is_local_ollama_url(prev_url)
        should_run = provider == "local" and is_local_ollama_url(current_url)
        if should_run == prev_should_run:
            return
        action = "start" if should_run else "stop"
        try:
            # --no-block: loading the model takes long enough to stall the IPC loop.
            result = subprocess.run(
                ["systemctl", "--no-block", action, "victoria-llm.service"],
                capture_output=True,
                timeout=15,
                check=False,
            )
            if result.returncode != 0:
                result = subprocess.run(
                    [
                        "sudo",
                        "-n",
                        "systemctl",
                        "--no-block",
                        action,
                        "victoria-llm.service",
                    ],
                    capture_output=True,
                    timeout=15,
                    check=False,
                )
        except Exception:
            logger.warning("Could not %s the local LLM service", action, exc_info=True)
            return
        if result.returncode != 0:
            logger.warning(
                "systemctl %s victoria-llm failed: %s",
                action,
                result.stderr.decode("utf-8", "replace").strip(),
            )
            return
        logger.info("Local LLM service %s for provider %s", action, provider)

    def _speak_test(self, payload: Dict[str, Any]) -> None:
        name = str(payload.get("name") or "").strip()
        if not name and self.config:
            name = self.config.user.name.strip()
        language = str(payload.get("language") or "").strip() or self._language()
        response = t("greeting.setup_welcome", lang=language, name=name or "Alex")
        if not self.tts_engine:
            logger.warning("Speaker test requested but no TTS engine is configured")
            return
        self._enqueue_tts(response, priority=0)

    def _handle_documents_import(self) -> None:
        from pathlib import Path

        from .documents import import_directory

        if not self._usb_import_lock.acquire(blocking=False):
            return
        try:
            usb_root = Path("/run/victoria/usb")
            if not usb_root.is_dir():
                self._send_message(
                    IPCMessage(
                        "config_response",
                        {"success": False, "message": "No USB drive is mounted."},
                    )
                )
                return
            try:
                imported = import_directory(self.engine.db, usb_root)
            except Exception:
                logger.warning("Document import from USB failed", exc_info=True)
                imported = []
            if imported:
                message = f"Imported {len(imported)} document(s): " + ", ".join(
                    imported
                )
            else:
                message = "No supported documents were found on the USB drive."
            logger.info("[INFO] %s", message)
            self._send_message(
                IPCMessage(
                    "config_response",
                    {"success": bool(imported), "message": message},
                )
            )
            self._send_documents_list()
        finally:
            self._usb_import_lock.release()

    def _send_documents_list(self) -> None:
        db = getattr(self.engine, "db", None)
        if db is None:
            return
        docs = db.list_documents(limit=20)
        self._send_message(IPCMessage("documents", {"documents": docs}))

    def _send_document_content(self, doc_id: int) -> None:
        db = getattr(self.engine, "db", None)
        if db is None:
            return
        content = db.get_document_content(doc_id)
        if content is None:
            return
        self._send_message(IPCMessage("document_content", content))

    def _auto_import_usb_documents(self) -> None:
        from pathlib import Path

        from .documents import import_directory

        if not self._usb_import_lock.acquire(blocking=False):
            return
        try:
            usb_root = Path("/run/victoria/usb")
            if not usb_root.is_dir():
                return
            try:
                imported = import_directory(self.engine.db, usb_root)
                if imported:
                    logger.info(
                        "[INFO] Auto-imported %d USB document(s): %s",
                        len(imported),
                        ", ".join(imported),
                    )
                    self._send_documents_list()
            except Exception:
                logger.warning("USB document auto-import failed", exc_info=True)
        finally:
            self._usb_import_lock.release()

    def _portal_snapshot(self) -> Dict[str, Any]:
        cfg = self.config
        if not cfg:
            return {}
        return {
            "device_name": cfg.device.name,
            "user_name": cfg.user.name,
            "wake_phrase": cfg.wake.phrase,
            "language": cfg.speech.language,
            "stt_engine": cfg.speech.stt_engine,
            "tts_engine": cfg.speech.tts_engine,
            "has_google_cloud_api_key": bool(cfg.speech.google_cloud_api_key),
            "llm_provider": normalize_provider_name(cfg.brain.default_provider)
            or "gemini",
            "gemini_model": cfg.providers.gemini.model,
            "ollama_endpoint": cfg.providers.ollama.base_url,
            "ollama_model": cfg.providers.ollama.model,
            "openai_base_url": cfg.providers.openai.base_url,
            "openai_model": cfg.providers.openai.model,
            "groq_model": cfg.providers.groq.model,
            "ha_url": cfg.smarthome.ha_url,
            "smarthome_provider": cfg.smarthome.provider,
            "tuya_device_id": cfg.smarthome.tuya_device_id,
            "tuya_ip": cfg.smarthome.tuya_ip,
            "tuya_version": cfg.smarthome.tuya_version,
            "has_tuya_local_key": bool(cfg.smarthome.tuya_local_key),
            "tuya_ir_devices": (
                self.engine.smarthome_manager.client.list_raw_devices()
                if hasattr(getattr(self.engine, "smarthome_manager", None), "client")
                and hasattr(self.engine.smarthome_manager.client, "list_raw_devices")
                else []
            ),
            "has_gemini_api_key": bool(cfg.providers.gemini.api_key),
            "has_google_oauth": bool(cfg.google.client_id and cfg.google.refresh_token),
            "google_client_id": cfg.google.client_id,
            "has_openai_api_key": bool(cfg.providers.openai.api_key),
            "has_groq_api_key": bool(cfg.providers.groq.api_key),
            "has_ollama_api_key": bool(cfg.providers.ollama.api_key),
            "has_ha_token": bool(cfg.smarthome.ha_token),
            "has_spotify_soloist_api_key": bool(cfg.spotify.soloist_api_key),
            "has_spotify_oauth": bool(
                cfg.spotify.client_id and cfg.spotify.refresh_token
            ),
            "spotify_client_id": cfg.spotify.client_id,
            "audio_playback_device": cfg.audio.playback_device,
            "webhost_enabled": cfg.webhost.enabled,
            "webhost_port": cfg.webhost.port,
            "webhost_sftp_enabled": cfg.webhost.sftp_enabled,
            "webhost_developer_ssh_enabled": cfg.webhost.developer_ssh_enabled,
            "has_webhost_ssh_public_key": bool(cfg.webhost.ssh_public_key),
        }

    def _apply_config_update(self, payload: Dict[str, Any]) -> tuple[bool, str]:
        if not self.config:
            return False, "No configuration loaded."
        if "webhost_ssh_public_key" in payload:
            from .webhost import validate_ssh_public_key

            try:
                validate_ssh_public_key(
                    str(payload.get("webhost_ssh_public_key") or "")
                )
            except ValueError as exc:
                return False, str(exc)
        raw_share = payload.get("nas_share_name")
        if raw_share is not None and (
            str(raw_share).strip() or payload.get("nas_enabled")
        ):
            from .nas import validate_share_name

            try:
                validate_share_name(str(raw_share or ""))
            except ValueError as exc:
                return False, str(exc)
        raw_nas_user = payload.get("nas_username")
        if raw_nas_user is not None and str(raw_nas_user).strip():
            from .nas import validate_username

            try:
                validate_username(
                    str(raw_nas_user),
                    check_exists=os.path.exists(
                        "/etc/systemd/system/victoria-nas-sync.service"
                    ),
                )
            except ValueError as exc:
                return False, str(exc)
        if "language" in payload and payload["language"] is not None:
            if not isinstance(payload["language"], str):
                return False, "Language must be a string"
        if "webhost_port" in payload and payload["webhost_port"] is not None:
            try:
                port_val = int(payload["webhost_port"])
            except (TypeError, ValueError):
                return False, "WebHost port must be an integer"
            if isinstance(payload["webhost_port"], bool) or not (
                1024 <= port_val <= 65535
            ):
                return False, "WebHost port must be between 1024 and 65535"
        if "device_name" in payload and payload["device_name"] is not None:
            raw_dev_name = str(payload.get("device_name") or "").strip()
            if "\n" in raw_dev_name or "\r" in raw_dev_name or len(raw_dev_name) > 64:
                return False, "Device name must be a single line up to 64 characters"
        if "spotify_soloist_api_key" in payload:
            raw_key = str(payload.get("spotify_soloist_api_key") or "")
            if "\n" in raw_key or "\r" in raw_key:
                return False, "Invalid Soloist API key"
        try:
            validate_llm_update(payload)
        except ValueError as exc:
            return False, str(exc)
        with self._config_lock:
            previous_provider = self.config.brain.default_provider
            previous_ollama_url = self.config.providers.ollama.base_url
            previous_models = (
                self.config.providers.gemini.model,
                self.config.providers.openai.model,
                self.config.providers.groq.model,
                self.config.providers.ollama.model,
            )
            previous_system_prompt = self.config.brain.system_prompt
            previous_device_name = self.config.device.name
            previous_spotify_device_name = self.config.effective_spotify_device_name
            previous_wake_phrase = self.config.wake.phrase
            previous_playback_device = self.config.audio.playback_device
            previous_language = self.config.i18n.default_language
            previous_stt_spec = (
                self.config.speech.stt_engine,
                self.config.speech.google_cloud_api_key,
                self.config.providers.groq.api_key,
                self.config.providers.openai.api_key,
            )
            previous_tts_spec = (
                self.config.speech.tts_engine,
                self.config.speech.google_cloud_api_key,
            )
            previous_webhost_ssh = (
                self.config.webhost.sftp_enabled
                or self.config.webhost.developer_ssh_enabled
            )
            config_snapshot = copy.deepcopy(self.config.__dict__)
            self.config.apply_update(payload)
            try:
                saved_path = self.config.save()
            except OSError as exc:
                self.config.__dict__.clear()
                self.config.__dict__.update(config_snapshot)
                logger.warning("Failed to save configuration: %s", exc)
                return False, f"Failed to save configuration: {exc}"
            if self.config.i18n.default_language != previous_language:
                from .i18n import get_i18n
                from .speech import create_tts_engine

                lang_short = self.config.i18n.default_language.split("-")[0].lower()
                get_i18n().set_default_language(lang_short)
                if self.stt_engine is not None and hasattr(self.stt_engine, "language"):
                    self.stt_engine.language = lang_short
                if self.tts_engine is not None:
                    if hasattr(self.tts_engine, "language"):
                        self.tts_engine.language = lang_short
                    else:
                        self.tts_engine = create_tts_engine(
                            engine_name=self.config.speech.tts_engine,
                            model_path=self.config.speech.tts_model_path,
                            language=lang_short,
                            google_api_key=self.config.speech.google_cloud_api_key,
                        )
                        threading.Thread(
                            target=self.tts_engine.prewarm, daemon=True
                        ).start()
            current_stt_spec = (
                self.config.speech.stt_engine,
                self.config.speech.google_cloud_api_key,
                self.config.providers.groq.api_key,
                self.config.providers.openai.api_key,
            )
            current_tts_spec = (
                self.config.speech.tts_engine,
                self.config.speech.google_cloud_api_key,
            )
            if (
                current_stt_spec != previous_stt_spec
                or current_tts_spec != previous_tts_spec
            ):
                from .speech import create_stt_engine, create_tts_engine

                lang_short = self.config.speech.language.split("-")[0].lower()
                if (
                    self.stt_engine is not None
                    and current_stt_spec != previous_stt_spec
                ):
                    self.stt_engine = create_stt_engine(
                        engine_name=self.config.speech.stt_engine,
                        model_path=self.config.speech.stt_model_path,
                        language=lang_short,
                        google_api_key=self.config.speech.google_cloud_api_key,
                        groq_api_key=self.config.providers.groq.api_key,
                        openai_api_key=self.config.providers.openai.api_key,
                    )
                    if self._vad_listener is not None:
                        self._vad_listener.set_partial_interval(
                            self._desired_partial_interval_frames()
                        )
                if (
                    self.tts_engine is not None
                    and current_tts_spec != previous_tts_spec
                ):
                    self.tts_engine = create_tts_engine(
                        engine_name=self.config.speech.tts_engine,
                        model_path=self.config.speech.tts_model_path,
                        language=lang_short,
                        google_api_key=self.config.speech.google_cloud_api_key,
                    )
                    threading.Thread(
                        target=self.tts_engine.prewarm, daemon=True
                    ).start()
            if self.config.wake.phrase != previous_wake_phrase:
                self._start_wake_word()
            if payload.get("user_name") is not None and self.engine.db:
                self.engine.db.set_setting(
                    "user_name", str(payload["user_name"]).strip()
                )
            current_models = (
                self.config.providers.gemini.model,
                self.config.providers.openai.model,
                self.config.providers.groq.model,
                self.config.providers.ollama.model,
            )
            agent_changed = (
                self.config.brain.default_provider != previous_provider
                or current_models != previous_models
                or self.config.i18n.default_language != previous_language
                or self.config.brain.system_prompt != previous_system_prompt
            )
            if (
                agent_changed
                and self.engine.db is not None
                and hasattr(self.engine.db, "clear_answer_cache")
            ):
                self.engine.db.clear_answer_cache()
            from .cli import reload_engine_providers

            reload_engine_providers(self.engine, self.config)
        self._restart_ha_live()
        self._sync_local_llm(previous_provider, previous_ollama_url)
        if self.config.device.name != previous_device_name:
            self._sync_device_name()
        if (
            "spotify_soloist_api_key" in payload
            or self.config.effective_spotify_device_name != previous_spotify_device_name
        ):
            self._sync_soloist_service()
        if self.config.audio.playback_device != previous_playback_device:
            threading.Timer(0.4, self._sync_audio_output).start()
        sync_errors: list[str] = []
        if any(k.startswith("webhost_") for k in payload):
            stop_ssh = previous_webhost_ssh and not (
                self.config.webhost.sftp_enabled
                or self.config.webhost.developer_ssh_enabled
            )
            err = self._sync_webhost_service(stop_ssh_if_disabled=stop_ssh)
            if err:
                sync_errors.append(err)
        if any(k.startswith("nas_") for k in payload):
            err = self._sync_nas_service()
            if err:
                sync_errors.append(err)
        self._send_device_list()
        threading.Thread(target=self._send_media_status, daemon=True).start()
        if sync_errors:
            return False, "; ".join(sync_errors)
        return True, f"Saved configuration to {saved_path.name} and reloaded providers"

    def _portal_save(self, payload: Dict[str, Any]) -> tuple[bool, str]:
        sanitized = {k: v for k, v in payload.items() if k != "auth_token"}
        return self._apply_config_update(sanitized)

    def _portal_tuya_ir(
        self, action: str, payload: Dict[str, Any]
    ) -> tuple[bool, str, Dict[str, Any]]:
        from .smarthome import TuyaIRClient

        mgr = getattr(self.engine, "smarthome_manager", None)
        client = getattr(mgr, "client", None)
        if not isinstance(client, TuyaIRClient) or not client.is_configured:
            return (
                False,
                "Select Tuya Wi-Fi IR and save Device ID + Local Key first.",
                {},
            )

        if action == "learn":
            name = str(payload.get("name") or "").strip()
            if not name:
                return False, "Device name is required.", {}
            device_type = str(payload.get("device_type") or "climate").strip().lower()
            room = str(payload.get("room") or "living_room").strip()
            btn_action = str(payload.get("action") or "on").strip().lower()
            timeout = float(payload.get("timeout") or 15.0)
            try:
                code = client.learn_button(timeout=timeout)
                dev = client.save_device_code(
                    name=name,
                    device_type=device_type,
                    room=room,
                    action=btn_action,
                    code=code,
                )
            except Exception as exc:
                return False, f"IR learn failed: {exc}", {}
            if self.engine.db:
                self.engine.db.upsert_device(
                    device_id=dev.id,
                    name=dev.name,
                    device_type=str(dev.device_type),
                    state=dev.state,
                    room=dev.room,
                    attributes=dev.attributes,
                )
            self._send_device_list()
            return (
                True,
                f"Learned '{btn_action}' for {dev.name}.",
                {"devices": client.list_raw_devices()},
            )

        if action == "test":
            dev_id = str(payload.get("device_id") or "").strip()
            state = str(payload.get("state") or "on").strip().lower()
            if not dev_id:
                return False, "Missing device_id.", {}
            ok = mgr.set_device_state(dev_id, state)
            self._send_device_list()
            return (
                ok,
                f"Sent '{state}' to {dev_id}." if ok else f"Failed to blast '{state}'.",
                {"devices": client.list_raw_devices()},
            )

        if action == "delete":
            dev_id = str(payload.get("device_id") or "").strip()
            if not dev_id:
                return False, "Missing device_id.", {}
            ok = client.delete_device(dev_id)
            if ok and self.engine.db:
                with self.engine.db._connect() as conn:
                    conn.execute(
                        "DELETE FROM smarthome_devices WHERE id = ?",
                        (dev_id,),
                    )
            self._send_device_list()
            return (
                ok,
                f"Removed {dev_id}." if ok else "Device not found.",
                {"devices": client.list_raw_devices()},
            )

        return False, f"Unknown Tuya IR action: {action}", {}

    def _on_setup_portal_stopped(self) -> None:
        if self._sock is not None:
            self._send_message(
                IPCMessage("setup_portal_status", {"active": False, "url": ""})
            )

    def _start_setup_portal(self, page: str = "") -> None:
        self._stop_setup_portal()
        if page == "spotify":
            port = 13337
        elif page == "webhost":
            port = 13336
        else:
            port = 8888

        token = secrets.token_urlsafe(16)
        portal = SetupPortalServer(
            port=port,
            get_snapshot=self._portal_snapshot,
            on_save=self._portal_save,
            get_secret=lambda k: (
                self.config.spotify.client_secret
                if self.config and k == "spotify_client_secret"
                else ""
            ),
            session_token=token,
            on_stop=self._on_setup_portal_stopped,
            on_tuya_ir=self._portal_tuya_ir,
        )
        try:
            url = portal.start()
            if page:
                parts = urllib.parse.urlsplit(url)
                url = urllib.parse.urlunsplit(
                    (parts.scheme, parts.netloc, f"/{page}", parts.query, "")
                )
        except OSError as exc:
            logger.warning(
                "Could not start phone setup portal on port %d: %s", port, exc
            )
            self._send_message(
                IPCMessage("setup_portal_status", {"active": False, "url": ""})
            )
            return
        self._setup_portal = portal
        logger.info("Phone setup portal listening at %s", url)
        self._send_message(
            IPCMessage("setup_portal_status", {"active": True, "url": url})
        )

    def _stop_setup_portal(self) -> None:
        if self._setup_portal:
            self._setup_portal.stop()
            self._setup_portal = None

    def _start_google_oauth(self) -> None:
        from .auth import initiate_google_device_flow, poll_google_device_token

        cid = (
            (self.config.google.client_id if self.config else "")
            or os.environ.get("GOOGLE_CLIENT_ID", "")
        ).strip()
        secret = (
            (self.config.google.client_secret if self.config else "")
            or os.environ.get("GOOGLE_CLIENT_SECRET", "")
        ).strip()
        if not cid:
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "Set the Google OAuth Client ID before signing in.",
                    },
                )
            )
            return

        res = initiate_google_device_flow(client_id=cid)
        if res.get("success"):
            user_code = res.get("user_code", "")
            verification_url = res.get(
                "verification_url", "https://www.google.com/device"
            )
            expires_in = res.get("expires_in", 1800)
            self._send_message(
                IPCMessage(
                    "oauth_prompt",
                    {
                        "provider": "google",
                        "user_code": user_code,
                        "verification_url": verification_url,
                        "expires_in": expires_in,
                    },
                )
            )

            device_code = res.get("device_code", "")
            with self._oauth_lock:
                if self._oauth_poll_stop is not None:
                    self._oauth_poll_stop.set()
                self._oauth_generation += 1
                generation = self._oauth_generation
                poll_stop = threading.Event()
                self._oauth_poll_stop = poll_stop

            def _on_success(token_data: Dict[str, Any]) -> None:
                with self._oauth_lock:
                    if (
                        generation != self._oauth_generation
                        or poll_stop.is_set()
                        or self._oauth_stop.is_set()
                    ):
                        return
                refresh_token = token_data.get("refresh_token", "")
                if not refresh_token or not self.config:
                    self._send_message(
                        IPCMessage(
                            "config_response",
                            {
                                "success": False,
                                "message": (
                                    "Google did not return a refresh token. "
                                    "Revoke the app and sign in again."
                                ),
                            },
                        )
                    )
                    return

                with self._config_lock:
                    previous_provider = self.config.brain.default_provider
                    previous_ollama_url = self.config.providers.ollama.base_url
                    config_snapshot = copy.deepcopy(self.config.__dict__)
                    self.config.google.refresh_token = refresh_token
                    if not self.config.google.client_id:
                        self.config.google.client_id = cid
                    if not self.config.google.client_secret and secret:
                        self.config.google.client_secret = secret
                    self.config.brain.default_provider = "gemini"
                    self.config.providers.gemini.api_key = ""
                    try:
                        self.config.save()
                    except OSError as exc:
                        self.config.__dict__.clear()
                        self.config.__dict__.update(config_snapshot)
                        logger.warning("Failed to save Google OAuth config: %s", exc)
                        self._send_message(
                            IPCMessage(
                                "config_response",
                                {
                                    "success": False,
                                    "message": f"Failed to save Google OAuth credentials: {exc}",
                                },
                            )
                        )
                        return
                    if self.engine.db is not None and hasattr(
                        self.engine.db, "clear_answer_cache"
                    ):
                        self.engine.db.clear_answer_cache()
                    from .cli import reload_engine_providers

                    reload_engine_providers(self.engine, self.config)
                self._sync_local_llm(previous_provider, previous_ollama_url)
                self._send_message(IPCMessage("oauth_success", {"provider": "google"}))

            threading.Thread(
                target=poll_google_device_token,
                kwargs={
                    "client_id": cid,
                    "client_secret": secret,
                    "device_code": device_code,
                    "interval": res.get("interval", 5),
                    "timeout": expires_in,
                    "on_success": _on_success,
                    "stop_event": poll_stop,
                },
                daemon=True,
            ).start()
        else:
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": res.get("error", "Failed to start Google OAuth"),
                    },
                )
            )

    def _stream_tts_worker(
        self, chunk_queue: "queue.Queue[Optional[str]]", *, gen: int
    ) -> None:
        if not self.tts_engine or not self._sock:
            return
        self._pause_spotify_for_assistant()
        self._tts_has_more_chunks = True
        pending_chunk: Optional[str] = None
        next_future = None
        sent_any = False
        sent_open_stream = False
        try:
            while True:
                if self._stopped or gen != self._tts_gen:
                    return
                if pending_chunk is None:
                    item = chunk_queue.get()
                    if item is None:
                        return
                    chunk = item
                else:
                    chunk = pending_chunk
                    pending_chunk = None

                if next_future is not None:
                    audio_bytes = next_future.result()
                    next_future = None
                else:
                    audio_bytes = self.tts_engine.synthesize_to_bytes(chunk)

                if self._stopped or gen != self._tts_gen:
                    return

                # Peek whether another chunk is already queued to pre-synthesize
                try:
                    peek = chunk_queue.get_nowait()
                    if peek is None:
                        self._tts_has_more_chunks = False
                    else:
                        pending_chunk = peek
                        next_future = self._ipc_executor.submit(
                            self.tts_engine.synthesize_to_bytes, pending_chunk
                        )
                except queue.Empty:
                    self._tts_has_more_chunks = True

                if not audio_bytes:
                    if not self._tts_has_more_chunks:
                        return
                    continue
                b64 = base64.b64encode(audio_bytes).decode("ascii")
                stream_id = f"tts_{next(self._tts_stream_seq)}"
                more = self._tts_has_more_chunks
                self._send_message(
                    IPCMessage(
                        "play_audio",
                        {
                            "stream_id": stream_id,
                            "format": "wav",
                            "data_base64": b64,
                            "queue": sent_any,
                            "more": more,
                        },
                    )
                )
                sent_any = True
                sent_open_stream = more
                if not more:
                    return
        except Exception:
            logger.exception("Streaming TTS worker failed")
        finally:
            self._tts_has_more_chunks = False
            if sent_open_stream and not self._stopped and gen == self._tts_gen:
                self._send_message(
                    IPCMessage(
                        "play_audio",
                        {
                            "stream_id": f"tts_{next(self._tts_stream_seq)}",
                            "format": "pcm",
                            "data_base64": "",
                            "queue": True,
                            "more": False,
                        },
                    )
                )

    def _process_and_reply(self, query: str) -> None:
        stream_queue: queue.Queue[Optional[str]] = queue.Queue()
        stream_state: Dict[str, Any] = {"buf": "", "started": False, "gen": 0}

        def _flush_stream_chunk(chunk_text: str) -> None:
            cleaned = chunk_text.strip()
            if not cleaned or not self.tts_engine or not self._sock:
                return
            if not stream_state["started"]:
                with self._tts_worker_lock:
                    self._tts_gen += 1
                    stream_state["gen"] = self._tts_gen
                stream_state["started"] = True
                threading.Thread(
                    target=self._stream_tts_worker,
                    args=(stream_queue,),
                    kwargs={"gen": stream_state["gen"]},
                    name="victoria-tts-stream",
                    daemon=True,
                ).start()
            stream_queue.put(cleaned)

        def _on_token(tok: str) -> None:
            if not self.tts_engine or not self._sock:
                return
            stream_state["buf"] += tok
            buf = stream_state["buf"]
            min_len = 28 if not stream_state["started"] else 180
            if len(buf) >= min_len:
                m = re.search(r"[.!?](?:\s|$)|\n", buf[min_len - 1 :])
                if m:
                    cut = (min_len - 1) + m.end()
                    _flush_stream_chunk(buf[:cut])
                    stream_state["buf"] = buf[cut:]
                elif len(buf) >= 320:
                    cut = buf.rfind(" ", 0, 320)
                    if cut <= 0:
                        cut = 320
                    _flush_stream_chunk(buf[:cut])
                    stream_state["buf"] = buf[cut:]

        try:
            result = self.engine.process_query(query, on_token=_on_token)
        except Exception:
            if stream_state["started"]:
                stream_queue.put(None)
            logger.exception("Query processing failed")
            lang = "en"
            if self.config and getattr(self.config, "i18n", None):
                lang = self.config.i18n.default_language or "en"
            response = t("errors.llm_unavailable", lang=lang)
            self._send_message(
                IPCMessage(
                    "assistant_response",
                    {
                        "query": query,
                        "response": response,
                        "source": "error",
                        "latency_ms": 0.0,
                    },
                )
            )
            if self.tts_engine:
                self._enqueue_tts(response, priority=1)
            return

        meta = getattr(result, "metadata", None)
        action = meta.get("action") if isinstance(meta, dict) else None
        suppress_resume = (
            (result.source == "spotify" and action not in ("query", "volume"))
            or (isinstance(meta, dict) and bool(meta.get("suppress_spotify_resume")))
            or (
                isinstance(meta, dict)
                and "playback" in meta
                and action in ("play", "pause", "resume", "next", "previous")
            )
        )
        if suppress_resume:
            with self._spotify_pause_lock:
                self._suppress_spotify_resume = True
        resp_payload: Dict[str, Any] = {
            "query": result.query,
            "response": result.response,
            "source": result.source,
            "latency_ms": result.latency_ms,
        }
        if isinstance(meta, dict) and isinstance(meta.get("card"), dict):
            resp_payload["card"] = meta["card"]
        self._send_message(IPCMessage("assistant_response", resp_payload))
        end_conv = isinstance(meta, dict) and bool(
            meta.get("end_conversation") or meta.get("navigate") or meta.get("playback")
        )
        can_continue = (
            not suppress_resume
            and not end_conv
            and (
                result.source.startswith(("llm:", "cache:")) or result.source == "hook"
            )
        )
        if stream_state["started"]:
            with self._wake_lock:
                self._continue_conversation = can_continue
            tail = stream_state["buf"].strip()
            if tail:
                for piece in self._split_tts_chunks(tail):
                    stream_queue.put(piece)
            stream_queue.put(None)
        elif self.tts_engine and result.response:
            with self._wake_lock:
                self._continue_conversation = can_continue
            self._enqueue_tts(result.response, priority=1)
        else:
            self._resume_spotify_after_assistant()

        if isinstance(meta, dict) and meta.get("playback") is not None:
            playback = meta["playback"]
            if isinstance(playback, dict):
                self._send_message(IPCMessage("media_status", playback))
            else:
                self._emit_media_state(playback)
        elif result.source == "spotify":
            self._ipc_executor.submit(self._send_media_status)

        if isinstance(meta, dict) and meta.get("navigate"):
            self._send_message(
                IPCMessage("navigate", {"target": str(meta["navigate"])})
            )

        if (
            isinstance(meta, dict) and ("device_id" in meta or "devices" in meta)
        ) or result.source == "smarthome":
            self._send_device_list()

        if (
            isinstance(meta, dict) and ("alarm_id" in meta or "timer_id" in meta)
        ) or result.source in ("timer", "alarm"):
            self._send_timers()
            if self._alarm_scheduler:
                self._alarm_scheduler.notify()

    def _on_alarm_due(self, alarm: Dict[str, Any]) -> None:
        lang = "en"
        if self.config and getattr(self.config, "i18n", None):
            lang = self.config.i18n.default_language or "en"
        response = t("timers.fired", lang=lang)
        self._send_message(
            IPCMessage(
                "assistant_response",
                {
                    "query": alarm.get("label", "Timer"),
                    "response": response,
                    "source": "timer",
                    "latency_ms": 0.0,
                },
            )
        )
        self._send_timers()
        if self.tts_engine:
            self._enqueue_tts(response, priority=0)

    def _set_pulse_duck(self, duck: bool) -> bool:
        if not os.path.exists(self._pulse_socket):
            return False
        pactl = shutil.which("pactl")
        if not pactl:
            return False
        env = dict(os.environ)
        env["PULSE_SERVER"] = f"unix:{self._pulse_socket}"
        volume = "20%" if duck else "100%"
        try:
            res = subprocess.run(
                [pactl, "set-sink-volume", "victoria_sink", volume],
                env=env,
                capture_output=True,
                timeout=0.5,
                check=False,
            )
            return res.returncode == 0
        except Exception:
            logger.debug("PulseAudio ducking failed", exc_info=True)
            return False

    def _pause_spotify_for_assistant(self) -> None:
        with self._spotify_pause_lock:
            if (
                self._pulse_ducked
                or self._spotify_paused_for_assistant
                or self._suppress_spotify_resume
            ):
                return
            pause_gen = self._spotify_pause_gen
        if self._set_pulse_duck(True):
            should_unduck_now = False
            with self._spotify_pause_lock:
                if self._spotify_pause_gen == pause_gen:
                    self._pulse_ducked = True
                else:
                    should_unduck_now = True
            if should_unduck_now:
                self._set_pulse_duck(False)
            return
        spotify = getattr(self.engine, "spotify_client", None)
        if spotify is None:
            return
        try:
            state = spotify.get_playback_state()
            if getattr(state, "is_playing", False) and spotify.pause():
                should_resume_now = False
                with self._spotify_pause_lock:
                    if (
                        not self._suppress_spotify_resume
                        and self._spotify_pause_gen == pause_gen
                    ):
                        self._spotify_paused_for_assistant = True
                    elif (
                        self._spotify_pause_gen != pause_gen
                        and pause_gen >= self._last_suppressed_gen
                    ):
                        should_resume_now = True
                if should_resume_now:
                    spotify.resume()
        except Exception:
            logger.debug("Spotify pause before assistant failed", exc_info=True)

    def _resume_spotify_after_assistant(self) -> None:
        spotify = getattr(self.engine, "spotify_client", None)
        with self._spotify_pause_lock:
            self._spotify_pause_gen += 1
            was_ducked = self._pulse_ducked
            self._pulse_ducked = False
            was_paused = self._spotify_paused_for_assistant
            self._spotify_paused_for_assistant = False
            suppress = self._suppress_spotify_resume
            if suppress:
                self._last_suppressed_gen = self._spotify_pause_gen
            self._suppress_spotify_resume = False
        if was_ducked:
            self._set_pulse_duck(False)
        if spotify is None or not was_paused or suppress:
            return
        try:
            spotify.resume()
        except Exception:
            logger.debug("Spotify resume after assistant failed", exc_info=True)

    def _schedule_wake_timeout_locked(self, expected_gen: int) -> None:
        if self._wake_timeout_timer is not None:
            self._wake_timeout_timer.cancel()

        def _on_timeout() -> None:
            resume = False
            with self._wake_lock:
                if self._wake_pending and self._listen_gen == expected_gen:
                    self._wake_pending = False
                    self._utterance_buffer = []
                    resume = True
            if resume:
                self._resume_spotify_after_assistant()

        timer = threading.Timer(38.0, _on_timeout)
        timer.daemon = True
        timer.start()
        self._wake_timeout_timer = timer

    def _cancel_tts_playback(self) -> None:
        self._tts_has_more_chunks = False
        self._tts_chunk_done.set()
        with self._tts_worker_lock:
            self._tts_gen += 1
            while True:
                try:
                    item = self._tts_queue.get_nowait()
                except queue.Empty:
                    break
                if item[2] is None:
                    self._tts_queue.put(item)
                    self._tts_queue.task_done()
                    break
                self._tts_queue.task_done()

    def _enqueue_tts(self, text: str, priority: int = 1) -> None:
        if not text or not self.tts_engine:
            return
        with self._tts_worker_lock:
            if (
                self._tts_worker_thread is None
                or not self._tts_worker_thread.is_alive()
            ):
                self._tts_worker_thread = threading.Thread(
                    target=self._tts_worker, daemon=True
                )
                self._tts_worker_thread.start()
            gen = self._tts_gen
            self._tts_queue.put((priority, next(self._tts_seq), text, gen))

    def _tts_worker(self) -> None:
        while True:
            _, _, text, gen = self._tts_queue.get()
            if text is None:
                self._tts_queue.task_done()
                break
            try:
                self._synthesize_and_play(text, gen=gen)
            except Exception:
                logger.exception("TTS worker failed")
            finally:
                self._tts_queue.task_done()

    @staticmethod
    def _split_tts_chunks(text: str, max_chars: int = 320) -> list[str]:
        cleaned = " ".join((text or "").split()).strip()
        if not cleaned:
            return []
        if len(cleaned) <= max_chars:
            return [cleaned]
        sentences = [
            s.strip() for s in re.split(r"(?<=[.!?])\s+", cleaned) if s.strip()
        ]
        chunks: list[str] = []
        current = ""
        for sent in sentences:
            if not current:
                current = sent
            elif len(current) + 1 + len(sent) <= max_chars:
                current = f"{current} {sent}"
            else:
                chunks.append(current)
                current = sent
        if current:
            chunks.append(current)
        return chunks

    def _synthesize_and_play(self, text: str, *, gen: Optional[int] = None) -> None:
        if not self.tts_engine:
            return
        if gen is not None and gen != self._tts_gen:
            return
        self._pause_spotify_for_assistant()
        if gen is not None and gen != self._tts_gen:
            return
        chunks = self._split_tts_chunks(text)
        if not chunks:
            self._resume_spotify_after_assistant()
            return
        if self._sock:
            next_future = None
            sent_any = False
            sent_open_stream = False
            try:
                for idx, chunk in enumerate(chunks):
                    if self._stopped or (gen is not None and gen != self._tts_gen):
                        return
                    if next_future is not None:
                        audio_bytes = next_future.result()
                        next_future = None
                    else:
                        audio_bytes = self.tts_engine.synthesize_to_bytes(chunk)
                    if self._stopped or (gen is not None and gen != self._tts_gen):
                        return
                    has_more = idx < len(chunks) - 1
                    self._tts_has_more_chunks = has_more
                    if has_more:
                        next_future = self._ipc_executor.submit(
                            self.tts_engine.synthesize_to_bytes, chunks[idx + 1]
                        )
                    if not audio_bytes:
                        continue
                    b64 = base64.b64encode(audio_bytes).decode("ascii")
                    stream_id = f"tts_{next(self._tts_stream_seq)}"
                    self._send_message(
                        IPCMessage(
                            "play_audio",
                            {
                                "stream_id": stream_id,
                                "format": "wav",
                                "data_base64": b64,
                                "queue": sent_any,
                                "more": has_more,
                            },
                        )
                    )
                    sent_any = True
                    sent_open_stream = has_more
            finally:
                self._tts_has_more_chunks = False
                if (
                    sent_open_stream
                    and not self._stopped
                    and (gen is None or gen == self._tts_gen)
                ):
                    self._send_message(
                        IPCMessage(
                            "play_audio",
                            {
                                "stream_id": f"tts_{next(self._tts_stream_seq)}",
                                "format": "pcm",
                                "data_base64": "",
                                "queue": True,
                                "more": False,
                            },
                        )
                    )
            return
        if self._stopped or (gen is not None and gen != self._tts_gen):
            return
        if not self.tts_engine.speak(text):
            logger.error(
                "Text-to-speech failed for the current engine; the reply stays on screen"
            )
        self._resume_spotify_after_assistant()
