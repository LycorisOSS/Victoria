#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import io
import json
import logging
import math
import os
import re
import struct
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import uuid
import wave
from abc import ABC, abstractmethod
from typing import List, Optional

logger = logging.getLogger(__name__)

_LOCAL_MODEL_DIRS = (
    "/opt/victoria/models",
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

    @property
    def uses_cloud(self) -> bool:
        return False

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
        if lang == "auto":
            lang = None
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
            if lang == "auto":
                lang = None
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


def _to_wav_bytes(pcm_bytes: bytes, sample_rate: int = 16000) -> bytes:
    if pcm_bytes[:4] == b"RIFF":
        return pcm_bytes
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm_bytes)
    return buf.getvalue()


def _to_raw_pcm(audio_bytes: bytes, default_rate: int = 16000) -> tuple[bytes, int]:
    if audio_bytes[:4] == b"RIFF":
        try:
            with wave.open(io.BytesIO(audio_bytes), "rb") as wf:
                return wf.readframes(wf.getnframes()), wf.getframerate()
        except Exception:
            pass
    return audio_bytes, default_rate


def _google_lang_code(language: Optional[str]) -> str:
    raw = (language or "en").strip()
    low = raw.lower()
    if low.startswith("vi"):
        return "vi-VN"
    if low.startswith("ja"):
        return "ja-JP"
    if low.startswith("en"):
        return "en-US"
    return raw if "-" in raw else "en-US"


_WHISPER_HALLUCINATIONS = frozenset(
    {
        "thank you",
        "thank you very much",
        "thanks",
        "thanks for watching",
        "thank you for watching",
        "amen",
        "you",
        "bye",
        "bye bye",
        "goodbye",
        "music",
        "applause",
        "silence",
        "cam on",
        "cảm ơn",
        "cảm ơn các bạn đã theo dõi",
    }
)


def _pcm16_rms(pcm_bytes: bytes) -> float:
    n = len(pcm_bytes) // 2
    if n <= 0:
        return 0.0
    samples = struct.unpack(f"<{n}h", pcm_bytes[: n * 2])
    mean_sq = sum(s * s for s in samples) / n
    return math.sqrt(mean_sq)


def _is_whisper_hallucination(text: str) -> bool:
    norm = re.sub(r"[^\w\s]", "", (text or "").lower()).strip()
    norm = " ".join(norm.split())
    return not norm or norm in _WHISPER_HALLUCINATIONS


class CloudWhisperSTTEngine(BaseSTTEngine):
    """Online Whisper STT via Groq (whisper-large-v3-turbo) or OpenAI (whisper-1)."""

    def __init__(
        self,
        api_key: str,
        *,
        provider: str = "groq",
        language: Optional[str] = "vi",
        timeout: float = 8.0,
    ) -> None:
        self.api_key = (api_key or "").strip()
        self.provider = provider
        self.language = language
        self.timeout = timeout
        if provider == "openai":
            self.endpoint = "https://api.openai.com/v1/audio/transcriptions"
            self.model = "whisper-1"
        else:
            self.endpoint = "https://api.groq.com/openai/v1/audio/transcriptions"
            self.model = "whisper-large-v3"

    @property
    def name(self) -> str:
        return f"{self.provider}_whisper"

    @property
    def uses_cloud(self) -> bool:
        return self.is_available()

    def is_available(self) -> bool:
        return bool(self.api_key)

    def transcribe_file(self, wav_path: str) -> str:
        if not self.api_key:
            return ""
        with open(wav_path, "rb") as fh:
            return self.transcribe_bytes(fh.read())

    def transcribe_bytes(
        self,
        pcm_bytes: bytes,
        sample_rate: int = 16000,
        vad_filter: Optional[bool] = None,
        timeout: Optional[float] = None,
    ) -> str:
        if not self.api_key or not pcm_bytes:
            return ""
        rms = _pcm16_rms(pcm_bytes)
        if rms < 160.0:
            return ""
        wav_data = _to_wav_bytes(pcm_bytes, sample_rate=sample_rate)
        boundary = f"----victoria{uuid.uuid4().hex}"
        parts: list[bytes] = []

        def _add_field(field_name: str, value: str) -> None:
            parts.append(
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="{field_name}"\r\n\r\n'
                f"{value}\r\n".encode("utf-8")
            )

        _add_field("model", self.model)
        _add_field("response_format", "verbose_json")
        lang = (self.language or "").split("-")[0].strip().lower()
        if lang and lang != "auto":
            _add_field("language", lang)
        parts.append(
            f"--{boundary}\r\n"
            'Content-Disposition: form-data; name="file"; filename="audio.wav"\r\n'
            "Content-Type: audio/wav\r\n\r\n".encode("utf-8")
        )
        parts.append(wav_data)
        parts.append(f"\r\n--{boundary}--\r\n".encode("utf-8"))
        body = b"".join(parts)
        req = urllib.request.Request(
            self.endpoint,
            data=body,
            headers={
                "Authorization": f"Bearer {self.api_key}",
                "Content-Type": f"multipart/form-data; boundary={boundary}",
                "User-Agent": "Victoria/1.0",
            },
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=timeout or self.timeout) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        segments = payload.get("segments")
        if isinstance(segments, list) and segments:
            kept: list[str] = []
            for seg in segments:
                if not isinstance(seg, dict):
                    continue
                seg_text = str(seg.get("text") or "").strip()
                if not seg_text:
                    continue
                no_speech = float(seg.get("no_speech_prob") or 0.0)
                if no_speech >= 0.6:
                    continue
                if _is_whisper_hallucination(seg_text) and (
                    no_speech >= 0.25 or rms < 500.0
                ):
                    continue
                kept.append(seg_text)
            return " ".join(kept).strip()
        text = str(payload.get("text") or "").strip()
        if _is_whisper_hallucination(text) and rms < 500.0:
            return ""
        return text


