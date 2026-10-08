#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Any, Dict, List, Optional


@dataclass
class HookResult:
    handled: bool
    response: Optional[str] = None
    data: Optional[Dict[str, Any]] = None


class BaseHook(ABC):
    @property
    @abstractmethod
    def name(self) -> str:
        """Unique identifier for the hook."""
        pass

    @abstractmethod
    def can_handle(self, query: str) -> bool:
        """Return True if this hook should handle the query without calling LLM."""
        pass

    @abstractmethod
    def execute(self, query: str, context: Dict[str, Any]) -> HookResult:
        """Execute the hook and produce a response."""
        pass


class HookRegistry:
    def __init__(self):
        self._hooks: List[BaseHook] = []

    def register(self, hook: BaseHook) -> None:
        self._hooks.append(hook)

    def dispatch(
        self, query: str, context: Optional[Dict[str, Any]] = None
    ) -> HookResult:
        ctx = context or {}
        for hook in self._hooks:
            if hook.can_handle(query):
                return hook.execute(query, ctx)
        return HookResult(handled=False)

    @property
    def registered_names(self) -> List[str]:
        return [h.name for h in self._hooks]
