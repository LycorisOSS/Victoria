#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import html
import json
import logging
import os
import secrets
import socket
import subprocess
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict, Optional

from .config import AppConfig
from .engine import AssistantEngine
from .i18n import t
from .protocol import IPCMessage
from .setup_portal import SetupPortalServer
from .smarthome.live import HomeAssistantLiveClient, device_payload
from .speech import BaseSTTEngine, BaseTTSEngine
from .spotify.auth import (
    TOKEN_URL,
    build_authorize_url,
    generate_pkce_pair,
    parse_callback_url,
)
from .timers import AlarmScheduler, format_duration
from .wake import (
    WakePhraseMatcher,
    WakeWordListener,
    WakeWordUnavailable,
    enrollment_prompts_for,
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
            or os.environ.get("DAQIAO_AUTH_TOKEN", "")
        )
        self.tts_engine = tts_engine
        self.stt_engine = stt_engine
        self.config = config
        self._sock: Optional[socket.socket] = None
        self._send_lock = threading.Lock()
        self._spotify_oauth: Optional[Dict[str, Any]] = None
        self._spotify_callback_server: Optional[ThreadingHTTPServer] = None
        self._spotify_callback_timer: Optional[threading.Timer] = None
        self._setup_portal: Optional[SetupPortalServer] = None
        self._wake_listener: Optional[WakeWordListener] = None
        self._phrase_matcher: Optional[WakePhraseMatcher] = None
        self._phrase_gate = False
        self._wake_pending = False
        self._wake_pending_at = 0.0
        self._followup_until = 0.0
        self._enroll_prompts: list[tuple[str, str]] = []
        self._enroll_step = 0

        self._running = False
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
        self._stop_media_poller()
        self._stop_spotify_callback_server()
        self._stop_setup_portal()
        self._stop_wake_word()
        if self._alarm_scheduler:
            self._alarm_scheduler.stop()
        if self._ha_live:
            self._ha_live.stop()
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
                payload = {"client": "daqiao-brain"}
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
                self._start_media_poller()
                self._read_stream(self._sock)
            except (ConnectionRefusedError, OSError):
                if not auto_reconnect or not self._running:
                    break
                time.sleep(1.0)
            finally:
                self._stop_media_poller()
                self._stop_wake_word()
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

        for device in devices:
            try:
                db.upsert_device(
                    device_id=device.id,
                    name=device.name,
                    device_type=str(device.device_type),
                    state=device.state,
                    room=device.room,
                    attributes=device.attributes,
                )
            except Exception:
                logger.warning(
                    "Failed to persist Home Assistant device %s",
                    device.id,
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
        elif action == "cancel":
            try:
                alarm_id = int(payload.get("id") or 0)
            except (TypeError, ValueError):
                return
            if alarm_id <= 0:
                return
            db.update_alarm_status(alarm_id, "cancelled")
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
        try:
            state = client.get_playback_state()
        except Exception:
            logger.warning("Failed to read Spotify playback state", exc_info=True)
            return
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
        self._media_poll_stop.clear()
        self._last_media_sig = None
        self._media_poll_thread = threading.Thread(
            target=self._poll_media_loop, daemon=True
        )
        self._media_poll_thread.start()

    def _stop_media_poller(self) -> None:
        self._media_poll_stop.set()
        thread = self._media_poll_thread
        if thread and thread.is_alive() and thread is not threading.current_thread():
            thread.join(timeout=1.0)
        self._media_poll_thread = None

    def _poll_media_loop(self) -> None:
        while self._running and not self._media_poll_stop.is_set():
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
            self._media_poll_stop.wait(5.0)

    def _start_wake_word(self) -> None:
        self._stop_wake_word(send_disable=False)
        if not self.config or not self.config.wake.enabled:
            return

        wake = self.config.wake
        phrase = (wake.phrase or "").strip()
        if phrase:
            extra_aliases: list[str] = []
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

        if wake.engine == "openwakeword":
            if self.config.audio.sample_rate != 16000:
                logger.warning(
                    "Wake word requires 16000 Hz audio (configured: %d); "
                    "using transcript phrase gate",
                    self.config.audio.sample_rate,
                )
            elif not wake.model_path:
                logger.warning(
                    "No wake word model configured; using transcript phrase gate for '%s'",
                    phrase,
                )
            else:
                try:
                    self._wake_listener = WakeWordListener(
                        model_path=wake.model_path,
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

    def _stop_wake_word(self, send_disable: bool = True) -> None:
        if self._wake_listener is not None:
            self._wake_listener.stop()
            self._wake_listener = None
        self._phrase_matcher = None
        self._phrase_gate = False
        self._wake_pending = False
        self._wake_pending_at = 0.0
        self._followup_until = 0.0
        self._enroll_prompts = []
        self._enroll_step = 0
        if send_disable and self._sock is not None:
            self._send_message(IPCMessage("wake_monitor", {"enabled": False}))

    def _start_wake_enroll(self, phrase: str) -> None:
        clean = phrase.strip()
        if clean and self.config:
            self.config.wake.phrase = clean
            self._save_config_file()
            self._start_wake_word()
        target = clean or (self.config.wake.phrase if self.config else "hey daqiao")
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
        self._wake_pending = True
        self._wake_pending_at = time.monotonic()
        self._send_message(
            IPCMessage("wake_detected", {"confidence": float(confidence)})
        )

    def _language(self) -> str:
        if self.config and getattr(self.config, "i18n", None):
            return self.config.i18n.default_language or "en"
        return "en"

    def _handle_voice_query(self, text: str, wake_triggered: bool = False) -> None:
        in_followup = time.monotonic() <= self._followup_until
        if in_followup:
            wake_triggered = True
            self._followup_until = 0.0

        if self._phrase_matcher is not None:
            remainder = self._phrase_matcher.extract(text)
            if remainder is not None:
                text = remainder
                if not text.strip():
                    self._followup_until = time.monotonic() + 10.0
                    ack = "Tôi đang nghe." if self._language() == "vi" else "Listening."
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
                        threading.Thread(
                            target=self._synthesize_and_play,
                            args=(ack,),
                            daemon=True,
                        ).start()
                    return
            elif self._phrase_gate and not wake_triggered:
                # Staying silent here looked like the assistant was dead, so
                # say what it heard and what it needs to hear.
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
                if self.tts_engine:
                    threading.Thread(
                        target=self._synthesize_and_play,
                        args=(response,),
                        daemon=True,
                    ).start()
                return

        text = text.strip()
        if not text:
            self._send_message(IPCMessage("utterance_rejected", {}))
            return
        self._process_and_reply(text)

    MAX_LINE_LENGTH = 5 * 1024 * 1024

    def _read_stream(self, sock: socket.socket) -> None:
        f = sock.makefile("r", encoding="utf-8")
        while self._running:
            line = f.readline(self.MAX_LINE_LENGTH + 1)
            if not line:
                break
            if len(line) > self.MAX_LINE_LENGTH:
                logger.error(
                    "IPC message exceeded max allowed length (%d bytes)",
                    self.MAX_LINE_LENGTH,
                )
                break
            msg = IPCMessage.from_line(line)
            if not msg:
                continue
            self._handle_message(msg)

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
            self._handle_media_command(str(msg.payload.get("action", "")))
        elif msg.msg_type == "timer_command":
            self._handle_timer_command(msg.payload)
        elif msg.msg_type == "device_command":
            self._apply_device_command(msg.payload)
        elif msg.msg_type == "audio_frame":
            if self._wake_pending and time.monotonic() - self._wake_pending_at > 15.0:
                logger.warning("Wake capture timed out; resuming wake listening")
                self._wake_pending = False
            if self._wake_listener is not None and not self._wake_pending:
                timestamp = msg.payload.get("timestamp", 0.0)
                if timestamp and time.time() - float(timestamp) > 1.0:
                    return
                data = msg.payload.get("data_base64", "")
                if data:
                    try:
                        self._wake_listener.feed(base64.b64decode(data))
                    except Exception:
                        logger.warning("Malformed audio frame", exc_info=True)
        elif msg.msg_type == "utterance_audio":
            b64_data = msg.payload.get("data_base64", "")
            wake_triggered = self._wake_pending
            self._wake_pending = False
            transcribed = ""
            if b64_data and self.stt_engine:
                try:
                    audio_bytes = base64.b64decode(b64_data)
                    transcribed = self.stt_engine.transcribe_bytes(audio_bytes)
                except Exception:
                    logger.warning("Failed to transcribe utterance", exc_info=True)
            if self._enroll_prompts:
                self._handle_wake_enroll_sample(transcribed)
            elif transcribed:
                self._handle_voice_query(transcribed, wake_triggered=wake_triggered)
            else:
                self._send_message(IPCMessage("utterance_rejected", {}))
        elif msg.msg_type == "config_update":
            if self.config:
                previous_provider = self.config.brain.default_provider
                previous_wake_phrase = self.config.wake.phrase
                self.config.apply_update(msg.payload)
                if self.config.wake.phrase != previous_wake_phrase:
                    self._start_wake_word()
                if "user_name" in msg.payload and self.engine.db:
                    self.engine.db.set_setting(
                        "user_name", str(msg.payload["user_name"]).strip()
                    )
                saved_path = self.config.save()
                from .cli import reload_engine_providers

                reload_engine_providers(self.engine, self.config)
                self._restart_ha_live()
                self._sync_local_llm(previous_provider)
                self._send_message(
                    IPCMessage(
                        "config_response",
                        {
                            "success": True,
                            "message": f"Saved configuration to {saved_path.name} and reloaded providers",
                        },
                    )
                )
                self._send_device_list()
                threading.Thread(target=self._send_media_status, daemon=True).start()
        elif msg.msg_type == "start_oauth":
            provider = msg.payload.get("provider", "google")
            if provider == "google":
                threading.Thread(target=self._start_google_oauth, daemon=True).start()
            elif provider == "spotify":
                threading.Thread(target=self._start_spotify_oauth, daemon=True).start()
        elif msg.msg_type == "oauth_callback":
            if msg.payload.get("provider", "spotify") == "spotify":
                self._handle_spotify_oauth_callback(msg.payload.get("callback_url", ""))
        elif msg.msg_type == "documents_import":
            self._handle_documents_import()
        elif msg.msg_type == "documents_list":
            self._send_documents_list()
        elif msg.msg_type == "start_setup_portal":
            self._start_setup_portal()
        elif msg.msg_type == "stop_setup_portal":
            self._stop_setup_portal()
        elif msg.msg_type == "wake_enroll_start":
            self._start_wake_enroll(str(msg.payload.get("phrase", "")))
        elif msg.msg_type == "wake_enroll_stop":
            self._stop_wake_enroll()

    def _sync_local_llm(self, previous_provider: str) -> None:
        """Start or stop the bundled LLM server when the provider changes."""
        if not self.config:
            return
        provider = self.config.brain.default_provider
        if provider == previous_provider:
            return
        action = "start" if provider == "local" else "stop"
        try:
            # --no-block: loading the model takes long enough to stall the IPC loop.
            result = subprocess.run(
                ["sudo", "-n", "systemctl", "--no-block", action, "daqiao-llm.service"],
                capture_output=True,
                timeout=15,
                check=False,
            )
        except Exception:
            logger.warning("Could not %s the local LLM service", action, exc_info=True)
            return
        if result.returncode != 0:
            logger.warning(
                "systemctl %s daqiao-llm failed: %s",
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
        threading.Thread(
            target=self._synthesize_and_play,
            args=(response,),
            daemon=True,
        ).start()

    def _handle_documents_import(self) -> None:
        from pathlib import Path

        from .documents import import_directory

        usb_root = Path("/run/daqiao/usb")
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
            message = f"Imported {len(imported)} document(s): " + ", ".join(imported)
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

    def _send_documents_list(self) -> None:
        docs = self.engine.db.list_documents(limit=20)
        self._send_message(IPCMessage("documents", {"documents": docs}))

    def _portal_snapshot(self) -> Dict[str, Any]:
        cfg = self.config
        if not cfg:
            return {}
        return {
            "user_name": cfg.user.name,
            "wake_phrase": cfg.wake.phrase,
            "language": cfg.speech.language,
            "llm_provider": cfg.brain.default_provider,
            "ollama_endpoint": cfg.providers.ollama.base_url,
            "ollama_model": cfg.providers.ollama.model,
            "openai_model": cfg.providers.openai.model,
            "groq_model": cfg.providers.groq.model,
            "ha_url": cfg.smarthome.ha_url,
            "spotify_client_id": cfg.spotify.client_id,
            "has_gemini_api_key": bool(cfg.providers.gemini.api_key),
            "has_openai_api_key": bool(cfg.providers.openai.api_key),
            "has_groq_api_key": bool(cfg.providers.groq.api_key),
            "has_ha_token": bool(cfg.smarthome.ha_token),
            "has_spotify_client_secret": bool(cfg.spotify.client_secret),
            "has_spotify_refresh_token": bool(cfg.spotify.refresh_token),
        }

    def _portal_save(self, payload: Dict[str, Any]) -> tuple[bool, str]:
        if not self.config:
            return False, "No configuration loaded."
        self._handle_message(IPCMessage("config_update", payload))
        return True, "Configuration saved and applied."

    def _portal_spotify_start(
        self, client_id: Optional[str], client_secret: Optional[str]
    ) -> Dict[str, Any]:
        if not self.config:
            return {"ok": False, "message": "No configuration loaded."}
        if client_id:
            self.config.spotify.client_id = client_id.strip()
        if client_secret:
            self.config.spotify.client_secret = client_secret.strip()
        if not self.config.spotify.client_id:
            return {"ok": False, "message": "Enter Spotify Client ID first."}

        verifier, challenge = generate_pkce_pair()
        state = secrets.token_urlsafe(16)
        self._spotify_oauth = {
            "verifier": verifier,
            "state": state,
            "created_at": time.time(),
        }
        redirect_uri = self.config.spotify.redirect_uri
        url = build_authorize_url(
            self.config.spotify.client_id,
            redirect_uri,
            challenge,
            state,
        )
        return {"ok": True, "authorize_url": url, "redirect_uri": redirect_uri}

    def _portal_spotify_finish(self, callback_url: str) -> tuple[bool, str]:
        self._handle_spotify_oauth_callback(callback_url)
        if self.config and self.config.spotify.refresh_token:
            return True, "Spotify connected! Refresh token saved."
        return False, "Could not complete Spotify authorization."

    def _start_setup_portal(self) -> None:
        self._stop_spotify_callback_server()
        self._stop_setup_portal()
        port = 8888
        cb_path = "/callback"
        if self.config and self.config.spotify.redirect_uri:
            parsed = urllib.parse.urlparse(self.config.spotify.redirect_uri)
            if parsed.port:
                port = parsed.port
            if parsed.path:
                cb_path = parsed.path

        portal = SetupPortalServer(
            port=port,
            get_snapshot=self._portal_snapshot,
            on_save=self._portal_save,
            on_spotify_start=self._portal_spotify_start,
            on_spotify_finish=self._portal_spotify_finish,
            callback_path=cb_path,
        )
        try:
            url = portal.start()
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

    def _start_spotify_oauth(self) -> None:
        if not self.config or not self.config.spotify.client_id:
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "Set the Spotify Client ID before signing in.",
                    },
                )
            )
            return

        verifier, challenge = generate_pkce_pair()
        state = secrets.token_urlsafe(16)
        self._spotify_oauth = {
            "verifier": verifier,
            "state": state,
            "created_at": time.time(),
        }

        redirect_uri = self.config.spotify.redirect_uri
        url = build_authorize_url(
            self.config.spotify.client_id,
            redirect_uri,
            challenge,
            state,
        )
        companion_url = self._start_spotify_callback_server(redirect_uri, url)
        self._send_message(
            IPCMessage(
                "oauth_prompt",
                {
                    "provider": "spotify",
                    "user_code": "",
                    "verification_url": url,
                    "companion_url": companion_url,
                    "redirect_uri": redirect_uri,
                    "expires_in": 600,
                },
            )
        )

    @staticmethod
    def _get_lan_ip() -> str:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
                sock.connect(("8.8.8.8", 80))
                ip = sock.getsockname()[0]
                if ip and not ip.startswith("127."):
                    return ip
        except OSError:
            pass
        return ""

    def _start_spotify_callback_server(
        self, redirect_uri: str, auth_url: str = ""
    ) -> str:
        self._stop_spotify_callback_server()
        self._stop_setup_portal()
        parsed = urllib.parse.urlparse(redirect_uri)
        if (parsed.hostname or "") not in ("localhost", "127.0.0.1", "::1"):
            return ""

        port = parsed.port or 80
        path = parsed.path or "/callback"
        callback = self._handle_spotify_oauth_callback
        escaped_auth_url = html.escape(auth_url, quote=True)
        escaped_redirect = html.escape(redirect_uri, quote=True)

        class CallbackHandler(BaseHTTPRequestHandler):
            def _send_html(self, status: int, html_text: str) -> None:
                body = html_text.encode("utf-8")
                self.send_response(status)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def do_GET(self) -> None:
                if self.path == "/" or self.path.startswith("/?"):
                    self._send_html(
                        200,
                        "<!doctype html><html><head>"
                        "<meta name='viewport' content='width=device-width,initial-scale=1'>"
                        "<title>Daqiao Spotify Sign-In</title>"
                        "<style>body{font-family:system-ui,sans-serif;background:#111;color:#fff;"
                        "max-width:460px;margin:32px auto;padding:0 18px;line-height:1.5}"
                        ".btn{display:block;text-align:center;background:#1DB954;color:#000;"
                        "font-weight:700;padding:14px 18px;border-radius:999px;text-decoration:none;"
                        "margin:16px 0;border:0;width:100%;font-size:16px;cursor:pointer}"
                        "input{width:100%;box-sizing:border-box;padding:12px;border-radius:12px;"
                        "border:1px solid #444;background:#1d1d1d;color:#fff;font-size:14px}"
                        "code{color:#9ee7b5;word-break:break-all}</style></head><body>"
                        "<h2>Sign in to Spotify</h2>"
                        "<p>1. Tap below to sign in with your Spotify account:</p>"
                        f"<a class='btn' href='{escaped_auth_url}'>Open Spotify Login</a>"
                        f"<p>2. After approving, your browser will try to open <code>{escaped_redirect}</code>. "
                        "Copy that full URL from the address bar, paste it below, and tap Finish:</p>"
                        "<form method='POST' action='/finish'>"
                        "<input name='callback_url' placeholder='Paste http://127.0.0.1:8888/callback?code=... here' required>"
                        "<button class='btn' type='submit'>Finish Sign-In</button>"
                        "</form></body></html>",
                    )
                    return

                if not self.path.startswith(path):
                    self.send_error(404)
                    return
                self._send_html(
                    200,
                    "<html><body><h2>Spotify authorization received</h2>"
                    "<p>You can close this window.</p></body></html>",
                )
                callback_url = f"http://{parsed.netloc}{self.path}"
                threading.Thread(
                    target=self.server.shutdown,
                    daemon=True,
                ).start()
                callback(callback_url)

            def do_POST(self) -> None:
                if self.path != "/finish":
                    self.send_error(404)
                    return
                length = min(int(self.headers.get("Content-Length", "0") or 0), 8192)
                raw = self.rfile.read(length).decode("utf-8", errors="replace")
                form = urllib.parse.parse_qs(raw)
                callback_url = (form.get("callback_url") or [""])[0].strip()
                if not callback_url:
                    self._send_html(
                        400,
                        "<html><body><h2>Missing callback URL</h2>"
                        "<p><a href='/'>Go back</a></p></body></html>",
                    )
                    return
                self._send_html(
                    200,
                    "<html><body style='font-family:system-ui,sans-serif;background:#111;color:#fff;padding:24px'>"
                    "<h2>Spotify connected!</h2>"
                    "<p>You can close this window and return to Daqiao.</p></body></html>",
                )
                threading.Thread(
                    target=self.server.shutdown,
                    daemon=True,
                ).start()
                callback(callback_url)

            def log_message(self, format: str, *args: Any) -> None:
                return

        try:
            server = ThreadingHTTPServer(("0.0.0.0", port), CallbackHandler)
        except OSError as exc:
            logger.warning(
                "Could not start Spotify callback server on port %d: %s",
                port,
                exc,
            )
            return ""

        server.daemon_threads = True
        self._spotify_callback_server = server
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self._spotify_callback_timer = threading.Timer(
            600, self._stop_spotify_callback_server
        )
        self._spotify_callback_timer.daemon = True
        self._spotify_callback_timer.start()
        lan_ip = self._get_lan_ip()
        companion_url = f"http://{lan_ip}:{port}/" if lan_ip else ""
        logger.info(
            "Spotify callback server listening on 0.0.0.0:%d%s (companion: %s)",
            port,
            path,
            companion_url or "localhost-only",
        )
        return companion_url

    def _stop_spotify_callback_server(self) -> None:
        if self._spotify_callback_timer:
            self._spotify_callback_timer.cancel()
            self._spotify_callback_timer = None
        server = self._spotify_callback_server
        if server:
            self._spotify_callback_server = None
            threading.Thread(target=server.shutdown, daemon=True).start()

    def _handle_spotify_oauth_callback(self, callback_url: str) -> None:
        self._stop_spotify_callback_server()
        pending = self._spotify_oauth
        if not pending:
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "No Spotify sign-in is in progress.",
                    },
                )
            )
            return

        if time.time() - pending["created_at"] > 600:
            self._spotify_oauth = None
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "The Spotify sign-in expired. Start again.",
                    },
                )
            )
            return

        parsed = parse_callback_url(callback_url)
        if not parsed:
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "Paste the full URL you were redirected to.",
                    },
                )
            )
            return

        if parsed.get("error"):
            self._spotify_oauth = None
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": f"Spotify authorization failed: {parsed['error']}",
                    },
                )
            )
            return

        code = parsed.get("code", "")
        state = parsed.get("state", "")
        if not code or state != pending["state"]:
            self._spotify_oauth = None
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "The Spotify authorization response was invalid.",
                    },
                )
            )
            return

        try:
            fields = {
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": self.config.spotify.redirect_uri,
                "client_id": self.config.spotify.client_id,
                "code_verifier": pending["verifier"],
            }
            headers = {"Content-Type": "application/x-www-form-urlencoded"}
            if self.config.spotify.client_secret:
                auth_str = (
                    f"{self.config.spotify.client_id}:"
                    f"{self.config.spotify.client_secret}"
                )
                b64_auth = base64.b64encode(auth_str.encode("utf-8")).decode("utf-8")
                headers["Authorization"] = f"Basic {b64_auth}"

            request = urllib.request.Request(
                TOKEN_URL,
                data=urllib.parse.urlencode(fields).encode("utf-8"),
                headers=headers,
                method="POST",
            )
            with urllib.request.urlopen(request, timeout=10.0) as response:
                if response.status != 200:
                    raise RuntimeError(f"token exchange returned {response.status}")
                payload = json.loads(response.read().decode("utf-8"))
        except Exception as exc:
            self._spotify_oauth = None
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": f"Spotify authorization failed: {exc}",
                    },
                )
            )
            return

        refresh_token = payload.get("refresh_token", "")
        if not refresh_token:
            self._spotify_oauth = None
            self._send_message(
                IPCMessage(
                    "config_response",
                    {
                        "success": False,
                        "message": "Spotify did not return a refresh token.",
                    },
                )
            )
            return

        self._spotify_oauth = None
        if self.config:
            self.config.spotify.refresh_token = refresh_token
            self.config.save()
            from .cli import reload_engine_providers

            reload_engine_providers(self.engine, self.config)

        self._send_message(IPCMessage("oauth_success", {"provider": "spotify"}))
        self._send_media_status()

    def _start_google_oauth(self) -> None:
        from .auth import initiate_google_device_flow, poll_google_device_token

        cid = self.config.google.client_id if self.config else ""
        secret = self.config.google.client_secret if self.config else ""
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

            def _on_success(token_data: Dict[str, Any]) -> None:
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

                self.config.google.refresh_token = refresh_token
                self.config.save()
                from .cli import reload_engine_providers

                reload_engine_providers(self.engine, self.config)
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

    def _process_and_reply(self, query: str) -> None:
        try:
            result = self.engine.process_query(query)
        except Exception:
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
                threading.Thread(
                    target=self._synthesize_and_play,
                    args=(response,),
                    daemon=True,
                ).start()
            return

        self._send_message(
            IPCMessage(
                "assistant_response",
                {
                    "query": result.query,
                    "response": result.response,
                    "source": result.source,
                    "latency_ms": result.latency_ms,
                },
            )
        )
        self._send_media_status()
        self._send_device_list()
        self._send_timers()
        if self.tts_engine:
            threading.Thread(
                target=self._synthesize_and_play,
                args=(result.response,),
                daemon=True,
            ).start()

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
            threading.Thread(
                target=self._synthesize_and_play,
                args=(response,),
                daemon=True,
            ).start()

    def _synthesize_and_play(self, text: str) -> None:
        if not self.tts_engine:
            return
        audio_bytes = self.tts_engine.synthesize_to_bytes(text)
        if audio_bytes and self._sock:
            b64 = base64.b64encode(audio_bytes).decode("ascii")
            self._send_message(
                IPCMessage(
                    "play_audio",
                    {
                        "stream_id": f"tts_{int(time.time())}",
                        "format": "wav",
                        "data_base64": b64,
                    },
                )
            )
            return
        if not self.tts_engine.speak(text):
            logger.error(
                "Text-to-speech failed for the current engine; the reply stays on screen"
            )
