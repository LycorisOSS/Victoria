#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import logging
import urllib.error
import urllib.request
from abc import ABC, abstractmethod
from typing import Any, Dict, List, Optional

from .models import PlaybackState, Track

logger = logging.getLogger(__name__)


class BaseSpotifyClient(ABC):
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


class MockSpotifyClient(BaseSpotifyClient):
    """In-memory simulated Spotify client for offline testing and thesis demo."""

    def __init__(self) -> None:
        self.playlist: List[Track] = [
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
        self._current_index = 0
        self._state = PlaybackState(
            is_playing=False,
            current_track=self.playlist[0],
            progress_ms=0,
            volume_percent=75,
            device_name="Daqiao Speaker",
        )

    def play(self, query: Optional[str] = None) -> bool:
        if query:
            q_lower = query.lower()
            for idx, track in enumerate(self.playlist):
                if q_lower in track.title.lower() or q_lower in track.artist.lower():
                    self._current_index = idx
                    break
        self._state.current_track = self.playlist[self._current_index]
        self._state.is_playing = True
        self._state.progress_ms = 0
        return True

    def pause(self) -> bool:
        self._state.is_playing = False
        return True

    def resume(self) -> bool:
        self._state.is_playing = True
        return True

    def next_track(self) -> bool:
        self._current_index = (self._current_index + 1) % len(self.playlist)
        self._state.current_track = self.playlist[self._current_index]
        self._state.is_playing = True
        self._state.progress_ms = 0
        return True

    def previous_track(self) -> bool:
        self._current_index = (self._current_index - 1) % len(self.playlist)
        self._state.current_track = self.playlist[self._current_index]
        self._state.is_playing = True
        self._state.progress_ms = 0
        return True

    def get_playback_state(self) -> PlaybackState:
        return self._state

    def set_volume(self, volume_percent: int) -> bool:
        self._state.volume_percent = max(0, min(100, volume_percent))
        return True


class SpotifyWebClient(BaseSpotifyClient):
    """Client for Spotify Web API."""

    def __init__(self, access_token: str = "") -> None:
        self.access_token = access_token
        self.base_url = "https://api.spotify.com/v1"

    def _headers(self) -> Dict[str, str]:
        return {
            "Authorization": f"Bearer {self.access_token}",
            "Content-Type": "application/json",
        }

    def _request(
        self, endpoint: str, method: str = "GET", data: Optional[Dict[str, Any]] = None
    ) -> Optional[Any]:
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
        payload = {}
        if query:
            # Search track
            search_res = self._request(
                f"/search?q={urllib.parse.quote(query)}&type=track&limit=1"
            )
            tracks = search_res.get("tracks", {}).get("items", []) if search_res else []
            if tracks:
                payload["uris"] = [tracks[0]["uri"]]
        res = self._request("/me/player/play", method="PUT", data=payload)
        return res is not None

    def pause(self) -> bool:
        res = self._request("/me/player/pause", method="PUT")
        return res is not None

    def resume(self) -> bool:
        res = self._request("/me/player/play", method="PUT")
        return res is not None

    def next_track(self) -> bool:
        res = self._request("/me/player/next", method="POST")
        return res is not None

    def previous_track(self) -> bool:
        res = self._request("/me/player/previous", method="POST")
        return res is not None

    def get_playback_state(self) -> PlaybackState:
        data = self._request("/me/player/currently-playing")
        if not data or "item" not in data:
            return PlaybackState(is_playing=False)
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
            is_playing=data.get("is_playing", False),
            current_track=track,
            progress_ms=data.get("progress_ms", 0),
        )

    def set_volume(self, volume_percent: int) -> bool:
        vol = max(0, min(100, volume_percent))
        res = self._request(f"/me/player/volume?volume_percent={vol}", method="PUT")
        return res is not None
