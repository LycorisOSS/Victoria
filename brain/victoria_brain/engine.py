#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import re
import time
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Callable, Dict, Optional

from .db import AssistantDB
from .hooks import (
    AlarmHook,
    DocumentHook,
    HookRegistry,
    KodiHook,
    MathUnitHook,
    NavigationHook,
    NoteHook,
    OfflineKnowledgeHook,
    QuickActionHook,
    SmartHomeHook,
    SystemInfoHook,
    TimeHook,
    UsbMediaHook,
    UserNameHook,
    WeatherHook,
)
from .llm import LLMResponse, MultiProviderRouter, OllamaProvider
from .smarthome import SmartHomeManager, UnconfiguredSmartHomeClient
from .spotify import BaseSpotifyClient, SpotifyHook, UnconfiguredSpotifyClient

DEFAULT_SYSTEM_PROMPT = (
    "You are Victoria, a concise voice assistant. Reply in the user's language "
    "in one or two short sentences unless the user asks for detail. Do not "
    "claim to control devices, play music, or set timers; the system handles "
    "those commands separately."
)


_FOLLOWUP_REF_RE = re.compile(
    r"\b(it|that|this|those|these|they|them|their|he|him|his|she|her|"
    r"more|else|again|why|continue|explain|elaborate|"
    r"what about|how about|tomorrow|yesterday|"
    r"no|do|nay|kia|ho|them|nua|tiep|tai sao|vi sao|con|thi sao)\b",
    re.IGNORECASE,
)


def _is_contextual_followup(query: str) -> bool:
    words = query.strip().split()
    if len(words) <= 3:
        return True
    return bool(_FOLLOWUP_REF_RE.search(query))


@dataclass
class TurnResult:
    query: str
    response: str
    source: str
    latency_ms: float
    confidence: float = 1.0
    metadata: Optional[Dict[str, Any]] = None


