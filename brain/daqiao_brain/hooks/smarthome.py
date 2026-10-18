#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from typing import Any

from ..i18n import detect_language
from ..smarthome import SmartHomeIntentParser, SmartHomeManager
from .base import BaseHook, HookResult


class SmartHomeHook(BaseHook):
    """Voice hook for smart home device actuation and queries."""

    def __init__(self, manager: SmartHomeManager | None = None):
        self.manager = manager or SmartHomeManager()
        self.parser = SmartHomeIntentParser()

    @property
    def name(self) -> str:
        return "smarthome"

    def can_handle(self, query: str) -> bool:
        return self.parser.parse(query) is not None

    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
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
