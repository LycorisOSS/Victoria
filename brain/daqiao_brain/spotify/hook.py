#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from typing import Any, Dict, Optional

from ..hooks.base import BaseHook, HookResult
from ..hooks.smarthome import detect_language
from .client import BaseSpotifyClient, MockSpotifyClient
from .parser import SpotifyIntentParser


class SpotifyHook(BaseHook):
    """Voice hook for Spotify playback control."""

    def __init__(self, client: Optional[BaseSpotifyClient] = None):
        self.client = client or MockSpotifyClient()
        self.parser = SpotifyIntentParser()

    @property
    def name(self) -> str:
        return "spotify"

    def can_handle(self, query: str) -> bool:
        return self.parser.parse(query) is not None

    def execute(self, query: str, context: Dict[str, Any]) -> HookResult:
        intent = self.parser.parse(query)
        if not intent:
            return HookResult(handled=False)

        lang = context.get("language") or detect_language(query)

        if not self.client.is_configured:
            reply = (
                "Spotify chưa được cấu hình. Vui lòng thiết lập thông tin Spotify trong cài đặt."
                if lang == "vi"
                else "Spotify is not configured. Please set your Spotify credentials in daqiao.toml."
            )
            return HookResult(
                handled=True,
                response=reply,
                data={"status": "not_configured"},
            )

        action = intent.action
        success = False
        reply = ""

        if action == "play":
            success = self.client.play(intent.query)
            state = self.client.get_playback_state()
            track = state.current_track
            if track:
                reply = (
                    f"Đang phát bài {track.title} của {track.artist} trên Spotify."
                    if lang == "vi"
                    else f"Now playing {track.title} by {track.artist} on Spotify."
                )
            else:
                reply = (
                    "Đang phát nhạc trên Spotify."
                    if lang == "vi"
                    else "Playing Spotify music."
                )

        elif action == "pause":
            success = self.client.pause()
            reply = "Đã tạm dừng nhạc." if lang == "vi" else "Spotify playback paused."

        elif action == "resume":
            success = self.client.resume()
            state = self.client.get_playback_state()
            track = state.current_track
            title_str = f" bài {track.title}" if track else ""
            title_en = f" {track.title}" if track else ""
            reply = (
                f"Tiếp tục phát{title_str}."
                if lang == "vi"
                else f"Resuming playback{title_en}."
            )

        elif action == "next":
            success = self.client.next_track()
            state = self.client.get_playback_state()
            track = state.current_track
            if track:
                reply = (
                    f"Chuyển sang bài {track.title} của {track.artist}."
                    if lang == "vi"
                    else f"Skipped to {track.title} by {track.artist}."
                )
            else:
                reply = (
                    "Đã chuyển sang bài tiếp theo."
                    if lang == "vi"
                    else "Skipped to next track."
                )

        elif action == "previous":
            success = self.client.previous_track()
            state = self.client.get_playback_state()
            track = state.current_track
            if track:
                reply = (
                    f"Quay lại bài {track.title} của {track.artist}."
                    if lang == "vi"
                    else f"Playing previous track: {track.title} by {track.artist}."
                )
            else:
                reply = (
                    "Đã quay lại bài trước."
                    if lang == "vi"
                    else "Playing previous track."
                )

        elif action == "query":
            state = self.client.get_playback_state()
            track = state.current_track
            if track and state.is_playing:
                reply = (
                    f"Đang phát bài {track.title} của {track.artist}."
                    if lang == "vi"
                    else f"Currently playing {track.title} by {track.artist}."
                )
            else:
                reply = (
                    "Hiện không có bài hát nào đang phát."
                    if lang == "vi"
                    else "No music is currently playing."
                )
            success = True

        elif action == "volume":
            vol = intent.target_value or 70
            success = self.client.set_volume(vol)
            reply = (
                f"Đã đặt âm lượng Spotify mức {vol}%."
                if lang == "vi"
                else f"Spotify volume set to {vol}%."
            )

        current_state = self.client.get_playback_state()
        return HookResult(
            handled=True,
            response=reply,
            data={
                "action": action,
                "success": success,
                "playback": current_state.to_dict(),
            },
        )
