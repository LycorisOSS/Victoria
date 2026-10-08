#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import datetime
import platform
import re
from typing import Any, Dict

from .base import BaseHook, HookResult


class TimeHook(BaseHook):
    @property
    def name(self) -> str:
        return "time"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        patterns = [
            r"\b(what('s| is) the time)\b",
            r"\b(current time)\b",
            r"\b(what time is it)\b",
            r"\b(today('s| is) date)\b",
            r"\b(what day is it)\b",
        ]
        return any(re.search(p, q) for p in patterns)

    def execute(self, query: str, context: Dict[str, Any]) -> HookResult:
        now = datetime.datetime.now()
        q = query.lower()
        if "date" in q or "day" in q:
            resp = now.strftime("Today is %A, %B %d, %Y.")
        else:
            resp = now.strftime("The current time is %I:%M %p.")
        return HookResult(handled=True, response=resp)


class SystemInfoHook(BaseHook):
    @property
    def name(self) -> str:
        return "system_info"

    def can_handle(self, query: str) -> bool:
        q = query.lower()
        return any(
            phrase in q
            for phrase in [
                "system status",
                "device info",
                "what platform",
                "hardware status",
            ]
        )

    def execute(self, query: str, context: Dict[str, Any]) -> HookResult:
        info = f"Running on {platform.system()} ({platform.machine()}), node {platform.node()}."
        return HookResult(
            handled=True,
            response=info,
            data={"system": platform.system(), "machine": platform.machine()},
        )