class AssistantEngine:
    def __init__(
        self,
        db: Optional[AssistantDB] = None,
        router: Optional[MultiProviderRouter] = None,
        hooks: Optional[HookRegistry] = None,
        smarthome_manager: Optional[SmartHomeManager] = None,
        spotify_client: Optional[BaseSpotifyClient] = None,
        weather_config: Optional[Any] = None,
        min_llm_interval_seconds: float = 0.5,
        system_prompt: str = DEFAULT_SYSTEM_PROMPT,
    ):
        self.db = db or AssistantDB()
        self.router = router or MultiProviderRouter([OllamaProvider()])
        self.min_llm_interval_seconds = min_llm_interval_seconds
        self.system_prompt = system_prompt
        self._last_llm_time: float = 0.0
        self.smarthome_manager = smarthome_manager or SmartHomeManager(
            client=UnconfiguredSmartHomeClient(), db=self.db
        )
        self.spotify_client = spotify_client or UnconfiguredSpotifyClient()
        self.weather_config = weather_config
        self.kodi_enabled_fn: Any = None
        self._last_hook_name: str = ""
        self._last_hook_at: float = 0.0
        if hooks is None:
            self.hooks = HookRegistry()
            self.hooks.register(TimeHook())
            self.hooks.register(MathUnitHook())
            self.hooks.register(QuickActionHook())
            self.hooks.register(SystemInfoHook())
            self.hooks.register(OfflineKnowledgeHook(db=self.db))
            self.hooks.register(NoteHook(db=self.db))
            self.hooks.register(NavigationHook())
            self.hooks.register(AlarmHook(db=self.db))
            self.hooks.register(UserNameHook(db=self.db))
            self.hooks.register(SmartHomeHook(manager=self.smarthome_manager))
            self.hooks.register(
                WeatherHook(
                    latitude=getattr(self.weather_config, "latitude", 21.0285),
                    longitude=getattr(self.weather_config, "longitude", 105.8542),
                    units=getattr(self.weather_config, "units", "metric"),
                    router_getter=lambda: self.router,
                )
            )
            self.hooks.register(UsbMediaHook())
            self.hooks.register(
                KodiHook(
                    spotify_client=self.spotify_client,
                    is_enabled=lambda: (
                        True
                        if self.kodi_enabled_fn is None
                        else bool(self.kodi_enabled_fn())
                    ),
                )
            )
            self.hooks.register(SpotifyHook(client=self.spotify_client))
            self.hooks.register(DocumentHook(db=self.db))
        else:
            self.hooks = hooks

    def update_providers(
        self,
        router: Optional[MultiProviderRouter] = None,
        smarthome_manager: Optional[SmartHomeManager] = None,
        spotify_client: Optional[BaseSpotifyClient] = None,
    ) -> None:
        if router is not None:
            self.router = router
        if smarthome_manager is not None:
            self.smarthome_manager = smarthome_manager
            self.hooks.register(SmartHomeHook(manager=self.smarthome_manager))
            self.hooks.register(
                WeatherHook(
                    latitude=getattr(self.weather_config, "latitude", 21.0285),
                    longitude=getattr(self.weather_config, "longitude", 105.8542),
                    units=getattr(self.weather_config, "units", "metric"),
                    router_getter=lambda: self.router,
                )
            )
        if spotify_client is not None:
            self.spotify_client = spotify_client
            self.hooks.register(
                KodiHook(
                    spotify_client=self.spotify_client,
                    is_enabled=lambda: (
                        True
                        if self.kodi_enabled_fn is None
                        else bool(self.kodi_enabled_fn())
                    ),
                )
            )
            self.hooks.register(SpotifyHook(client=self.spotify_client))

    def process_query(
        self,
        query: str,
        session_id: str = "default",
        context: Optional[Dict[str, Any]] = None,
        on_token: Optional[Callable[[str], None]] = None,
    ) -> TurnResult:
        query_str = query.strip()
        if not query_str:
            return TurnResult(
                query=query_str,
                response="Empty query received.",
                source="system",
                latency_ms=0.0,
            )

        ctx = dict(context) if context else {}
        ctx.setdefault("last_hook", self._last_hook_name)
        ctx.setdefault(
            "last_hook_age",
            time.monotonic() - self._last_hook_at if self._last_hook_at else 1e9,
        )
        hook_res = self.hooks.dispatch(query_str, ctx)
        if hook_res.handled and hook_res.response:
            hook_name = (
                (hook_res.data or {}).get("hook_name")
                if isinstance(hook_res.data, dict)
                else None
            )
            self._last_hook_name = str(hook_name or "")
            self._last_hook_at = time.monotonic()
            self.db.log_turn(session_id, query_str, hook_res.response)
            return TurnResult(
                query=query_str,
                response=hook_res.response,
                source="hook",
                latency_ms=1.0,
                metadata=hook_res.data,
            )

        excerpts = ctx.get("documents")
        history = (
            []
            if excerpts
            else self.db.get_recent_history(session_id, limit=12, max_age_seconds=900)
        )
        is_followup = bool(history) and _is_contextual_followup(query_str)
        if not excerpts and not is_followup:
            cached = self.db.get_cached_answer(query_str)
            if cached:
                self.db.log_turn(session_id, query_str, cached.answer)
                return TurnResult(
                    query=query_str,
                    response=cached.answer,
                    source=f"cache:{cached.source}",
                    latency_ms=0.5,
                    confidence=cached.confidence,
                )

        messages = []
        system_parts = []
        if self.system_prompt.strip():
            system_parts.append(self.system_prompt.strip())
        now_str = datetime.now().strftime("%A, %B %d, %Y %H:%M")
        system_parts.append(f"Current local date and time: {now_str}.")
        memory_lines = []
        user_name = self.db.get_setting("user_name")
        if user_name:
            memory_lines.append(f"User's name: {user_name}")
        if not excerpts:
            try:
                notes = self.db.get_active_notes(limit=8)
            except Exception:
                notes = []
            for note in notes:
                content = (note.get("content") or "").strip()
                if content:
                    memory_lines.append(f"- {content}")
        if memory_lines:
            system_parts.append("Known user memory:\n" + "\n".join(memory_lines))
        if system_parts:
            messages.append({"role": "system", "content": "\n\n".join(system_parts)})
        if excerpts:
            # Document answers get the whole window: the excerpts are the
            # grounding, and stale chat turns would crowd them out.
            messages.append(
                {
                    "role": "system",
                    "content": (
                        "Answer using only these excerpts from the user's "
                        "imported document. Quote or summarise them. If they "
                        "do not contain the answer, say so.\n\n" + excerpts
                    ),
                }
            )
        else:
            messages.extend(
                {"role": m["role"], "content": m["content"]} for m in history
            )
        messages.append({"role": "user", "content": query_str})

        now = time.monotonic()
        elapsed = now - self._last_llm_time
        if elapsed < self.min_llm_interval_seconds:
            time.sleep(self.min_llm_interval_seconds - elapsed)
        self._last_llm_time = time.monotonic()

        llm_res: LLMResponse = (
            self.router.route_request(messages, on_token=on_token)
            if on_token is not None
            else self.router.route_request(messages)
        )
        if not excerpts and not is_followup:
            self.db.cache_answer(query_str, llm_res.content, source=llm_res.provider)
        self.db.log_turn(session_id, query_str, llm_res.content)

        return TurnResult(
            query=query_str,
            response=llm_res.content,
            source=f"llm:{llm_res.provider}",
            latency_ms=llm_res.latency_ms,
        )
