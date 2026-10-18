#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import json
import logging
import re
import urllib.error
import urllib.parse
import urllib.request
from abc import ABC, abstractmethod
from typing import Any, Dict, List, Optional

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
    """Fallback client when Spotify credentials are not provided."""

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


class MockSpotifyClient(BaseSpotifyClient):
    """In-memory simulated Spotify client with dynamic track generation for testing."""

    def __init__(
        self,
        configured: bool = True,
        playlist: Optional[List[Track]] = None,
    ) -> None:
        self._configured = configured
        self.playlist: List[Track] = (
            list(playlist)
            if playlist is not None
            else [
                Track(
                    id="track_1",
                    title="Dung Lam Trai Tim Anh Dau",
                    artist="Son Tung M-TP",
                    album="Single",
                    duration_ms=210000,
                    uri="spotify:track:demo1",
                ),
                Track(
                    id="track_2",
                    title="Lofi Study Session",
                    artist="ChilledCow",
                    album="Midnight Beats",
                    duration_ms=180000,
                    uri="spotify:track:demo2",
                ),
                Track(
                    id="track_3",
                    title="Nang Tho",
                    artist="Hoang Dung",
                    album="25",
                    duration_ms=250000,
                    uri="spotify:track:demo3",
                ),
            ]
        )
        self._current_index = 0
        self._state = PlaybackState(
            is_configured=self._configured,
            is_playing=False,
            current_track=self.playlist[0] if self.playlist else None,
            progress_ms=0,
            volume_percent=75,
            device_name="Daqiao Speaker",
        )

    @property
    def is_configured(self) -> bool:
        return self._configured

    def _resolve_query_to_track(self, query: str) -> Track:
        q = query.strip()
        lower = q.lower()

        if " cua " in lower:
            parts = re.split(r"\s+cua\s+", q, flags=re.IGNORECASE, maxsplit=1)
            title = parts[0].strip().title()
            artist = parts[1].strip().title()
        elif " by " in lower:
            parts = re.split(r"\s+by\s+", q, flags=re.IGNORECASE, maxsplit=1)
            title = parts[0].strip().title()
            artist = parts[1].strip().title()
        elif lower.startswith("nhac "):
            artist = q[5:].strip().title()
            title = f"{artist} Top Hits"
        else:
            title = q.title()
            artist = "Spotify"

        track_id = f"mock_{abs(hash(query)) % 100000}"
        return Track(
            id=track_id,
            title=title,
            artist=artist,
            album="Spotify",
            duration_ms=180000,
            uri=f"spotify:track:{track_id}",
        )

    def play(self, query: Optional[str] = None) -> bool:
        if not self._configured:
            return False

        if query:
            q_lower = query.lower()
            matched_idx = None
            for idx, track in enumerate(self.playlist):
                if q_lower in track.title.lower() or q_lower in track.artist.lower():
                    matched_idx = idx
                    break

            if matched_idx is not None:
                self._current_index = matched_idx
            else:
                new_track = self._resolve_query_to_track(query)
                self.playlist.append(new_track)
                self._current_index = len(self.playlist) - 1
        elif not self.playlist:
            default_track = Track(
                id="track_default",
                title="Discover Weekly",
                artist="Spotify",
                album="Personalized",
                duration_ms=180000,
                uri="spotify:playlist:discover",
            )
            self.playlist.append(default_track)
            self._current_index = 0

        self._state.current_track = self.playlist[self._current_index]
        self._state.is_playing = True
        self._state.progress_ms = 0
        return True

    def pause(self) -> bool:
        if not self._configured:
            return False
        self._state.is_playing = False
        return True

    def resume(self) -> bool:
        if not self._configured:
            return False
        self._state.is_playing = True
        return True

    def next_track(self) -> bool:
        if not self._configured or not self.playlist:
            return False
        self._current_index = (self._current_index + 1) % len(self.playlist)
        self._state.current_track = self.playlist[self._current_index]
        self._state.is_playing = True
        self._state.progress_ms = 0
        return True

    def previous_track(self) -> bool:
        if not self._configured or not self.playlist:
            return False
        self._current_index = (self._current_index - 1) % len(self.playlist)
        self._state.current_track = self.playlist[self._current_index]
        self._state.is_playing = True
        self._state.progress_ms = 0
        return True

    def get_playback_state(self) -> PlaybackState:
        return self._state

    def set_volume(self, volume_percent: int) -> bool:
        if not self._configured:
            return False
        self._state.volume_percent = max(0, min(100, volume_percent))
        return True


