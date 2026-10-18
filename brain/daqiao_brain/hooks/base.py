#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Any


@dataclass
class HookResult:
    handled: bool
    response: str | None = None
    data: dict[str, Any] | None = None


class BaseHook(ABC):
    @property
    @abstractmethod
    def name(self) -> str:
        """Unique identifier for the hook."""

    @abstractmethod
    def can_handle(self, query: str) -> bool:
        """Return True if this hook should handle the query without calling LLM."""

    @abstractmethod
    def execute(self, query: str, context: dict[str, Any]) -> HookResult:
        """Execute the hook and produce a response."""


class HookRegistry:
    def __init__(self):
        self._hooks: list[BaseHook] = []

    def register(self, hook: BaseHook) -> None:
        self._hooks.append(hook)

    def dispatch(self, query: str, context: dict[str, Any] | None = None) -> HookResult:
        ctx = context or {}
        for hook in self._hooks:
            if hook.can_handle(query):
                return hook.execute(query, ctx)
        return HookResult(handled=False)

    @property
    def registered_names(self) -> list[str]:
        return [h.name for h in self._hooks]
