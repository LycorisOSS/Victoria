#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import logging
import os
import queue
import re
import threading
import time
from typing import Callable, Iterable, List, Optional, Tuple

from .db import normalize_query

logger = logging.getLogger(__name__)

_GREETINGS = ("hey", "hi", "hello", "ok", "okay", "chao", "alo")

_BUILTIN_PHONETIC_ALIASES = {
    "daqiao": (
        "da qiao",
        "da chao",
        "da chiao",
        "da kiao",
        "da giao",
        "da jiao",
        "da kieu",
        "dajiao",
        "dachao",
        "da tiao",
    ),
}

_SAMPLE_RATE = 16000
_FRAME_SAMPLES = 1280  # 80 ms at 16 kHz


class WakeWordUnavailable(RuntimeError):
    """Raised when the configured wake word engine cannot be started."""


class WakePhraseMatcher:
    """Matches a spoken wake phrase and strips it from the command."""

    def __init__(
        self,
        phrase: str,
        extra_aliases: Optional[Iterable[str]] = None,
    ) -> None:
        self.phrase = (phrase or "").strip()
        normalized = normalize_query(phrase, strip_diacritics=True)
        words = normalized.split()
        core = " ".join(words[1:]) if words and words[0] in _GREETINGS else normalized

        variants = set()
        if normalized:
            variants.add(normalized)
        if core:
            cores = {core}
            if " " not in core and len(core) > 4:
                cores.add(f"{core[:2]} {core[2:]}")
                cores.add(f"{core[:3]} {core[3:]}")
            cores.update(_BUILTIN_PHONETIC_ALIASES.get(core, ()))
            for split_core in cores:
                variants.add(split_core)
                for greeting in _GREETINGS:
                    variants.add(f"{greeting} {split_core}")
        for alias in extra_aliases or ():
            norm_alias = normalize_query(alias, strip_diacritics=True)
            if norm_alias:
                variants.add(norm_alias)
        self._variants = sorted(
            (variant for variant in variants if variant),
            key=len,
            reverse=True,
        )

    def add_alias(self, alias: str) -> Optional[str]:
        norm = normalize_query(alias, strip_diacritics=True)
        if not norm or norm in self._variants:
            return None
        self._variants.append(norm)
        self._variants.sort(key=len, reverse=True)
        return norm

    def learn_alias_from_sample(
        self, transcript: str, expected_suffix: str = ""
    ) -> Optional[str]:
        """Extract what Whisper heard for the wake prefix and learn it."""
        norm_tx = normalize_query(transcript, strip_diacritics=True)
        if not norm_tx:
            return None
        norm_suffix = normalize_query(expected_suffix, strip_diacritics=True)
        learned: Optional[str] = None
        if not norm_suffix:
            learned = norm_tx
        else:
            idx = norm_tx.find(norm_suffix)
            if idx > 0:
                learned = norm_tx[:idx].strip()
            else:
                suffix_words = norm_suffix.split()
                tx_words = norm_tx.split()
                if len(tx_words) > len(suffix_words):
                    learned = " ".join(tx_words[: len(tx_words) - len(suffix_words)])
        if not learned or len(learned.split()) > 5:
            return None
        return self.add_alias(learned) or learned

    @property
    def is_configured(self) -> bool:
        return bool(self._variants)

    def extract(self, text: str) -> Optional[str]:
        """Return the text after the wake phrase, or None when it is absent."""
        normalized = normalize_query(text, strip_diacritics=True)
        for variant in self._variants:
            if normalized == variant:
                return ""
            if normalized.startswith(variant + " "):
                original_words = re.sub(r"[^\w\s]", "", text).split()
                phrase_words = len(variant.split())
                if len(original_words) < phrase_words:
                    return None
                return " ".join(original_words[phrase_words:]).strip()
        return None


