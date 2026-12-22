#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
from dataclasses import dataclass
from typing import Optional

from ..db import normalize_query


def _compile_phrases(phrases: tuple[str, ...]) -> re.Pattern[str]:
    joined = "|".join(re.escape(w) for w in phrases)
    return re.compile(rf"\b(?:{joined})\b")


_UNLOCK_RE = _compile_phrases(
    ("mo khoa", "unlock door", "unlock the door", "unlock front door")
)
_LOCK_RE = _compile_phrases(
    ("khoa cua", "khoa lai", "lock door", "lock the door", "lock front door")
)
_QUERY_RE = _compile_phrases(
    (
        "nhiet do",
        "do am",
        "temperature",
        "humidity",
        "trang thai",
        "status of",
        "how is",
    )
)
_TURN_ON_RE = _compile_phrases(("bat", "mo", "turn on", "switch on"))
_TURN_OFF_RE = _compile_phrases(("tat", "dong", "turn off", "switch off"))
_LIGHT_RE = _compile_phrases(("den", "light", "bong den"))
_CLIMATE_RE = _compile_phrases(
    ("dieu hoa", "may lanh", "ac", "air conditioner", "climate")
)
_FAN_RE = _compile_phrases(("quat", "fan"))
_TV_RE = _compile_phrases(("tivi", "tv", "television"))
_LOCK_DEV_RE = _compile_phrases(("door", "khoa", "lock"))
_SENSOR_RE = _compile_phrases(("nhiet do", "temperature", "do am"))
_NUM_RE = re.compile(r"\b(\d+)\s*(do|degrees?|%|percent)?\b")


@dataclass
class SmartHomeIntent:
    action: str  # "turn_on", "turn_off", "query", "lock", "unlock"
    device_id: Optional[str]
    device_type: Optional[str]
    room: Optional[str]
    raw_query: str
    target_value: Optional[str] = None


class SmartHomeIntentParser:
    """Parses natural language smart home commands in both Vietnamese and English."""

    def parse(self, query: str) -> Optional[SmartHomeIntent]:
        # Fold diacritics and strip punctuation for robust pattern matching
        folded = normalize_query(query, strip_diacritics=True)
        if not folded:
            return None

        # 1. Action detection (check unlock/lock/query before turn_on/turn_off
        #    so "mo khoa" matches unlock instead of "mo" and "status" does not
        #    match "tat").
        action = None
        if _UNLOCK_RE.search(folded):
            action = "unlock"
        elif _LOCK_RE.search(folded):
            action = "lock"
        elif _QUERY_RE.search(folded):
            action = "query"
        elif _TURN_ON_RE.search(folded):
            action = "turn_on"
        elif _TURN_OFF_RE.search(folded):
            action = "turn_off"

        if not action:
            return None

        # 2. Target device and room identification
        device_id = None
        device_type = None
        room = None

        raw_lower = query.lower()
        has_vi_door = bool(
            re.search(r"\bcửa\b", raw_lower)
            or (re.search(r"\bcua\b", folded) and not re.search(r"\bcủa\b", raw_lower))
        )

        if "phong khach" in folded or "living room" in folded:
            room = "living_room"
        elif "phong ngu" in folded or "bedroom" in folded:
            room = "bedroom"
        elif "bep" in folded or "kitchen" in folded:
            room = "kitchen"
        elif has_vi_door or "door" in folded or "entrance" in folded:
            room = "entrance"

        if _LIGHT_RE.search(folded):
            device_type = "light"
            if room == "living_room":
                device_id = "light.living_room"
            elif room == "bedroom":
                device_id = "light.bedroom"
            elif room == "kitchen":
                device_id = "light.kitchen"
            else:
                device_id = "light.living_room"  # default target
        elif _CLIMATE_RE.search(folded):
            device_type = "climate"
            device_id = f"climate.{room}" if room else "climate.ac"
        elif _FAN_RE.search(folded):
            device_type = "fan"
            device_id = f"fan.{room}" if room else "fan.living_room"
        elif _TV_RE.search(folded):
            device_type = "media_player"
            device_id = f"media_player.{room}" if room else "media_player.tv"
        elif has_vi_door or _LOCK_DEV_RE.search(folded):
            device_type = "lock"
            device_id = "lock.front_door"
        elif _SENSOR_RE.search(folded):
            device_type = "sensor"
            device_id = "sensor.temperature"

        if not device_id and not device_type:
            return None

        # 3. Target value extraction (e.g. brightness or temperature number)
        target_val = None
        num_match = _NUM_RE.search(folded)
        if num_match:
            target_val = num_match.group(1)

        return SmartHomeIntent(
            action=action,
            device_id=device_id,
            device_type=device_type,
            room=room,
            raw_query=query,
            target_value=target_val,
        )
