#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from dataclasses import dataclass
from typing import Any, Dict, Optional


@dataclass
class Track:
    id: str
    title: str
    artist: str
    album: str = ""
    album_art_url: str = ""
    duration_ms: int = 180000
    uri: str = ""

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "title": self.title,
            "artist": self.artist,
            "album": self.album,
            "album_art_url": self.album_art_url,
            "duration_ms": self.duration_ms,
            "uri": self.uri,
        }


@dataclass
class PlaybackState:
    is_configured: bool = True
    is_playing: bool = False
    current_track: Optional[Track] = None
    progress_ms: int = 0
    volume_percent: int = 0
    device_name: str = ""
    device_id: str = ""
    access_token: str = ""

    def to_dict(self) -> Dict[str, Any]:
        return {
            "is_configured": self.is_configured,
            "is_playing": self.is_playing,
            "current_track": self.current_track.to_dict()
            if self.current_track
            else None,
            "progress_ms": self.progress_ms,
            "volume_percent": self.volume_percent,
            "device_name": self.device_name,
            "device_id": self.device_id,
            "access_token": self.access_token,
        }
