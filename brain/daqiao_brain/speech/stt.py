#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import io
import logging
import os
import tempfile
import threading
import wave
from abc import ABC, abstractmethod
from typing import Optional

logger = logging.getLogger(__name__)

_LOCAL_MODEL_DIRS = (
    "/opt/daqiao/models",
    "models",
    os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(__file__))), "models"),
)
_WHISPER_SIZES = ("tiny", "base", "small", "medium", "large-v3")


def resolve_stt_model(model: Optional[str]) -> str:
    """Prefer a bundled CTranslate2 model over a download from the hub."""
    target = (model or "").strip() or "tiny"
    if os.path.isdir(target):
        return target
    if target not in _WHISPER_SIZES:
        return target
    for base in _LOCAL_MODEL_DIRS:
        candidate = os.path.join(base, f"faster-whisper-{target}")
        if os.path.isfile(os.path.join(candidate, "model.bin")):
            return candidate
    return target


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
        beam_size: int = 2,
    ):
        self.model_size_or_path = resolve_stt_model(model_size_or_path)
        self.device = device
        self.compute_type = compute_type
        self.language = language
        self.beam_size = beam_size
        self._model = None
        self._transcribe_lock = threading.Lock()
        self.last_error = ""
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
            logger.info("Speech-to-text model loaded: %s", self.model_size_or_path)
        except Exception as exc:
            self.last_error = str(exc)
            logger.error(
                "Speech-to-text unavailable (%s): %s", self.model_size_or_path, exc
            )
            self._model = None

    def is_available(self) -> bool:
        return self._model is not None

    def _run_transcribe(
        self,
        audio_source,
        lang: Optional[str],
        vad_filter: bool,
        beam_size: Optional[int] = None,
    ) -> str:
        kwargs = {
            "language": lang,
            "beam_size": (
                beam_size if beam_size is not None else getattr(self, "beam_size", 2)
            ),
            "vad_filter": vad_filter,
            "condition_on_previous_text": False,
            "no_speech_threshold": 0.6,
        }
        if vad_filter:
            kwargs["vad_parameters"] = {
                "min_silence_duration_ms": 400,
                "speech_pad_ms": 250,
            }
        segments, _ = self._model.transcribe(audio_source, **kwargs)
        kept = []
        for s in segments:
            # faster-whisper skips a segment only when both signals agree;
            # either one alone also fires on quiet real speech.
            no_speech_prob = getattr(s, "no_speech_prob", 0.0)
            avg_logprob = getattr(s, "avg_logprob", 0.0)
            if no_speech_prob > 0.6 and avg_logprob < -1.0:
                continue
            if s.text and s.text.strip():
                kept.append(s.text.strip())
        return " ".join(kept).strip()

    def transcribe_file(self, wav_path: str, vad_filter: Optional[bool] = None) -> str:
        if not self._model:
            return ""
        lang = (self.language or "").split("-")[0].strip().lower() or None
        with self._transcribe_lock:
            try:
                if vad_filter is not None:
                    return self._run_transcribe(wav_path, lang, vad_filter=vad_filter)
                text = self._run_transcribe(wav_path, lang, vad_filter=True)
                if text:
                    return text
                # Silero VAD can clip quiet or AGC-compressed speakerphone commands;
                # retry once without VAD before giving up on the utterance.
                if hasattr(wav_path, "seek"):
                    wav_path.seek(0)  # type: ignore[union-attr]
                return self._run_transcribe(wav_path, lang, vad_filter=False)
            except Exception:
                return ""

    def transcribe_bytes_partial(
        self, pcm_bytes: bytes, sample_rate: int = 16000
    ) -> str:
        """Best-effort greedy transcription for live UI previews while speaking."""
        if not self._model or not pcm_bytes:
            return ""
        if not self._transcribe_lock.acquire(blocking=False):
            return ""
        try:
            lang = (self.language or "").split("-")[0].strip().lower() or None
            buf = io.BytesIO()
            with wave.open(buf, "wb") as wf:
                wf.setnchannels(1)
                wf.setsampwidth(2)
                wf.setframerate(sample_rate)
                wf.writeframes(pcm_bytes)
            buf.seek(0)
            return self._run_transcribe(buf, lang, vad_filter=False, beam_size=1)
        except Exception:
            return ""
        finally:
            self._transcribe_lock.release()

    def transcribe_bytes(
        self,
        pcm_bytes: bytes,
        sample_rate: int = 16000,
        vad_filter: Optional[bool] = None,
    ) -> str:
        if not self._model or not pcm_bytes:
            return ""
        # The daemon already sends a RIFF/WAVE container; wrapping it again
        # injects the header as audio and corrupts the transcription.
        already_wav = pcm_bytes[:4] == b"RIFF"
        if type(self).transcribe_file is FasterWhisperSTTEngine.transcribe_file:
            if already_wav:
                buf = io.BytesIO(pcm_bytes)
            else:
                buf = io.BytesIO()
                with wave.open(buf, "wb") as wf:
                    wf.setnchannels(1)
                    wf.setsampwidth(2)
                    wf.setframerate(sample_rate)
                    wf.writeframes(pcm_bytes)
                buf.seek(0)
            if vad_filter is not None:
                return self.transcribe_file(buf, vad_filter=vad_filter)  # type: ignore[arg-type]
            return self.transcribe_file(buf)  # type: ignore[arg-type]
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
            path = tmp.name
        try:
            if already_wav:
                with open(path, "wb") as fh:
                    fh.write(pcm_bytes)
            else:
                with wave.open(path, "wb") as wf:
                    wf.setnchannels(1)
                    wf.setsampwidth(2)
                    wf.setframerate(sample_rate)
                    wf.writeframes(pcm_bytes)
            if vad_filter is not None:
                return self.transcribe_file(path, vad_filter=vad_filter)
            return self.transcribe_file(path)
        finally:
            try:
                os.unlink(path)
            except OSError:
                pass


def create_stt_engine(
    engine_name: str = "faster_whisper",
    model_path: Optional[str] = None,
    language: str = "vi",
) -> BaseSTTEngine:
    model_target = model_path or "tiny"
    return FasterWhisperSTTEngine(model_size_or_path=model_target, language=language)