class GoogleCloudSTTEngine(BaseSTTEngine):
    """Online Google Cloud Speech-to-Text v1 over HTTPS."""

    def __init__(
        self,
        api_key: str,
        *,
        language: Optional[str] = "vi",
        timeout: float = 4.0,
    ) -> None:
        self.api_key = (api_key or "").strip()
        self.language = language
        self.timeout = timeout

    @property
    def name(self) -> str:
        return "google_stt"

    @property
    def uses_cloud(self) -> bool:
        return self.is_available()

    def is_available(self) -> bool:
        return bool(self.api_key)

    def transcribe_file(self, wav_path: str) -> str:
        if not self.api_key:
            return ""
        with open(wav_path, "rb") as fh:
            return self.transcribe_bytes(fh.read())

    def transcribe_bytes(
        self,
        pcm_bytes: bytes,
        sample_rate: int = 16000,
        vad_filter: Optional[bool] = None,
        timeout: Optional[float] = None,
    ) -> str:
        if not self.api_key or not pcm_bytes:
            return ""
        raw_pcm, rate = _to_raw_pcm(pcm_bytes, default_rate=sample_rate)
        lang_code = _google_lang_code(self.language)
        alt_langs = ["en-US"] if lang_code != "en-US" else ["vi-VN"]
        body = json.dumps(
            {
                "config": {
                    "encoding": "LINEAR16",
                    "sampleRateHertz": rate,
                    "languageCode": lang_code,
                    "alternativeLanguageCodes": alt_langs,
                    "enableAutomaticPunctuation": True,
                },
                "audio": {"content": base64.b64encode(raw_pcm).decode("ascii")},
            }
        ).encode("utf-8")
        url = (
            "https://speech.googleapis.com/v1/speech:recognize?key="
            f"{urllib.parse.quote(self.api_key, safe='')}"
        )
        req = urllib.request.Request(
            url,
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=timeout or self.timeout) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        pieces: list[str] = []
        for result in payload.get("results") or []:
            alts = result.get("alternatives") or []
            if alts and alts[0].get("transcript"):
                pieces.append(str(alts[0]["transcript"]).strip())
        return " ".join(pieces).strip()


