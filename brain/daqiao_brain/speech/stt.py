#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import wave
from abc import ABC, abstractmethod
from typing import Optional


class BaseSTTEngine(ABC):
    """Abstract interface for Speech-to-Text transcription engines."""

    @property
    @abstractmethod
    def name(self) -> str:
        pass

    @abstractmethod
    def is_available(self) -> bool:
        pass

    @abstractmethod
    def transcribe_file(self, wav_path: str) -> str:
        """Transcribe an audio file into text."""
        pass

    @abstractmethod
    def transcribe_bytes(self, pcm_bytes: bytes, sample_rate: int = 16000) -> str:
        """Transcribe raw 16-bit PCM audio bytes."""
        pass


class FasterWhisperSTTEngine(BaseSTTEngine):
    """
    Offline Speech-to-Text engine powered by faster-whisper (CTranslate2).
    Optimized for Raspberry Pi 4B CPU execution using INT8 quantization,
    supporting multilingual and Vietnamese speech recognition with high accuracy.
    """

    def __init__(
        self,
        model_size_or_path: str = "tiny",
        device: str = "cpu",
        compute_type: str = "int8",
        language: Optional[str] = "vi",
    ):
        self.model_size_or_path = model_size_or_path or "tiny"
        self.device = device
        self.compute_type = compute_type
        self.language = language
        self._model = None
        self._init_model()

    @property
    def name(self) -> str:
        return "faster_whisper"

    def _init_model(self) -> None:
        try:
            from faster_whisper import WhisperModel  # type: ignore

            self._model = WhisperModel(
                self.model_size_or_path,
                device=self.device,
                compute_type=self.compute_type,
            )
        except Exception:
            self._model = None

    def is_available(self) -> bool:
        return self._model is not None

    def transcribe_file(self, wav_path: str) -> str:
        if not self._model:
            return ""
        try:
            segments, _ = self._model.transcribe(
                wav_path,
                language=self.language,
                beam_size=5,
                vad_filter=True,
            )
            return " ".join(s.text.strip() for s in segments if s.text).strip()
        except Exception:
            return ""

    def transcribe_bytes(self, pcm_bytes: bytes, sample_rate: int = 16000) -> str:
        if not self._model:
            return ""
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            with wave.open(tmp.name, "wb") as wf:
                wf.setnchannels(1)
                wf.setsampwidth(2)
                wf.setframerate(sample_rate)
                wf.writeframes(pcm_bytes)
            return self.transcribe_file(tmp.name)


class MockSTTEngine(BaseSTTEngine):
    """
    Mock STT engine for unit testing and headless simulation.
    """

    def __init__(self, default_text: str = "bật đèn phòng khách"):
        self.default_text = default_text

    @property
    def name(self) -> str:
        return "mock"

    def is_available(self) -> bool:
        return True

    def transcribe_file(self, wav_path: str) -> str:
        return self.default_text

    def transcribe_bytes(self, pcm_bytes: bytes, sample_rate: int = 16000) -> str:
        return self.default_text


def create_stt_engine(
    engine_name: str = "faster_whisper",
    model_path: Optional[str] = None,
    language: str = "vi",
) -> BaseSTTEngine:
    engine_lower = (engine_name or "faster_whisper").lower()
    if engine_lower in ("faster_whisper", "faster-whisper", "whisper"):
        model_target = model_path or "tiny"
        engine = FasterWhisperSTTEngine(
            model_size_or_path=model_target, language=language
        )
        if engine.is_available():
            return engine
        return MockSTTEngine()
    elif engine_lower == "mock":
        return MockSTTEngine()

    return MockSTTEngine()
