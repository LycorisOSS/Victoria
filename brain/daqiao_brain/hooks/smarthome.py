#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
from typing import Any, Dict, Optional

from ..db import normalize_query
from ..smarthome import SmartHomeIntentParser, SmartHomeManager
from .base import BaseHook, HookResult


def detect_language(query: str) -> str:
    """Detect if query is primarily Vietnamese or English."""
    # Check for Vietnamese specific characters
    vi_chars = r"[àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ]"
    if re.search(vi_chars, query, re.IGNORECASE):
        return "vi"

    # Check for common folded Vietnamese keywords
    folded = normalize_query(query, strip_diacritics=True)
    vi_keywords = [
        "bat",
        "tat",
        "mo",
        "dong",
        "den",
        "dieu hoa",
        "may lanh",
        "phong",
        "khoa",
        "nhiet do",
        "do am",
        "gio",
        "ban la ai",
    ]
    for kw in vi_keywords:
        if kw in folded:
            return "vi"

    return "en"


class SmartHomeHook(BaseHook):
    """Voice hook for smart home device actuation and queries."""

    def __init__(self, manager: Optional[SmartHomeManager] = None):
        self.manager = manager or SmartHomeManager()
        self.parser = SmartHomeIntentParser()

    @property
    def name(self) -> str:
        return "smarthome"

    def can_handle(self, query: str) -> bool:
        return self.parser.parse(query) is not None

    def execute(self, query: str, context: Dict[str, Any]) -> HookResult:
        intent = self.parser.parse(query)
        if not intent:
            return HookResult(handled=False)

        lang = context.get("language") or detect_language(query)
        success, response_text = self.manager.execute_intent(intent, lang=lang)
        return HookResult(
            handled=True,
            response=response_text,
            data={
                "device_id": intent.device_id,
                "action": intent.action,
                "success": success,
                "language": lang,
            },
        )
