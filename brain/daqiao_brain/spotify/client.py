#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import logging
from abc import ABC, abstractmethod
from typing import Any, Dict, Optional

from .models import PlaybackState, Track

logger = logging.getLogger(__name__)


class BaseSpotifyClient(ABC):
    @property
    def is_configured(self) -> bool:
        return True

    @abstractmethod
    def play(self, query: Optional[str] = None) -> bool:
        pass

    @abstractmethod
    def pause(self) -> bool:
        pass

    @abstractmethod
    def resume(self) -> bool:
        pass

    @abstractmethod
    def next_track(self) -> bool:
        pass

    @abstractmethod
    def previous_track(self) -> bool:
        pass

    @abstractmethod
    def get_playback_state(self) -> PlaybackState:
        pass

    @abstractmethod
    def set_volume(self, volume_percent: int) -> bool:
        pass


class UnconfiguredSpotifyClient(BaseSpotifyClient):
    """Fallback client when Spotify Soloist is not configured."""

    @property
    def is_configured(self) -> bool:
        return False

    def play(self, query: Optional[str] = None) -> bool:
        return False

    def pause(self) -> bool:
        return False

    def resume(self) -> bool:
        return False

    def next_track(self) -> bool:
        return False

    def previous_track(self) -> bool:
        return False

    def get_playback_state(self) -> PlaybackState:
        return PlaybackState(
            is_configured=False,
            is_playing=False,
            current_track=None,
        )

    def set_volume(self, volume_percent: int) -> bool:
        return False


class SoloistClient(BaseSpotifyClient):
    """Client for Spotify Soloist local WebSocket API."""

    def __init__(
        self,
        ws_url: str = "ws://127.0.0.1:9455",
        device_name: str = "Daqiao Speaker",
        timeout: float = 3.0,
    ) -> None:
        self.ws_url = ws_url
        self.device_name = device_name
        self.timeout = timeout

    def _send_command(
        self, command: str, extra: Optional[Dict[str, Any]] = None
    ) -> Optional[Dict[str, Any]]:
        try:
            from websockets.sync.client import connect
        except ImportError:
            logger.error("[ERROR] websockets package is required for SoloistClient")
            return None

        payload: Dict[str, Any] = {"type": "command", "command": command}
        if extra:
            payload.update(extra)

        try:
            with connect(self.ws_url, open_timeout=self.timeout) as ws:
                ws.send(json.dumps(payload))
                for _ in range(5):
                    raw = ws.recv(timeout=self.timeout)
                    data = json.loads(raw)
                    msg_type = data.get("type")
                    if msg_type in ("command_result", "playback_state", "auth_state"):
                        return data
                    if msg_type == "error":
                        logger.warning(
                            "[WARN] Soloist command %s failed: %s",
                            command,
                            data.get("message", "unknown error"),
                        )
                        return None
        except Exception as exc:
            logger.warning("[WARN] Soloist WebSocket error: %s", exc)
        return None

    def play(self, query: Optional[str] = None) -> bool:
        self._send_command("activate")
        extra = None
        if query and query.startswith("spotify:"):
            extra = {"uri": query}
        return self._send_command("play", extra) is not None

    def pause(self) -> bool:
        return self._send_command("pause") is not None

    def resume(self) -> bool:
        return self._send_command("play") is not None

    def next_track(self) -> bool:
        return self._send_command("skip_next") is not None

    def previous_track(self) -> bool:
        return self._send_command("skip_prev") is not None

    def set_volume(self, volume_percent: int) -> bool:
        vol = max(0, min(100, int(volume_percent)))
        return self._send_command("set_volume", {"volume": vol}) is not None

    def get_playback_state(self) -> PlaybackState:
        state = self._send_command("get_state")
        if not state or state.get("type") != "playback_state":
            return PlaybackState(
                is_configured=True,
                is_playing=False,
                current_track=None,
                device_name=self.device_name,
            )

        item = state.get("item") or {}
        dec = item.get("decorations") or {}
        identity = dec.get("identity") or {}
        playback = dec.get("playback") or {}
        pos = state.get("position") or {}
        title = identity.get("name") or ""
        creators = dec.get("creators") or []
        artists = [
            c.get("entity", {})
            .get("decorations", {})
            .get("identity", {})
            .get("name", "")
            for c in creators
            if isinstance(c, dict)
        ]
        artist = ", ".join(a for a in artists if a)
        album = (
            (dec.get("parent") or {})
            .get("entity", {})
            .get("decorations", {})
            .get("identity", {})
            .get("name", "")
        )
        covers = (dec.get("visual_identity") or {}).get("cover") or []
        cover_by_size = {
            c.get("size"): c.get("url", "")
            for c in covers
            if isinstance(c, dict) and c.get("url")
        }
        album_art_url = (
            cover_by_size.get("large")
            or cover_by_size.get("xlarge")
            or cover_by_size.get("default")
            or cover_by_size.get("small")
            or next(iter(cover_by_size.values()), "")
        )
        uri = item.get("uri") or ""
        track_id = uri.split(":")[-1] if uri.startswith("spotify:track:") else uri
        track = None
        if title:
            track = Track(
                id=track_id,
                title=title,
                artist=artist,
                album=album,
                album_art_url=album_art_url,
                duration_ms=int(playback.get("duration_ms") or 0),
                uri=uri,
            )
        return PlaybackState(
            is_configured=True,
            is_playing=state.get("status") == "playing",
            current_track=track,
            progress_ms=int(pos.get("position_ms") or 0),
            device_name=self.device_name,
            volume_percent=int(state.get("volume") or 0),
        )
