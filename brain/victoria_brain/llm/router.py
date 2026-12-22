#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import json
import os
import time
import urllib.error
import urllib.parse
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
        self,
        messages: List[Dict[str, str]],
        temperature: float = 0.7,
        on_token: Optional[Callable[[str], None]] = None,
    ) -> LLMResponse:
        url = f"{self.base_url}/chat/completions"
        payload: Dict[str, Any] = {
            "model": self.model,
            "messages": messages,
            "temperature": temperature,
        }
        if self.max_tokens:
            payload["max_tokens"] = self.max_tokens
        if on_token is not None:
            payload["stream"] = True
        headers = {
            "Content-Type": "application/json",
            "Authorization": f"Bearer {self.api_key}",
            "User-Agent": "Victoria/1.0",
        }

        req = urllib.request.Request(
            url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )

        start = time.perf_counter()
        if on_token is not None:
            parts: List[str] = []
            with urllib.request.urlopen(req, timeout=self.timeout) as resp:
                for raw_line in resp:
                    line = raw_line.decode("utf-8", errors="ignore").strip()
                    if not line.startswith("data:"):
                        continue
                    data_str = line[5:].strip()
                    if not data_str or data_str == "[DONE]":
                        continue
                    try:
                        chunk = json.loads(data_str)
                    except Exception:
                        continue
                    choices = chunk.get("choices") or []
                    if not choices:
                        continue
                    delta = choices[0].get("delta") or {}
                    text = delta.get("content")
                    if isinstance(text, str) and text:
                        parts.append(text)
                        on_token(text)
            latency_ms = (time.perf_counter() - start) * 1000
            content = "".join(parts)
            if not content:
                raise RuntimeError("OpenAI-compatible stream returned empty content")
            return LLMResponse(
                content=content,
                provider=self.name,
                model=self.model,
                latency_ms=latency_ms,
            )

        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        latency_ms = (time.perf_counter() - start) * 1000

        choices = data.get("choices")
        if not isinstance(choices, list) or not choices:
            raise RuntimeError(f"{self.name} returned no choices")
        first_choice = choices[0] if isinstance(choices[0], dict) else {}
        message = first_choice.get("message")
        content = message.get("content") if isinstance(message, dict) else None
        if not isinstance(content, str) or not content.strip():
            finish_reason = first_choice.get("finish_reason")
            raise RuntimeError(
                f"{self.name} returned empty message content (finish_reason={finish_reason})"
            )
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
        model: str = "gemini-flash-latest",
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

    def _stream_once(
        self,
        url: str,
        payload: Dict[str, Any],
        headers: Dict[str, str],
        on_token: Callable[[str], None],
    ) -> str:
        req = urllib.request.Request(
            url,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        parts: List[str] = []
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            for raw_line in resp:
                line = raw_line.decode("utf-8", errors="ignore").strip()
                if not line.startswith("data:"):
                    continue
                data_str = line[5:].strip()
                if not data_str:
                    continue
                try:
                    chunk = json.loads(data_str)
                except Exception:
                    continue
                candidates = chunk.get("candidates")
                if not isinstance(candidates, list) or not candidates:
                    continue
                cand = candidates[0] if isinstance(candidates[0], dict) else {}
                content_obj = cand.get("content")
                cparts = (
                    content_obj.get("parts") if isinstance(content_obj, dict) else None
                )
                for p in cparts if isinstance(cparts, list) else []:
                    if isinstance(p, dict) and isinstance(p.get("text"), str):
                        t = p["text"]
                        if t:
                            parts.append(t)
                            on_token(t)
        return "".join(parts)

    def generate(
        self,
        messages: List[Dict[str, str]],
        temperature: float = 0.7,
        on_token: Optional[Callable[[str], None]] = None,
    ) -> LLMResponse:
        action = "streamGenerateContent" if on_token is not None else "generateContent"
        base_url = (
            "https://generativelanguage.googleapis.com/v1beta/models/"
            f"{self.model}:{action}"
        )
        headers = {"Content-Type": "application/json"}

        system_texts: List[str] = []
        contents = []
        for msg in messages:
            if msg["role"] == "system":
                text = msg.get("content", "")
                if text:
                    system_texts.append(text)
                continue
            role = "user" if msg["role"] == "user" else "model"
            contents.append({"role": role, "parts": [{"text": msg["content"]}]})

        generation_config: Dict[str, Any] = {"temperature": temperature}
        if self.max_tokens:
            generation_config["maxOutputTokens"] = self.max_tokens
        payload: Dict[str, Any] = {
            "contents": contents,
            "generationConfig": generation_config,
        }
        if system_texts:
            payload["systemInstruction"] = {
                "parts": [{"text": "\n\n".join(system_texts)}]
            }

        if not self.api_key and not self.access_token and self._token_refresh:
            refreshed = self._token_refresh()
            if not refreshed:
                raise RuntimeError("Failed to refresh Google OAuth access token")
            self.access_token = refreshed

        start = time.perf_counter()
        if on_token is not None:
            if self.access_token:
                headers["Authorization"] = f"Bearer {self.access_token}"
                url = f"{base_url}?alt=sse"
            else:
                url = f"{base_url}?alt=sse&key={self.api_key}"
            try:
                content = self._stream_once(url, payload, headers, on_token)
            except urllib.error.HTTPError as exc:
                if exc.code != 401 or not self._token_refresh:
                    raise
                refreshed = self._token_refresh()
                if not refreshed:
                    raise
                self.access_token = refreshed
                headers["Authorization"] = f"Bearer {self.access_token}"
                content = self._stream_once(
                    f"{base_url}?alt=sse", payload, headers, on_token
                )
            latency_ms = (time.perf_counter() - start) * 1000
            if not content:
                raise RuntimeError("Gemini stream returned empty content")
            return LLMResponse(
                content=content,
                provider=self.name,
                model=self.model,
                latency_ms=latency_ms,
            )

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

        candidates = data.get("candidates")
        if not isinstance(candidates, list) or not candidates:
            feedback = data.get("promptFeedback")
            raise RuntimeError(
                f"Gemini returned no candidates (promptFeedback={feedback})"
            )
        candidate = candidates[0] if isinstance(candidates[0], dict) else {}
        content_obj = candidate.get("content")
        parts = content_obj.get("parts") if isinstance(content_obj, dict) else None
        texts = [
            p.get("text")
            for p in (parts if isinstance(parts, list) else [])
            if isinstance(p, dict) and isinstance(p.get("text"), str)
        ]
        if not texts:
            finish_reason = candidate.get("finishReason")
            raise RuntimeError(
                f"Gemini returned empty content (finishReason={finish_reason})"
            )
        return LLMResponse(
            content="".join(texts),
            provider=self.name,
            model=self.model,
            latency_ms=latency_ms,
        )


def _normalize_ollama_base_url(base_url: str) -> str:
    normalized = base_url.strip().rstrip("/")
    parsed = urllib.parse.urlparse(normalized)
    if not parsed.path:
        normalized = f"{normalized}/v1"
    return normalized


class OllamaProvider(OpenAICompatibleProvider):
    def __init__(
        self,
        base_url: str = "http://localhost:11434/v1",
        model: str = "qwen2.5:0.5b",
        timeout_seconds: float = 60.0,
        max_tokens: Optional[int] = 128,
        api_key: str = "ollama",
    ):
        super().__init__(
            name="ollama_local",
            api_key=api_key or "ollama",
            base_url=_normalize_ollama_base_url(base_url),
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
        on_token: Optional[Callable[[str], None]] = None,
    ) -> LLMResponse:
        errors = []
        for provider in self.providers:
            try:
                if on_token is not None:
                    try:
                        return provider.generate(
                            messages, temperature=temperature, on_token=on_token
                        )
                    except TypeError:
                        return provider.generate(messages, temperature=temperature)
                return provider.generate(messages, temperature=temperature)
            except Exception as e:
                errors.append(f"{provider.name}: {str(e)}")

        raise RuntimeError(
            f"All providers in multi-provider pool failed: {'; '.join(errors)}"
        )
