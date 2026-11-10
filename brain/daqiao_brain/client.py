#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import logging
import os
import socket
import threading
import time
from typing import Any, Dict, Optional

from .config import AppConfig
from .engine import AssistantEngine
from .i18n import t
from .protocol import IPCMessage
from .smarthome.live import HomeAssistantLiveClient, device_payload
from .speech import BaseSTTEngine, BaseTTSEngine
from .timers import AlarmScheduler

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

        self._running = False
        self._thread: Optional[threading.Thread] = None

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
                if self._alarm_scheduler:
                    self._alarm_scheduler.start()
                if self._ha_live:
                    self._ha_live.start()
                self._read_stream(self._sock)
            except (ConnectionRefusedError, OSError):
                if not auto_reconnect or not self._running:
                    break
                time.sleep(1.0)
            finally:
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
                    {"id": entity_id, "state": payload["state"]},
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
        self._send_message(IPCMessage("media_status", state.to_dict()))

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
        elif msg.msg_type in ("utterance_transcribed", "text_query"):
            query = msg.payload.get("text", "")
            if query:
                self._process_and_reply(query)
        elif msg.msg_type == "get_devices":
            self._send_device_list()
        elif msg.msg_type == "get_media_status":
            threading.Thread(target=self._send_media_status, daemon=True).start()
        elif msg.msg_type == "get_timers":
            self._send_timers()
        elif msg.msg_type == "utterance_audio":
            b64_data = msg.payload.get("data_base64", "")
            if b64_data and self.stt_engine:
                try:
                    audio_bytes = base64.b64decode(b64_data)
                    transcribed = self.stt_engine.transcribe_bytes(audio_bytes)
                    if transcribed:
                        self._process_and_reply(transcribed)
                except Exception:
                    pass
        elif msg.msg_type == "config_update":
            if self.config:
                self.config.apply_update(msg.payload)
                if "user_name" in msg.payload and self.engine.db:
                    self.engine.db.set_setting(
                        "user_name", str(msg.payload["user_name"]).strip()
                    )
                saved_path = self.config.save()
                from .cli import reload_engine_providers

                reload_engine_providers(self.engine, self.config)
                self._restart_ha_live()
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
                self._send_media_status()
        elif msg.msg_type == "start_oauth":
            provider = msg.payload.get("provider", "google")
            if provider == "google":
                self._start_google_oauth()

    def _start_google_oauth(self) -> None:
        from .auth import initiate_google_device_flow, poll_google_device_token

        cid = ""
        if self.config:
            cid = self.config.providers.gemini.api_key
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
                token = token_data.get("access_token") or token_data.get(
                    "refresh_token"
                )
                if token and self.config:
                    self.config.providers.gemini.api_key = token
                    self.config.save()
                    from .cli import reload_engine_providers

                    reload_engine_providers(self.engine, self.config)
                self._send_message(IPCMessage("oauth_success", {"provider": "google"}))

            threading.Thread(
                target=poll_google_device_token,
                kwargs={
                    "client_id": cid,
                    "client_secret": "",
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
        result = self.engine.process_query(query)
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
        # Direct audio output if available
        self.tts_engine.speak(text)
        # Also broadcast audio frame to daemon over IPC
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