def enrollment_prompts_for(phrase: str) -> List[Tuple[str, str]]:
    clean = (phrase or "hey daqiao").strip() or "hey daqiao"
    display = " ".join(w.capitalize() for w in clean.split())
    return [
        (display, ""),
        (f"{display}, pick up the phone", "pick up the phone"),
        (
            f"{display}, remind me to buy clothes in 2 hours",
            "remind me to buy clothes in 2 hours",
        ),
    ]

    @property
    def is_configured(self) -> bool:
        return bool(self._variants)

    def extract(self, text: str) -> Optional[str]:
        """Return the text after the wake phrase, or None when it is absent."""
        normalized = normalize_query(text, strip_diacritics=True)
        for variant in self._variants:
            if normalized == variant:
                return ""
            if normalized.startswith(variant + " "):
                original_words = re.sub(r"[^\w\s]", "", text).split()
                phrase_words = len(variant.split())
                if len(original_words) < phrase_words:
                    return None
                return " ".join(original_words[phrase_words:]).strip()
        return None


class WakeWordListener:
    """Runs openWakeWord inference on a background thread."""

    def __init__(
        self,
        model_path: str,
        threshold: float = 0.5,
        on_detect: Optional[Callable[[float], None]] = None,
        cooldown_seconds: float = 1.5,
    ) -> None:
        resolved = os.path.abspath(os.path.expanduser(model_path or ""))
        if not resolved or not os.path.isfile(resolved):
            raise WakeWordUnavailable(f"wake word model not found: {model_path}")

        try:
            import numpy as np
            from openwakeword.model import Model
        except Exception as exc:
            raise WakeWordUnavailable(
                "openwakeword is not installed; install the brain wake extra"
            ) from exc

        try:
            model = Model(
                wakeword_models=[resolved],
                inference_framework="onnx",
            )
        except Exception as exc:
            raise WakeWordUnavailable(f"failed to load wake word model: {exc}") from exc

        self._np = np
        self._model = model
        self._threshold = threshold
        self._on_detect = on_detect
        self._cooldown_seconds = cooldown_seconds
        self._last_detect = 0.0
        self._queue: queue.Queue[bytes] = queue.Queue(maxsize=64)
        self._running = True
        self._thread = threading.Thread(
            target=self._run,
            name="daqiao-wake",
            daemon=True,
        )
        self._thread.start()
        logger.info("Wake word listener started with %s", resolved)

    def feed(self, pcm_bytes: bytes) -> None:
        if not self._running or not pcm_bytes:
            return
        try:
            self._queue.put_nowait(pcm_bytes)
        except queue.Full:
            pass

    def _run(self) -> None:
        np = self._np
        buffer = np.array([], dtype=np.int16)

        while self._running:
            try:
                chunk = self._queue.get(timeout=0.5)
            except queue.Empty:
                continue
            if not chunk:
                continue

            try:
                samples = np.frombuffer(chunk, dtype=np.int16)
                buffer = np.concatenate([buffer, samples]) if buffer.size else samples

                while self._running and buffer.size >= _FRAME_SAMPLES:
                    frame = buffer[:_FRAME_SAMPLES]
                    buffer = buffer[_FRAME_SAMPLES:]
                    scores = self._model.predict(frame)
                    if not scores:
                        continue

                    confidence = max(float(score) for score in scores.values())
                    now = time.monotonic()
                    if (
                        confidence >= self._threshold
                        and now - self._last_detect >= self._cooldown_seconds
                    ):
                        self._last_detect = now
                        buffer = np.array([], dtype=np.int16)
                        logger.info("Wake word detected (confidence: %.2f)", confidence)
                        if self._on_detect:
                            try:
                                self._on_detect(confidence)
                            except Exception:
                                logger.warning(
                                    "Wake word callback failed", exc_info=True
                                )
            except Exception:
                logger.warning("Wake word inference failed", exc_info=True)
                time.sleep(0.05)

    def stop(self) -> None:
        self._running = False
        try:
            self._queue.put_nowait(b"")
        except queue.Full:
            pass
        self._thread.join(timeout=1.0)
