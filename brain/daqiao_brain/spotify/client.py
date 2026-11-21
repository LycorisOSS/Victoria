#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import json
import logging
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


class SpotifyWebClient(BaseSpotifyClient):
    """Client for Spotify Web API."""

    def __init__(
        self,
        client_id: str = "",
        client_secret: str = "",
        access_token: str = "",
        refresh_token: str = "",
        redirect_uri: str = "http://127.0.0.1:8888/callback",
        device_name: str = "Daqiao Speaker",
    ) -> None:
        self.client_id = client_id
        self.client_secret = client_secret
        self.access_token = access_token
        self.refresh_token = refresh_token
        self.redirect_uri = redirect_uri
        self.device_name = device_name
        self.base_url = "https://api.spotify.com/v1"
        self._target_device_id: Optional[str] = None

    @property
    def is_configured(self) -> bool:
        return bool(
            self.access_token
            or self.refresh_token
            or (self.client_id and self.client_secret)
        )

    def _ensure_access_token(self) -> bool:
        if self.access_token:
            return True

        if self.refresh_token and self.client_id:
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
                        return bool(self.access_token)
            except Exception as e:
                logger.warning("Failed to refresh Spotify access token: %s", e)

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
        except urllib.error.HTTPError as e:
            if e.code == 401 and self.refresh_token:
                self.access_token = ""
                if self._ensure_access_token():
                    req = urllib.request.Request(
                        url, data=body, headers=self._headers(), method=method
                    )
                    try:
                        with urllib.request.urlopen(req, timeout=4.0) as resp2:
                            if resp2.status in (200, 201):
                                content = resp2.read()
                                return (
                                    json.loads(content.decode("utf-8"))
                                    if content
                                    else {}
                                )
                            elif resp2.status == 204:
                                return {}
                    except Exception:
                        pass
            logger.warning("Spotify Web API error on %s: %s", url, e)
        except Exception as e:
            logger.warning("Spotify Web API error on %s: %s", url, e)
        return None

    def get_device_id(self) -> Optional[str]:
        if self._target_device_id:
            return self._target_device_id
        data = self._request("/me/player/devices")
        if data and "devices" in data:
            for dev in data["devices"]:
                if (
                    self.device_name
                    and self.device_name.lower() in dev.get("name", "").lower()
                ):
                    self._target_device_id = dev.get("id")
                    return self._target_device_id
                if dev.get("is_active"):
                    self._target_device_id = dev.get("id")
            if data["devices"] and not self._target_device_id:
                self._target_device_id = data["devices"][0].get("id")
        return self._target_device_id

    def play(self, query: Optional[str] = None) -> bool:
        if not self.is_configured:
            return False
        payload: Dict[str, Any] = {}
        if query:
            search_res = self._request(
                f"/search?q={urllib.parse.quote(query)}&type=track&limit=1"
            )
            tracks = search_res.get("tracks", {}).get("items", []) if search_res else []
            if tracks:
                payload["uris"] = [tracks[0]["uri"]]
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
        data = self._request("/me/player/currently-playing")
        if not data or "item" not in data:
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
