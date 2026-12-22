#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import logging
import threading
from typing import Any, Callable, Dict, Optional

from .device import SUPPORTED_DEVICE_DOMAINS

logger = logging.getLogger(__name__)


def build_websocket_url(base_url: str) -> str:
    base = (base_url or "").strip().rstrip("/")
    if not base:
        return ""
    if base.startswith("https://"):
        base = "wss://" + base[len("https://") :]
    elif base.startswith("http://"):
        base = "ws://" + base[len("http://") :]
    elif not base.startswith(("ws://", "wss://")):
        base = "ws://" + base
    return f"{base}/api/websocket"


def device_payload(
    entity_id: str, state: str, attributes: Dict[str, Any]
) -> Optional[Dict[str, Any]]:
    if not entity_id:
        return None
    domain = entity_id.split(".")[0] if "." in entity_id else "switch"
    if domain not in SUPPORTED_DEVICE_DOMAINS:
        return None
    attrs = attributes or {}
    return {
        "id": entity_id,
        "name": attrs.get("friendly_name", entity_id),
        "device_type": domain,
        "state": str(state),
        "room": attrs.get("area_id", "general"),
        "attributes": attrs,
    }


class HomeAssistantLiveClient:
    """Subscribes to Home Assistant state_changed events over its WebSocket API."""

    def __init__(
        self,
        base_url: str,
        token: str,
        on_state: Callable[[str, str, Dict[str, Any]], None],
        on_connected: Optional[Callable[[], None]] = None,
        reconnect_delay: float = 5.0,
    ) -> None:
        self.url = build_websocket_url(base_url)
        self.token = token
        self.on_state = on_state
        self.on_connected = on_connected
        self.reconnect_delay = reconnect_delay
        self._stop_event = threading.Event()
        self._thread: Optional[threading.Thread] = None

    def start(self) -> None:
        if not self.url or not self.token:
            return
        if self._thread is not None and self._thread.is_alive():
            return
        stop_event = threading.Event()
        self._stop_event = stop_event
        self._thread = threading.Thread(
            target=self._run,
            args=(stop_event,),
            name="victoria-ha-live",
            daemon=True,
        )
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        ws = getattr(self, "_ws", None)
        if ws is not None:
            try:
                ws.close()
            except Exception:
                pass
        if self._thread is not None:
            if self._thread is not threading.current_thread():
                self._thread.join(timeout=1.0)
            self._thread = None

    def _run(self, stop_event: threading.Event) -> None:
        try:
            from websockets.sync.client import connect
        except Exception:
            logger.warning(
                "websockets is not installed; Home Assistant live updates disabled"
            )
            return

        message_id = 1
        while not stop_event.is_set():
            try:
                with connect(
                    self.url, open_timeout=5.0, close_timeout=2.0
                ) as websocket:
                    self._ws = websocket
                    handshake = json.loads(websocket.recv(timeout=5.0))
                    if handshake.get("type") != "auth_required":
                        raise RuntimeError(
                            f"unexpected Home Assistant handshake: {handshake.get('type')}"
                        )

                    websocket.send(
                        json.dumps({"type": "auth", "access_token": self.token})
                    )
                    auth_result = json.loads(websocket.recv(timeout=5.0))
                    if auth_result.get("type") != "auth_ok":
                        logger.error(
                            "Home Assistant rejected the access token; live updates disabled"
                        )
                        return

                    websocket.send(
                        json.dumps(
                            {
                                "id": message_id,
                                "type": "subscribe_events",
                                "event_type": "state_changed",
                            }
                        )
                    )
                    message_id += 1
                    logger.info("Home Assistant live state subscribed")

                    if self.on_connected and not stop_event.is_set():
                        try:
                            self.on_connected()
                        except Exception:
                            logger.warning(
                                "Home Assistant connected callback failed",
                                exc_info=True,
                            )

                    while not stop_event.is_set():
                        try:
                            raw = websocket.recv(timeout=1.0)
                        except TimeoutError:
                            continue
                        try:
                            message = json.loads(raw)
                        except json.JSONDecodeError:
                            continue
                        if (
                            not stop_event.is_set()
                            and isinstance(message, dict)
                            and message.get("type") == "event"
                        ):
                            self._handle_event(message.get("event") or {})
            except Exception as exc:
                logger.warning("Home Assistant live connection failed: %s", exc)

            stop_event.wait(self.reconnect_delay)

    def _handle_event(self, event: Dict[str, Any]) -> None:
        if not isinstance(event, dict) or event.get("event_type") != "state_changed":
            return
        data = event.get("data")
        if not isinstance(data, dict):
            return
        entity_id = data.get("entity_id")
        new_state = data.get("new_state")
        if not entity_id or not isinstance(new_state, dict):
            return
        state = new_state.get("state", "unknown")
        raw_attrs = new_state.get("attributes")
        attributes = raw_attrs if isinstance(raw_attrs, dict) else {}
        try:
            self.on_state(entity_id, state, attributes)
        except Exception:
            logger.warning(
                "Home Assistant state callback failed for %s",
                entity_id,
                exc_info=True,
            )
