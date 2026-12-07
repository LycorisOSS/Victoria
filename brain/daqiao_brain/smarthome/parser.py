#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
from dataclasses import dataclass
from typing import Optional

from ..db import normalize_query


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
        def _has_phrase(phrases: list[str]) -> bool:
            return any(re.search(rf"\b{re.escape(w)}\b", folded) for w in phrases)

        action = None
        if _has_phrase(
            [
                "mo khoa",
                "unlock door",
                "unlock the door",
                "unlock front door",
            ]
        ):
            action = "unlock"
        elif _has_phrase(
            [
                "khoa cua",
                "khoa lai",
                "lock door",
                "lock the door",
                "lock front door",
            ]
        ):
            action = "lock"
        elif _has_phrase(
            [
                "nhiet do",
                "do am",
                "temperature",
                "humidity",
                "trang thai",
                "status of",
                "how is",
            ]
        ):
            action = "query"
        elif _has_phrase(["bat", "mo", "turn on", "switch on"]):
            action = "turn_on"
        elif _has_phrase(["tat", "dong", "turn off", "switch off"]):
            action = "turn_off"

        if not action:
            return None

        # 2. Target device and room identification
        device_id = None
        device_type = None
        room = None

        if "phong khach" in folded or "living room" in folded:
            room = "living_room"
        elif "phong ngu" in folded or "bedroom" in folded:
            room = "bedroom"
        elif "bep" in folded or "kitchen" in folded:
            room = "kitchen"
        elif "cua" in folded or "door" in folded or "entrance" in folded:
            room = "entrance"

        def has_term(term: str) -> bool:
            return bool(re.search(rf"\b{re.escape(term)}\b", folded))

        if any(has_term(w) for w in ["den", "light", "bong den"]):
            device_type = "light"
            if room == "living_room":
                device_id = "light.living_room"
            elif room == "bedroom":
                device_id = "light.bedroom"
            elif room == "kitchen":
                device_id = "light.kitchen"
            else:
                device_id = "light.living_room"  # default target
        elif any(
            has_term(w)
            for w in ["dieu hoa", "may lanh", "ac", "air conditioner", "climate"]
        ):
            device_type = "climate"
            device_id = "climate.ac"
        elif any(has_term(w) for w in ["cua", "door", "khoa", "lock"]):
            device_type = "lock"
            device_id = "lock.front_door"
        elif any(has_term(w) for w in ["nhiet do", "temperature", "do am"]):
            device_type = "sensor"
            device_id = "sensor.temperature"

        if not device_id and not device_type:
            return None

        # 3. Target value extraction (e.g. brightness or temperature number)
        target_val = None
        num_match = re.search(r"\b(\d+)\s*(do|degrees?|%|percent)?\b", folded)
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
