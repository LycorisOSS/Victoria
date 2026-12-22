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


def _compile_phrases(phrases: tuple[str, ...]) -> re.Pattern[str]:
    return re.compile(r"\b(?:" + "|".join(re.escape(p) for p in phrases) + r")\b")


_VOLUME_RE = _compile_phrases(("am luong", "volume"))
_VOLUME_NUM_RE = re.compile(r"\b(\d+)\s*(%|percent)?\b")
_VOLUME_UP_RE = _compile_phrases(
    ("up", "louder", "increase", "higher", "tang", "to len", "lon len")
)
_VOLUME_DOWN_RE = _compile_phrases(
    ("down", "quieter", "lower", "decrease", "giam", "nho lai", "be lai")
)
_VOLUME_MUTE_RE = _compile_phrases(("mute", "tat tieng", "im lang"))
_NEXT_RE = _compile_phrases(
    (
        "bai tiep theo",
        "chuyen bai",
        "chuyen bai hat",
        "next song",
        "next track",
        "skip song",
        "skip this song",
        "skip",
    )
)
_PREV_RE = _compile_phrases(
    (
        "bai truoc",
        "quay lai bai truoc",
        "previous song",
        "previous track",
        "play previous",
    )
)
_PAUSE_RE = _compile_phrases(
    (
        "tam dung nhac",
        "tam dung",
        "dung nhac",
        "ngung phat",
        "pause music",
        "pause",
        "stop music",
    )
)
_RESUME_RE = _compile_phrases(
    (
        "tiep tuc phat",
        "tiep tuc",
        "phat tiep",
        "resume music",
        "resume",
        "open spotify",
        "start spotify",
        "mo spotify",
        "bat spotify",
    )
)
_QUERY_RE = _compile_phrases(
    (
        "dang phat bai gi",
        "bai hat gi day",
        "ten bai hat",
        "what song is this",
        "what song is playing",
        "what is playing",
        "currently playing",
    )
)
_PLAY_PREFIX_RES = tuple(
    (p, re.compile(rf"\b{re.escape(p)}\b"))
    for p in (
        "phat bai hat",
        "phat bai",
        "phat nhac",
        "bat bai hat",
        "bat bai",
        "bat nhac",
        "mo bai hat",
        "mo bai",
        "mo nhac",
        "play song",
        "play track",
        "play music",
        "open song",
        "open track",
        "listen to",
        "play",
    )
)
_OPEN_SPOTIFY_PREFIX_RES = tuple(
    (p, re.compile(rf"\b{re.escape(p)}\b")) for p in ("open", "mo")
)


class SpotifyIntentParser:
    """Parses natural language music playback commands in Vietnamese and English."""

    def parse(self, text: str) -> Optional[SpotifyIntent]:
        folded = normalize_query(text, strip_diacritics=True)
        if not folded:
            return None

        if _VOLUME_RE.search(folded):
            num_match = _VOLUME_NUM_RE.search(folded)
            if num_match:
                vol = int(num_match.group(1))
                return SpotifyIntent(action="volume", target_value=vol, raw_query=text)
            if _VOLUME_MUTE_RE.search(folded):
                return SpotifyIntent(action="volume", target_value=0, raw_query=text)
            if _VOLUME_DOWN_RE.search(folded):
                return SpotifyIntent(action="volume", query="down", raw_query=text)
            if _VOLUME_UP_RE.search(folded):
                return SpotifyIntent(action="volume", query="up", raw_query=text)

        if _NEXT_RE.search(folded):
            return SpotifyIntent(action="next", raw_query=text)

        if _PREV_RE.search(folded):
            return SpotifyIntent(action="previous", raw_query=text)

        if _PAUSE_RE.search(folded):
            return SpotifyIntent(action="pause", raw_query=text)

        if _QUERY_RE.search(folded):
            return SpotifyIntent(action="query", raw_query=text)

        prefixes = _PLAY_PREFIX_RES
        if "spotify" in folded and not _RESUME_RE.fullmatch(folded):
            prefixes = prefixes + _OPEN_SPOTIFY_PREFIX_RES

        for p, pattern in prefixes:
            m = pattern.search(folded)
            if m:
                idx = m.start()
                words_before = len(folded[:idx].split()) + len(p.split())
                raw_sub = " ".join(text.split()[words_before:]).strip()
                raw_sub = re.sub(
                    r"\b(?:on|trên|tren|bằng|bang|in)\s+spotify\b",
                    " ",
                    raw_sub,
                    flags=re.IGNORECASE,
                )
                raw_sub = re.sub(
                    r"\b(?:songs?|tracks?|bài\s+hát|bai\s+hat)\s+(?=by\b|from\b|của\b|cua\b)",
                    " ",
                    raw_sub,
                    flags=re.IGNORECASE,
                )
                raw_sub = re.sub(
                    r"\s+\b(?:by|from|for|of|của|cua)\b\s+",
                    " ",
                    raw_sub,
                    flags=re.IGNORECASE,
                )
                raw_sub = " ".join(raw_sub.split()).strip(" .?!,")
                if raw_sub.lower() in ("spotify", "nhạc", "nhac", "music"):
                    raw_sub = ""
                sub = raw_sub if raw_sub else None
                return SpotifyIntent(action="play", query=sub, raw_query=text)

        if _RESUME_RE.search(folded):
            return SpotifyIntent(action="resume", raw_query=text)

        return None
