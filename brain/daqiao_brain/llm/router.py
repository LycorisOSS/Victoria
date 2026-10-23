#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import os
import time
import urllib.error
import urllib.request
from abc import ABC, abstractmethod
from dataclasses import dataclass
from typing import Any, Dict, List, Optional


@dataclass
class LLMResponse:
    content: str
    provider: str
    model: str
    latency_ms: float
    raw_usage: Optional[Dict[str, Any]] = None


class BaseLLMProvider(ABC):
    @property
    @abstractmethod
    def name(self) -> str:
        pass

    @abstractmethod
    def generate(
        self, messages: List[Dict[str, str]], temperature: float = 0.7
    ) -> LLMResponse:
        pass


class OpenAICompatibleProvider(BaseLLMProvider):
    def __init__(
        self,
        name: str = "openai_compatible",
        api_key: Optional[str] = None,
        base_url: str = "https://api.openai.com/v1",
        model: str = "gpt-4o-mini",
        timeout_seconds: float = 10.0,
    ):
        self._name = name
        self.api_key = api_key or os.environ.get("OPENAI_API_KEY", "")
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.timeout = timeout_seconds

    @property
    def name(self) -> str:
        return self._name

    def generate(
        self, messages: List[Dict[str, str]], temperature: float = 0.7
    ) -> LLMResponse:
        url = f"{self.base_url}/chat/completions"
        payload = {
            "model": self.model,
            "messages": messages,
            "temperature": temperature,
        }
        headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {self.api_key}",
        }

        req = urllib.request.Request(
            url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )

        start = time.perf_counter()
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        latency_ms = (time.perf_counter() - start) * 1000

        content = data["choices"][0]["message"]["content"]
        return LLMResponse(
            content=content,
            provider=self.name,
            model=self.model,
            latency_ms=latency_ms,
            raw_usage=data.get("usage"),
        )


class GeminiProvider(BaseLLMProvider):
    def __init__(
        self,
        api_key: Optional[str] = None,
        model: str = "gemini-1.5-flash",
        timeout_seconds: float = 10.0,
    ):
        self.api_key = api_key or os.environ.get("GEMINI_API_KEY", "")
        self.model = model
        self.timeout = timeout_seconds

    @property
    def name(self) -> str:
        return f"google_{self.model}"

    def generate(
        self, messages: List[Dict[str, str]], temperature: float = 0.7
    ) -> LLMResponse:
        url = (
            f"https://generativelanguage.googleapis.com/v1beta/models/"
            f"{self.model}:generateContent?key={self.api_key}"
        )

        contents = []
        for msg in messages:
            role = "user" if msg["role"] in ("user", "system") else "model"
            contents.append({"role": role, "parts": [{"text": msg["content"]}]})

        payload = {
            "contents": contents,
            "generationConfig": {"temperature": temperature},
        }

        req = urllib.request.Request(
            url,
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )

        start = time.perf_counter()
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        latency_ms = (time.perf_counter() - start) * 1000

        content = data["candidates"][0]["content"]["parts"][0]["text"]
        return LLMResponse(
            content=content,
            provider=self.name,
            model=self.model,
            latency_ms=latency_ms,
        )


class MockLocalProvider(BaseLLMProvider):
    def __init__(self, name: str = "mock_local"):
        self._name = name

    @property
    def name(self) -> str:
        return self._name

    def generate(
        self, messages: List[Dict[str, str]], temperature: float = 0.7
    ) -> LLMResponse:
        start = time.perf_counter()
        last_msg = messages[-1]["content"] if messages else ""
        content = f"[Offline Assistant] Acknowledged: '{last_msg}'."
        latency_ms = (time.perf_counter() - start) * 1000
        return LLMResponse(
            content=content,
            provider=self.name,
            model="mock-v1",
            latency_ms=latency_ms,
        )


class MultiProviderRouter:
    def __init__(self, providers: Optional[List[BaseLLMProvider]] = None):
        self.providers: List[BaseLLMProvider] = (
            list(providers) if providers is not None else []
        )

    def add_provider(self, provider: BaseLLMProvider) -> None:
        self.providers.append(provider)

    def route_request(
        self,
        messages: List[Dict[str, str]],
        temperature: float = 0.7,
    ) -> LLMResponse:
        errors = []
        for provider in self.providers:
            try:
                return provider.generate(messages, temperature=temperature)
            except Exception as e:
                errors.append(f"{provider.name}: {str(e)}")

        raise RuntimeError(
            f"All providers in multi-provider pool failed: {'; '.join(errors)}"
        )