class SpotifyWebClient(BaseSpotifyClient):
    """Client for Spotify Web API."""

    def __init__(
        self,
        client_id: str = "",
        client_secret: str = "",
        access_token: str = "",
        redirect_uri: str = "http://localhost:8888/callback",
    ) -> None:
        self.client_id = client_id
        self.client_secret = client_secret
        self.access_token = access_token
        self.redirect_uri = redirect_uri
        self.base_url = "https://api.spotify.com/v1"

    @property
    def is_configured(self) -> bool:
        return bool(self.access_token or (self.client_id and self.client_secret))

    def _ensure_access_token(self) -> bool:
        if self.access_token:
            return True
        if not (self.client_id and self.client_secret):
            return False

        try:
            auth_str = f"{self.client_id}:{self.client_secret}"
            b64_auth = base64.b64encode(auth_str.encode("utf-8")).decode("utf-8")
            data = urllib.parse.urlencode({"grant_type": "client_credentials"}).encode(
                "utf-8"
            )
            req = urllib.request.Request(
                "https://accounts.spotify.com/api/token",
                data=data,
                headers={
                    "Authorization": f"Basic {b64_auth}",
                    "Content-Type": "application/x-www-form-urlencoded",
                },
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=5.0) as resp:
                if resp.status == 200:
                    payload = json.loads(resp.read().decode("utf-8"))
                    self.access_token = payload.get("access_token", "")
                    return bool(self.access_token)
        except Exception as e:
            logger.warning("Failed to authenticate with Spotify Accounts API: %s", e)
        return False

    def _headers(self) -> Dict[str, str]:
        return {
            "Authorization": f"Bearer {self.access_token}",
            "Content-Type": "application/json",
        }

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
                if resp.status in (200, 201):
                    content = resp.read()
                    return json.loads(content.decode("utf-8")) if content else {}
                elif resp.status == 204:
                    return {}
        except Exception as e:
            logger.warning("Spotify Web API error on %s: %s", url, e)
        return None

    def play(self, query: Optional[str] = None) -> bool:
        if not self.is_configured:
            return False
        payload = {}
        if query:
            search_res = self._request(
                f"/search?q={urllib.parse.quote(query)}&type=track&limit=1"
            )
            tracks = search_res.get("tracks", {}).get("items", []) if search_res else []
            if tracks:
                payload["uris"] = [tracks[0]["uri"]]
        res = self._request("/me/player/play", method="PUT", data=payload)
        return res is not None

    def pause(self) -> bool:
        if not self.is_configured:
            return False
        res = self._request("/me/player/pause", method="PUT")
        return res is not None

    def resume(self) -> bool:
        if not self.is_configured:
            return False
        res = self._request("/me/player/play", method="PUT")
        return res is not None

    def next_track(self) -> bool:
        if not self.is_configured:
            return False
        res = self._request("/me/player/next", method="POST")
        return res is not None

    def previous_track(self) -> bool:
        if not self.is_configured:
            return False
        res = self._request("/me/player/previous", method="POST")
        return res is not None

    def get_playback_state(self) -> PlaybackState:
        if not self.is_configured:
            return PlaybackState(is_configured=False, is_playing=False)
        data = self._request("/me/player/currently-playing")
        if not data or "item" not in data:
            return PlaybackState(is_configured=True, is_playing=False)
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
        return PlaybackState(
            is_configured=True,
            is_playing=data.get("is_playing", False),
            current_track=track,
            progress_ms=data.get("progress_ms", 0),
        )

    def set_volume(self, volume_percent: int) -> bool:
        if not self.is_configured:
            return False
        vol = max(0, min(100, volume_percent))
        res = self._request(f"/me/player/volume?volume_percent={vol}", method="PUT")
        return res is not None
