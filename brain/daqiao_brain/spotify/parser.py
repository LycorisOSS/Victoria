#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
from dataclasses import dataclass
from typing import Optional

from ..db import normalize_query


@dataclass
class SpotifyIntent:
    action: str  # "play", "pause", "resume", "next", "previous", "query", "volume"
    query: Optional[str] = None
    target_value: Optional[int] = None
    raw_query: str = ""


def _has_phrase(folded: str, phrase: str) -> bool:
    return bool(re.search(rf"\b{re.escape(phrase)}\b", folded))


class SpotifyIntentParser:
    """Parses natural language music playback commands in Vietnamese and English."""

    def parse(self, text: str) -> Optional[SpotifyIntent]:
        folded = normalize_query(text, strip_diacritics=True)
        if not folded:
            return None

        # 1. Volume command
        if any(_has_phrase(folded, w) for w in ["am luong", "volume"]):
            num_match = re.search(r"\b(\d+)\s*(%|percent)?\b", folded)
            vol = int(num_match.group(1)) if num_match else 70
            return SpotifyIntent(action="volume", target_value=vol, raw_query=text)

        # 2. Skip / next track
        if any(
            _has_phrase(folded, w)
            for w in [
                "bai tiep theo",
                "chuyen bai",
                "chuyen bai hat",
                "next song",
                "next track",
                "skip song",
                "skip this song",
                "skip",
            ]
        ):
            return SpotifyIntent(action="next", raw_query=text)

        # 3. Previous track
        if any(
            _has_phrase(folded, w)
            for w in [
                "bai truoc",
                "quay lai bai truoc",
                "previous song",
                "previous track",
                "play previous",
            ]
        ):
            return SpotifyIntent(action="previous", raw_query=text)

        # 4. Pause / Stop music
        if any(
            _has_phrase(folded, w)
            for w in [
                "tam dung nhac",
                "tam dung",
                "dung nhac",
                "ngung phat",
                "pause music",
                "pause",
                "stop music",
            ]
        ):
            return SpotifyIntent(action="pause", raw_query=text)

        # 5. Resume
        if any(
            _has_phrase(folded, w)
            for w in [
                "tiep tuc phat",
                "tiep tuc",
                "phat tiep",
                "resume music",
                "resume",
            ]
        ):
            return SpotifyIntent(action="resume", raw_query=text)

        # 6. Query currently playing
        if any(
            _has_phrase(folded, w)
            for w in [
                "dang phat bai gi",
                "bai hat gi day",
                "ten bai hat",
                "what song is this",
                "what song is playing",
                "what is playing",
                "currently playing",
            ]
        ):
            return SpotifyIntent(action="query", raw_query=text)

        # 7. Play music (optionally with song/artist query)
        play_prefixes = [
            "phat bai hat",
            "phat bai",
            "phat nhac",
            "bat bai hat",
            "bat bai",
            "bat nhac",
            "play song",
            "play track",
            "play music",
            "play",
        ]
        for p in play_prefixes:
            m = re.search(rf"\b{re.escape(p)}\b", folded)
            if m:
                idx = m.start()
                words_before = len(folded[:idx].split()) + len(p.split())
                raw_sub = " ".join(text.split()[words_before:]).strip()
                sub = raw_sub if raw_sub else None
                return SpotifyIntent(action="play", query=sub, raw_query=text)

        return None
