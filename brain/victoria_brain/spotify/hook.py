#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from typing import Any, Dict, Optional

from ..hooks.base import BaseHook, HookResult
from ..i18n import detect_language, t
from .client import BaseSpotifyClient, UnconfiguredSpotifyClient
from .parser import SpotifyIntentParser


class SpotifyHook(BaseHook):
    """Voice hook for Spotify playback control."""

    def __init__(self, client: Optional[BaseSpotifyClient] = None):
        self.client = client or UnconfiguredSpotifyClient()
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
            return HookResult(
                handled=True,
                response=t("spotify.not_configured", lang=lang),
                data={"status": "not_configured"},
            )

        action = intent.action
        success = False
        reply = ""

        current_state = None
        if action == "play":
            success = self.client.play(intent.query)
            searched = getattr(self.client, "last_searched_track", None)
            current_state = self.client.get_playback_state()
            track = (
                searched
                if (intent.query and searched and searched.title)
                else current_state.current_track
            )
            if track and track.title:
                reply = t(
                    "spotify.now_playing",
                    lang=lang,
                    title=track.title,
                    artist=track.artist or "Spotify",
                )
            else:
                reply = t("spotify.now_playing_generic", lang=lang)

        elif action == "pause":
            success = self.client.pause()
            reply = t("spotify.paused", lang=lang)

        elif action == "resume":
            success = self.client.resume()
            current_state = self.client.get_playback_state()
            track = current_state.current_track
            if track:
                reply = t("spotify.resumed", lang=lang, title=track.title)
            else:
                reply = t("spotify.resumed_generic", lang=lang)

        elif action == "next":
            success = self.client.next_track()
            current_state = self.client.get_playback_state()
            track = current_state.current_track
            if track:
                reply = t(
                    "spotify.skipped",
                    lang=lang,
                    title=track.title,
                    artist=track.artist,
                )
            else:
                reply = t("spotify.skipped", lang=lang, title="Next", artist="Spotify")

        elif action == "previous":
            success = self.client.previous_track()
            current_state = self.client.get_playback_state()
            track = current_state.current_track
            if track:
                reply = t(
                    "spotify.skipped_previous",
                    lang=lang,
                    title=track.title,
                    artist=track.artist,
                )
            else:
                reply = t(
                    "spotify.skipped_previous",
                    lang=lang,
                    title="Previous",
                    artist="Spotify",
                )

        elif action == "query":
            current_state = self.client.get_playback_state()
            track = current_state.current_track
            if track and current_state.is_playing:
                reply = t(
                    "spotify.query_playing",
                    lang=lang,
                    title=track.title,
                    artist=track.artist,
                )
            else:
                reply = t("spotify.query_no_playback", lang=lang)
            success = True

        elif action == "volume":
            if intent.target_value is not None:
                vol = max(0, min(100, intent.target_value))
            else:
                state = self.client.get_playback_state()
                base = state.volume_percent if state.volume_percent > 0 else 50
                delta = -15 if intent.query == "down" else 15
                vol = max(0, min(100, base + delta))
            success = self.client.set_volume(vol)
            reply = t("spotify.volume_set", lang=lang, volume=vol)

        if current_state is None:
            current_state = self.client.get_playback_state()
        if not success:
            if str(lang).startswith("vi"):
                reply = "Spotify không thể thực hiện lệnh này lúc này."
            elif str(lang).startswith("ja"):
                reply = "Spotifyで操作を実行できませんでした。"
            else:
                reply = "Spotify could not run that command right now."
        return HookResult(
            handled=True,
            response=reply,
            data={
                "action": action,
                "success": success,
                "playback": current_state.to_dict(),
            },
        )
