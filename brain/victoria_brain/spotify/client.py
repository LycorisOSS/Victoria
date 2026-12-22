#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import json
import logging
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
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


class SpotifyWebClient(BaseSpotifyClient):
    """Client for Spotify Web API."""

    def __init__(
        self,
        client_id: str = "",
        client_secret: str = "",
        access_token: str = "",
        refresh_token: str = "",
        redirect_uri: str = "http://127.0.0.1:13337/spotify/callback",
        device_name: str = "Victoria Speaker",
    ) -> None:
        self.client_id = client_id
        self.client_secret = client_secret
        self.access_token = access_token
        self.refresh_token = refresh_token
        self.redirect_uri = redirect_uri
        self.device_name = device_name
        self.base_url = "https://api.spotify.com/v1"
        self._target_device_id: Optional[str] = None
        self._target_device_expires_at = 0.0
        self.last_searched_track: Optional[Track] = None
        self._token_lock = threading.Lock()
        self._token_expires_at = 0.0
        self._token_fail_until = 0.0

    @property
    def is_configured(self) -> bool:
        return bool(self.access_token or (self.refresh_token and self.client_id))

    def _token_needs_refresh(self) -> bool:
        if not self.access_token:
            return True
        if self._token_expires_at > 0.0 and time.monotonic() >= self._token_expires_at:
            return True
        return False

    def _ensure_access_token(self) -> bool:
        if not self._token_needs_refresh():
            return True
        if not (self.refresh_token and self.client_id):
            return bool(self.access_token)

        with self._token_lock:
            if not self._token_needs_refresh():
                return True
            if time.monotonic() < self._token_fail_until:
                return bool(self.access_token)
            try:
                fields = {
                    "grant_type": "refresh_token",
                    "refresh_token": self.refresh_token,
                }
                headers = {"Content-Type": "application/x-www-form-urlencoded"}
                if self.client_secret:
                    auth_str = f"{self.client_id}:{self.client_secret}"
                    b64_auth = base64.b64encode(auth_str.encode("utf-8")).decode(
                        "utf-8"
                    )
                    headers["Authorization"] = f"Basic {b64_auth}"
                else:
                    fields["client_id"] = self.client_id
                data = urllib.parse.urlencode(fields).encode("utf-8")
                req = urllib.request.Request(
                    "https://accounts.spotify.com/api/token",
                    data=data,
                    headers=headers,
                    method="POST",
                )
                with urllib.request.urlopen(req, timeout=5.0) as resp:
                    if resp.status == 200:
                        payload = json.loads(resp.read().decode("utf-8"))
                        self.access_token = payload.get("access_token", "")
                        if payload.get("refresh_token"):
                            self.refresh_token = str(payload["refresh_token"])
                        expires_in = int(payload.get("expires_in", 3600))
                        self._token_expires_at = time.monotonic() + max(
                            60, expires_in - 120
                        )
                        return bool(self.access_token)
            except Exception as e:
                self._token_fail_until = time.monotonic() + 30.0
                logger.warning("Failed to refresh Spotify access token: %s", e)

        return False

    def _headers(self) -> Dict[str, str]:
        return {
            "Authorization": f"Bearer {self.access_token}",
            "Content-Type": "application/json",
        }

    @staticmethod
    def _parse_response(resp: Any) -> Optional[Any]:
        if resp.status == 204:
            return {}
        if resp.status in (200, 201):
            content = resp.read().decode("utf-8", errors="replace").strip()
            if not content:
                return {}
            try:
                return json.loads(content)
            except json.JSONDecodeError:
                return {}
        return None

    def _request(
        self, endpoint: str, method: str = "GET", data: Optional[Dict[str, Any]] = None
    ) -> Optional[Any]:
        if not self._ensure_access_token():
            return None

        url = f"{self.base_url}{endpoint}"
        body = json.dumps(data).encode("utf-8") if data is not None else None
        req = urllib.request.Request(
            url, data=body, headers=self._headers(), method=method
        )
        try:
            with urllib.request.urlopen(req, timeout=4.0) as resp:
                return self._parse_response(resp)
        except urllib.error.HTTPError as e:
            if e.code == 401 and self.refresh_token:
                self.access_token = ""
                if self._ensure_access_token():
                    req = urllib.request.Request(
                        url, data=body, headers=self._headers(), method=method
                    )
                    try:
                        with urllib.request.urlopen(req, timeout=4.0) as resp2:
                            return self._parse_response(resp2)
                    except Exception:
                        pass
            logger.warning("Spotify Web API error on %s: %s", url, e)
        except Exception as e:
            logger.warning("Spotify Web API error on %s: %s", url, e)
        return None

    def search_track_uri(self, query: str) -> Optional[str]:
        search_res = self._request(
            f"/search?q={urllib.parse.quote(query)}&type=track&limit=5"
        )
        tracks = search_res.get("tracks", {}).get("items", []) if search_res else []
        if not tracks:
            return None
        query_words = {w for w in query.lower().split() if len(w) > 1}
        if not query_words:
            best = tracks[0]
        else:

            def _score(track: Dict[str, Any]) -> int:
                name = str(track.get("name") or "").lower()
                artists = " ".join(
                    str(a.get("name") or "").lower()
                    for a in (track.get("artists") or [])
                    if isinstance(a, dict)
                )
                haystack = f"{name} {artists}"
                return sum(1 for w in query_words if w in haystack)

            best = max(tracks, key=_score)
        artists = ", ".join(
            str(a.get("name") or "").strip()
            for a in (best.get("artists") or [])
            if isinstance(a, dict) and a.get("name")
        )
        self.last_searched_track = Track(
            id=str(best.get("id") or best.get("uri") or ""),
            title=str(best.get("name") or "").strip(),
            artist=artists,
            album=str((best.get("album") or {}).get("name") or "").strip(),
            uri=str(best.get("uri") or ""),
            duration_ms=int(best.get("duration_ms") or 0),
        )
        return best.get("uri")

    def get_device_id(self) -> Optional[str]:
        now = time.monotonic()
        if self._target_device_id and now < self._target_device_expires_at:
            return self._target_device_id
        self._target_device_id = None
        data = self._request("/me/player/devices")
        if data and "devices" in data:
            for dev in data["devices"]:
                if (
                    self.device_name
                    and self.device_name.lower() in dev.get("name", "").lower()
                ):
                    self._target_device_id = dev.get("id")
                    self._target_device_expires_at = now + 30.0
                    return self._target_device_id
                if dev.get("is_active"):
                    self._target_device_id = dev.get("id")
            if data["devices"] and not self._target_device_id:
                self._target_device_id = data["devices"][0].get("id")
            if self._target_device_id:
                self._target_device_expires_at = now + 30.0
        return self._target_device_id

    def play(self, query: Optional[str] = None) -> bool:
        if not self.is_configured:
            return False
        payload: Dict[str, Any] = {}
        if query:
            uri = (
                query if query.startswith("spotify:") else self.search_track_uri(query)
            )
            if not uri:
                return False
            payload["uris"] = [uri]
        dev_id = self.get_device_id()
        endpoint = (
            f"/me/player/play?device_id={dev_id}" if dev_id else "/me/player/play"
        )
        res = self._request(endpoint, method="PUT", data=payload)
        return res is not None

    def pause(self) -> bool:
        if not self.is_configured:
            return False
        dev_id = self.get_device_id()
        endpoint = (
            f"/me/player/pause?device_id={dev_id}" if dev_id else "/me/player/pause"
        )
        res = self._request(endpoint, method="PUT")
        return res is not None

    def resume(self) -> bool:
        if not self.is_configured:
            return False
        dev_id = self.get_device_id()
        endpoint = (
            f"/me/player/play?device_id={dev_id}" if dev_id else "/me/player/play"
        )
        res = self._request(endpoint, method="PUT")
        return res is not None

    def next_track(self) -> bool:
        if not self.is_configured:
            return False
        dev_id = self.get_device_id()
        endpoint = (
            f"/me/player/next?device_id={dev_id}" if dev_id else "/me/player/next"
        )
        res = self._request(endpoint, method="POST")
        return res is not None

    def previous_track(self) -> bool:
        if not self.is_configured:
            return False
        dev_id = self.get_device_id()
        endpoint = (
            f"/me/player/previous?device_id={dev_id}"
            if dev_id
            else "/me/player/previous"
        )
        res = self._request(endpoint, method="POST")
        return res is not None

    def get_playback_state(self) -> PlaybackState:
        if not self.is_configured:
            return PlaybackState(is_configured=False, is_playing=False)
        self._ensure_access_token()
        data = self._request("/me/player")
        if not data or not isinstance(data.get("item"), dict):
            return PlaybackState(
                is_configured=True,
                is_playing=False,
                device_id=self.get_device_id() or "",
                access_token=self.access_token,
            )
        item = data["item"]
        track = Track(
            id=item.get("id", ""),
            title=item.get("name", "Unknown Track"),
            artist=", ".join(a.get("name", "") for a in item.get("artists", [])),
            album=item.get("album", {}).get("name", ""),
            album_art_url=(
                item.get("album", {}).get("images", [{}])[0].get("url", "")
                if item.get("album", {}).get("images")
                else ""
            ),
            duration_ms=item.get("duration_ms", 0),
            uri=item.get("uri", ""),
        )
        device = data.get("device") or {}
        return PlaybackState(
            is_configured=True,
            is_playing=data.get("is_playing", False),
            current_track=track,
            progress_ms=data.get("progress_ms", 0),
            volume_percent=int(device.get("volume_percent") or 0),
            device_name=str(device.get("name") or ""),
            device_id=str(device.get("id") or self.get_device_id() or ""),
            access_token=self.access_token,
        )

    def set_volume(self, volume_percent: int) -> bool:
        if not self.is_configured:
            return False
        vol = max(0, min(100, volume_percent))
        dev_id = self.get_device_id()
        endpoint = (
            f"/me/player/volume?volume_percent={vol}&device_id={dev_id}"
            if dev_id
            else f"/me/player/volume?volume_percent={vol}"
        )
        res = self._request(endpoint, method="PUT")
        return res is not None


