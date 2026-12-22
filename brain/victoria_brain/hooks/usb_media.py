#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Restricted smart-speaker audio playback from connected USB storage."""

import os
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any, List, Optional

from .base import BaseHook, HookResult

AUDIO_EXTENSIONS = {".wav", ".mp3", ".flac", ".ogg", ".m4a"}

_STOP_WORDS = ("stop", "pause", "dừng", "tạm dừng", "ngừng")
_NEXT_WORDS = ("next", "skip", "chuyển bài", "bài tiếp")
_LIST_WORDS = ("list music", "list songs", "usb music", "nhạc usb", "danh sách nhạc")
_PLAY_WORDS = ("play", "phát", "mở nhạc", "nghe")


class UsbMediaPlayer:
    """Manages local USB audio playback via ffplay, mpg123, or aplay."""

    _TRACK_CACHE_TTL_S = 10.0

    def __init__(self, usb_root: Path = Path("/run/victoria/usb")) -> None:
        self.usb_root = usb_root
        self._proc: Optional[subprocess.Popen] = None
        self._tracks: List[Path] = []
        self._index: int = -1
        self._tracks_cache: List[Path] = []
        self._tracks_cached_at: float = 0.0
        self._tracks_cache_max: int = 0

    def invalidate_cache(self) -> None:
        self._tracks_cache = []
        self._tracks_cached_at = 0.0
        self._tracks_cache_max = 0

    @property
    def is_playing(self) -> bool:
        return self._proc is not None and self._proc.poll() is None

    def list_tracks(self, max_tracks: int = 100) -> List[Path]:
        if not self.usb_root.is_dir():
            self.invalidate_cache()
            return []
        now = time.monotonic()
        if (
            self._tracks_cached_at > 0.0
            and (now - self._tracks_cached_at) < self._TRACK_CACHE_TTL_S
            and max_tracks <= self._tracks_cache_max
        ):
            return list(self._tracks_cache[:max_tracks])
        tracks: List[Path] = []
        for root, _dirs, files in os.walk(self.usb_root):
            for name in sorted(files):
                if len(tracks) >= max_tracks:
                    self._tracks_cache = list(tracks)
                    self._tracks_cached_at = now
                    self._tracks_cache_max = max_tracks
                    return tracks
                path = Path(root) / name
                if path.suffix.lower() in AUDIO_EXTENSIONS:
                    tracks.append(path)
        self._tracks_cache = list(tracks)
        self._tracks_cached_at = now
        self._tracks_cache_max = max_tracks
        return tracks

    def find_track(self, query: str) -> Optional[Path]:
        tracks = self.list_tracks()
        if not tracks:
            return None
        q = query.lower()
        for track in tracks:
            if track.name.lower() in q or track.stem.lower() in q:
                return track
        return tracks[0]

    def play(self, track: Path) -> bool:
        self.stop()
        cmd = self._build_command(track)
        if not cmd:
            return False
        self._proc = subprocess.Popen(
            cmd,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        self._tracks = self.list_tracks()
        if track in self._tracks:
            self._index = self._tracks.index(track)
        return True

    def next_track(self) -> Optional[Path]:
        tracks = self.list_tracks()
        if not tracks:
            return None
        for offset in range(1, len(tracks) + 1):
            idx = (self._index + offset) % len(tracks)
            target = tracks[idx]
            if self.play(target):
                return target
        return None

    def stop(self) -> bool:
        was_playing = self.is_playing
        if self._proc is not None:
            try:
                self._proc.terminate()
                self._proc.wait(timeout=2)
            except Exception:
                try:
                    self._proc.kill()
                    self._proc.wait(timeout=1)
                except Exception:
                    pass
            self._proc = None
        return was_playing

    @staticmethod
    def _build_command(track: Path) -> Optional[List[str]]:
        if shutil.which("ffplay"):
            return ["ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", str(track)]
        if track.suffix.lower() == ".mp3" and shutil.which("mpg123"):
            return ["mpg123", "-q", str(track)]
        if track.suffix.lower() == ".wav" and shutil.which("aplay"):
            return ["aplay", "-q", str(track)]
        return None


class UsbMediaHook(BaseHook):
    """Plays local audio files from USB within a restricted action set."""

    def __init__(self, player: Optional[UsbMediaPlayer] = None) -> None:
        self.player = player or UsbMediaPlayer()

    @property
    def name(self) -> str:
        return "usb_media"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        if self.player.is_playing and any(w in q for w in _STOP_WORDS + _NEXT_WORDS):
            return True
        if any(w in q for w in _LIST_WORDS):
            return True
        if any(w in q for w in _PLAY_WORDS):
            tracks = self.player.list_tracks()
            if not tracks:
                return False
            if "usb" in q:
                return True
            return any(t.stem.lower() in q or t.name.lower() in q for t in tracks)
        return False

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        q = query.lower()
        if self.player.is_playing and any(w in q for w in _STOP_WORDS):
            stopped = self.player.stop()
            msg = "Stopped USB audio." if stopped else "No USB audio is playing."
            return HookResult(handled=True, response=msg)

        if any(w in q for w in _NEXT_WORDS):
            tracks = self.player.list_tracks()
            if not tracks:
                return HookResult(handled=True, response="No audio tracks on USB.")
            track = self.player.next_track()
            if track is None:
                return HookResult(
                    handled=True,
                    response="No audio player available or track failed to play.",
                )
            return HookResult(handled=True, response=f"Playing {track.name}.")

        if any(w in q for w in _LIST_WORDS):
            tracks = self.player.list_tracks(max_tracks=10)
            if not tracks:
                return HookResult(handled=True, response="No audio files found on USB.")
            names = "; ".join(t.name for t in tracks)
            return HookResult(handled=True, response=f"USB audio: {names}")

        track = self.player.find_track(query)
        if track is None:
            return HookResult(handled=True, response="No audio files found on USB.")
        if not self.player.play(track):
            return HookResult(
                handled=True,
                response="No local audio player is available for that file.",
            )
        return HookResult(handled=True, response=f"Playing {track.name}.")