class HybridSTTEngine(BaseSTTEngine):
    """Cloud-first STT with automatic cooldown backoff and offline local fallback."""

    def __init__(
        self,
        cloud_engines: List[BaseSTTEngine],
        fallback: BaseSTTEngine,
        *,
        backoff_seconds: float = 15.0,
    ) -> None:
        self._cloud_engines = [e for e in cloud_engines if e.is_available()]
        self._fallback = fallback
        self._backoff_seconds = backoff_seconds
        self._backoff_until: dict[str, float] = {}
        self._lock = threading.Lock()

    @property
    def name(self) -> str:
        if self._cloud_engines:
            return f"{self._cloud_engines[0].name}+fallback"
        return self._fallback.name

    @property
    def language(self) -> Optional[str]:
        return getattr(self._fallback, "language", None)

    @language.setter
    def language(self, value: Optional[str]) -> None:
        for eng in self._cloud_engines:
            if hasattr(eng, "language"):
                eng.language = value
        if hasattr(self._fallback, "language"):
            self._fallback.language = value

    def is_available(self) -> bool:
        return bool(self._cloud_engines) or self._fallback.is_available()

    @property
    def uses_cloud(self) -> bool:
        now = time.monotonic()
        with self._lock:
            return any(
                now >= self._backoff_until.get(eng.name, 0.0)
                for eng in self._cloud_engines
            )

    def _try_cloud(
        self, pcm_bytes: bytes, sample_rate: int, *, timeout: Optional[float] = None
    ) -> Optional[str]:
        now = time.monotonic()
        for eng in self._cloud_engines:
            with self._lock:
                if now < self._backoff_until.get(eng.name, 0.0):
                    continue
            try:
                if timeout is not None:
                    return eng.transcribe_bytes(
                        pcm_bytes, sample_rate=sample_rate, timeout=timeout
                    )  # type: ignore[call-arg]
                return eng.transcribe_bytes(pcm_bytes, sample_rate=sample_rate)
            except Exception as exc:
                logger.warning(
                    "Cloud STT %s failed (%s); falling back to offline STT",
                    eng.name,
                    exc,
                )
                with self._lock:
                    self._backoff_until[eng.name] = (
                        time.monotonic() + self._backoff_seconds
                    )
        return None

    def transcribe_file(self, wav_path: str) -> str:
        with open(wav_path, "rb") as fh:
            return self.transcribe_bytes(fh.read())

    def transcribe_bytes(
        self,
        pcm_bytes: bytes,
        sample_rate: int = 16000,
        vad_filter: Optional[bool] = None,
    ) -> str:
        cloud_text = self._try_cloud(pcm_bytes, sample_rate)
        if cloud_text is not None:
            return cloud_text
        if vad_filter is not None:
            try:
                return self._fallback.transcribe_bytes(
                    pcm_bytes, sample_rate=sample_rate, vad_filter=vad_filter
                )  # type: ignore[call-arg]
            except TypeError:
                pass
        return self._fallback.transcribe_bytes(pcm_bytes, sample_rate=sample_rate)

    def transcribe_bytes_partial(
        self, pcm_bytes: bytes, sample_rate: int = 16000
    ) -> str:
        # Never block on slow offline Whisper during live partial previews;
        # reserve fallback for final utterances.
        cloud_text = self._try_cloud(pcm_bytes, sample_rate, timeout=1.8)
        return cloud_text or ""


def create_stt_engine(
    engine_name: str = "faster_whisper",
    model_path: Optional[str] = None,
    language: str = "vi",
    *,
    google_api_key: str = "",
    groq_api_key: str = "",
    openai_api_key: str = "",
) -> BaseSTTEngine:
    model_target = model_path or "tiny"
    local_engine = FasterWhisperSTTEngine(
        model_size_or_path=model_target, language=language
    )
    mode = (engine_name or "faster_whisper").strip().lower()
    if mode == "faster_whisper":
        return local_engine

    cloud_engines: list[BaseSTTEngine] = []
    if mode == "google":
        if google_api_key:
            cloud_engines.append(
                GoogleCloudSTTEngine(google_api_key, language=language)
            )
    elif mode == "groq":
        if groq_api_key:
            cloud_engines.append(
                CloudWhisperSTTEngine(groq_api_key, provider="groq", language=language)
            )
    elif mode == "openai":
        if openai_api_key:
            cloud_engines.append(
                CloudWhisperSTTEngine(
                    openai_api_key, provider="openai", language=language
                )
            )
    elif mode == "auto":
        if groq_api_key:
            cloud_engines.append(
                CloudWhisperSTTEngine(groq_api_key, provider="groq", language=language)
            )
        if google_api_key:
            cloud_engines.append(
                GoogleCloudSTTEngine(google_api_key, language=language)
            )
        if openai_api_key:
            cloud_engines.append(
                CloudWhisperSTTEngine(
                    openai_api_key, provider="openai", language=language
                )
            )

    if cloud_engines:
        return HybridSTTEngine(cloud_engines, local_engine)
    return local_engine