class SoloistClient(BaseSpotifyClient):
    """Client for Spotify Soloist local WebSocket API."""

    def __init__(
        self,
        ws_url: str = "ws://127.0.0.1:9455",
        device_name: str = "Victoria Speaker",
        timeout: float = 3.0,
        web_client: Optional[SpotifyWebClient] = None,
    ) -> None:
        self.ws_url = ws_url
        self.device_name = device_name
        self.timeout = timeout
        self.web_client = web_client
        self._ws_lock = threading.Lock()
        self._ws: Any = None
        self._ws_ctx: Any = None
        self._last_track_id: str = ""
        self._last_progress_ms: int = 0
        self._last_progress_at: float = 0.0

    def close(self) -> None:
        with self._ws_lock:
            self._close_ws_locked()

    def _close_ws_locked(self) -> None:
        ctx = self._ws_ctx
        ws = self._ws
        self._ws_ctx = None
        self._ws = None
        if ctx is not None and hasattr(ctx, "__exit__"):
            try:
                ctx.__exit__(None, None, None)
            except Exception:
                pass
        elif ws is not None and hasattr(ws, "close"):
            try:
                ws.close()
            except Exception:
                pass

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

        expected_type = (
            "playback_state"
            if command == "get_state"
            else "auth_state"
            if command == "get_auth_state"
            else "command_result"
        )
        encoded = json.dumps(payload)
        with self._ws_lock:
            for attempt in range(2):
                try:
                    reused = self._ws is not None
                    if self._ws is None:
                        raw_conn = connect(self.ws_url, open_timeout=self.timeout)
                        self._ws_ctx = raw_conn
                        self._ws = (
                            raw_conn.__enter__()
                            if hasattr(raw_conn, "__enter__")
                            else raw_conn
                        )
                    if reused:
                        # Drain any stale server-push frames before sending a new command.
                        while True:
                            try:
                                self._ws.recv(timeout=0)
                            except TimeoutError:
                                break
                            except Exception:
                                break
                    self._ws.send(encoded)
                    deadline = time.monotonic() + self.timeout
                    while True:
                        remaining = deadline - time.monotonic()
                        if remaining <= 0:
                            break
                        raw = self._ws.recv(timeout=remaining)
                        data = json.loads(raw)
                        msg_type = data.get("type")
                        if msg_type == expected_type:
                            return data
                        if msg_type == "error":
                            err_msg = str(data.get("message", "unknown error"))
                            if command == "get_state" and "auth" in err_msg.lower():
                                logger.debug(
                                    "Soloist command %s waiting for auth: %s",
                                    command,
                                    err_msg,
                                )
                            else:
                                logger.warning(
                                    "[WARN] Soloist command %s failed: %s",
                                    command,
                                    err_msg,
                                )
                            return None
                    return None
                except Exception as exc:
                    self._close_ws_locked()
                    if attempt == 1:
                        logger.warning("[WARN] Soloist WebSocket error: %s", exc)
        return None

    @property
    def last_searched_track(self) -> Optional[Track]:
        if self.web_client is not None:
            return self.web_client.last_searched_track
        return None

    def play(self, query: Optional[str] = None) -> bool:
        self._send_command("activate")
        extra = None
        if query:
            if self.web_client is not None:
                self.web_client.last_searched_track = None
            if query.startswith("spotify:"):
                extra = {"uri": query}
            elif self.web_client and self.web_client.is_configured:
                uri = self.web_client.search_track_uri(query)
                if uri:
                    extra = {"uri": uri}
                else:
                    return self.web_client.play(query)
            else:
                return False
        if self._send_command("play", extra) is not None:
            return True
        if self.web_client and self.web_client.is_configured:
            return self.web_client.play(query)
        return False

    def pause(self) -> bool:
        if self._send_command("pause") is not None:
            return True
        if self.web_client and self.web_client.is_configured:
            return self.web_client.pause()
        return False

    def resume(self) -> bool:
        self._send_command("activate")
        if self._send_command("play") is not None:
            return True
        if self.web_client and self.web_client.is_configured:
            return self.web_client.resume()
        return False

    def next_track(self) -> bool:
        if self._send_command("skip_next") is not None:
            return True
        if self.web_client and self.web_client.is_configured:
            return self.web_client.next_track()
        return False

    def previous_track(self) -> bool:
        if self._send_command("skip_prev") is not None:
            return True
        if self.web_client and self.web_client.is_configured:
            return self.web_client.previous_track()
        return False

    def set_volume(self, volume_percent: int) -> bool:
        vol = max(0, min(100, int(volume_percent)))
        if self._send_command("set_volume", {"volume": vol}) is not None:
            return True
        if self.web_client and self.web_client.is_configured:
            return self.web_client.set_volume(vol)
        return False

    def _web_token(self) -> str:
        if self.web_client and self.web_client.is_configured:
            self.web_client._ensure_access_token()
            return self.web_client.access_token
        return ""

    @staticmethod
    def _as_dict(value: Any) -> Dict[str, Any]:
        return value if isinstance(value, dict) else {}

    @staticmethod
    def _safe_int(value: Any, default: int = 0) -> int:
        try:
            return int(value) if value is not None else default
        except (TypeError, ValueError):
            return default

    def get_playback_state(self) -> PlaybackState:
        state = self._send_command("get_state")
        access_token = self._web_token()
        if not isinstance(state, dict) or state.get("type") != "playback_state":
            if self.web_client and self.web_client.is_configured:
                return self.web_client.get_playback_state()
            return PlaybackState(
                is_configured=True,
                is_playing=False,
                current_track=None,
                device_name=self.device_name,
                access_token=access_token,
            )

        if (
            state.get("is_active") is False
            and self.web_client
            and self.web_client.is_configured
        ):
            web_state = self.web_client.get_playback_state()
            if web_state.current_track is not None:
                return web_state

        item = self._as_dict(state.get("item"))
        dec = self._as_dict(item.get("decorations"))
        identity = self._as_dict(dec.get("identity"))
        playback = self._as_dict(dec.get("playback"))
        pos = self._as_dict(state.get("position"))
        title = str(identity.get("name") or "")
        creators = dec.get("creators")
        if not isinstance(creators, list):
            creators = []
        artists = [
            str(
                self._as_dict(
                    self._as_dict(
                        self._as_dict(c.get("entity")).get("decorations")
                    ).get("identity")
                ).get("name")
                or ""
            )
            for c in creators
            if isinstance(c, dict)
        ]
        artist = ", ".join(a for a in artists if a)
        parent_entity = self._as_dict(self._as_dict(dec.get("parent")).get("entity"))
        album = str(
            self._as_dict(
                self._as_dict(parent_entity.get("decorations")).get("identity")
            ).get("name")
            or ""
        )
        covers = self._as_dict(dec.get("visual_identity")).get("cover")
        if not isinstance(covers, list):
            covers = []
        cover_by_size = {
            c.get("size"): str(c.get("url") or "")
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
        raw_uri = item.get("uri")
        uri = raw_uri if isinstance(raw_uri, str) else ""
        track_id = uri.split(":")[-1] if uri.startswith("spotify:track:") else uri
        track = None
        if title:
            track = Track(
                id=track_id,
                title=title,
                artist=artist,
                album=album,
                album_art_url=album_art_url,
                duration_ms=self._safe_int(playback.get("duration_ms"), 0),
                uri=uri,
            )
        is_playing = state.get("status") == "playing"
        raw_pos = pos.get("position_ms")
        now_mono = time.monotonic()
        if raw_pos is not None:
            progress_ms = self._safe_int(raw_pos, 0)
            self._last_track_id = track_id
            self._last_progress_ms = progress_ms
            self._last_progress_at = now_mono
        elif (
            track_id and track_id == self._last_track_id and self._last_progress_at > 0
        ):
            elapsed_ms = (
                int((now_mono - self._last_progress_at) * 1000) if is_playing else 0
            )
            progress_ms = self._last_progress_ms + max(0, elapsed_ms)
            if track is not None and track.duration_ms > 0:
                progress_ms = min(progress_ms, track.duration_ms)
        else:
            progress_ms = 0
            self._last_track_id = track_id
            self._last_progress_ms = 0
            self._last_progress_at = now_mono

        return PlaybackState(
            is_configured=True,
            is_playing=is_playing,
            current_track=track,
            progress_ms=progress_ms,
            device_name=self.device_name,
            volume_percent=self._safe_int(state.get("volume"), 0),
            access_token=access_token,
        )
