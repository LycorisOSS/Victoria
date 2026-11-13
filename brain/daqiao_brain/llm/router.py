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
from typing import Any, Callable, Dict, List, Optional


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
        max_tokens: Optional[int] = None,
    ):
        self._name = name
        self.api_key = api_key or os.environ.get("OPENAI_API_KEY", "")
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.timeout = timeout_seconds
        self.max_tokens = max_tokens if max_tokens and max_tokens > 0 else None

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
        if self.max_tokens:
            payload["max_tokens"] = self.max_tokens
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
        access_token: Optional[str] = None,
        model: str = "gemini-1.5-flash",
        timeout_seconds: float = 10.0,
        max_tokens: Optional[int] = None,
    ):
        self.api_key = api_key or os.environ.get("GEMINI_API_KEY", "")
        self.access_token = access_token or ""
        self.model = model
        self.timeout = timeout_seconds
        self.max_tokens = max_tokens if max_tokens and max_tokens > 0 else None
        self._token_refresh: Optional[Callable[[], Optional[str]]] = None

    @property
    def name(self) -> str:
        return f"google_{self.model}"

    def set_token_refresh(self, refresh: Callable[[], Optional[str]]) -> None:
        self._token_refresh = refresh

    def _generate_once(
        self,
        base_url: str,
        payload: Dict[str, Any],
        headers: Dict[str, str],
    ) -> Dict[str, Any]:
        req = urllib.request.Request(
            base_url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))

    def generate(
        self, messages: List[Dict[str, str]], temperature: float = 0.7
    ) -> LLMResponse:
        base_url = (
            "https://generativelanguage.googleapis.com/v1beta/models/"
            f"{self.model}:generateContent"
        )
        headers = {"Content-Type": "application/json"}

        contents = []
        for msg in messages:
            role = "user" if msg["role"] in ("user", "system") else "model"
            contents.append({"role": role, "parts": [{"text": msg["content"]}]})

        generation_config: Dict[str, Any] = {"temperature": temperature}
        if self.max_tokens:
            generation_config["maxOutputTokens"] = self.max_tokens
        payload = {
            "contents": contents,
            "generationConfig": generation_config,
        }

        start = time.perf_counter()
        if self.access_token:
            headers["Authorization"] = f"Bearer {self.access_token}"
            url = base_url
        else:
            url = f"{base_url}?key={self.api_key}"

        try:
            data = self._generate_once(url, payload, headers)
        except urllib.error.HTTPError as exc:
            if exc.code != 401 or not self._token_refresh:
                raise
            refreshed = self._token_refresh()
            if not refreshed:
                raise
            self.access_token = refreshed
            headers["Authorization"] = f"Bearer {self.access_token}"
            data = self._generate_once(base_url, payload, headers)

        latency_ms = (time.perf_counter() - start) * 1000

        content = data["candidates"][0]["content"]["parts"][0]["text"]
        return LLMResponse(
            content=content,
            provider=self.name,
            model=self.model,
            latency_ms=latency_ms,
        )


class OllamaProvider(OpenAICompatibleProvider):
    def __init__(
        self,
        base_url: str = "http://localhost:11434/v1",
        model: str = "qwen2.5:1.5b",
        timeout_seconds: float = 30.0,
        max_tokens: Optional[int] = 128,
    ):
        super().__init__(
            name="ollama_local",
            api_key="ollama",
            base_url=base_url,
            model=model,
            timeout_seconds=timeout_seconds,
            max_tokens=max_tokens,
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
