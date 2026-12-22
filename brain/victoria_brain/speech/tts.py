#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import io
import json
import logging
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import wave
from abc import ABC, abstractmethod
from typing import Optional

logger = logging.getLogger(__name__)

_LOCAL_MODEL_DIRS = (
    "/opt/victoria/models/piper",
    "models/piper",
    os.path.join(
        os.path.dirname(os.path.dirname(os.path.dirname(__file__))), "models", "piper"
    ),
)
_VOICE_ALIASES = {
    # vais1000 carries tone phonemes; 25hours_single collapses most tones.
    "vi": ("vi_VN-vais1000-medium", "vi_VN-25hours_single-low", "vi_VN-vivos-x_low"),
    "en": ("en_US-amy-low", "en_US-amy-medium", "en_GB-alba-medium"),
    "ja": ("ja_JP-hi_fi_captain-medium",),
}


def resolve_tts_model(model: Optional[str], language: str = "vi") -> tuple[str, str]:
    """Return (model_path, config_path) for a bundled Piper voice."""
    target = (model or "").strip()
    if target and os.path.isfile(target):
        config = f"{target}.json"
        return target, config if os.path.isfile(config) else ""

    names = []
    if target:
        names.append(target)
    names.extend(_VOICE_ALIASES.get(language[:2], ()))
    names.extend(_VOICE_ALIASES["en"])
    for base in _LOCAL_MODEL_DIRS:
        for name in names:
            candidate = os.path.join(base, f"{name}.onnx")
            if os.path.isfile(candidate):
                return candidate, f"{candidate}.json"
    return "", ""


class BaseTTSEngine(ABC):
    """Abstract interface for Text-to-Speech synthesis engines."""

    @property
    @abstractmethod
    def name(self) -> str:
        pass

    @abstractmethod
    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        """Synthesize text into a WAV audio file."""
        pass

    @abstractmethod
    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        """Synthesize text and return raw WAV or PCM bytes."""
        pass

    @abstractmethod
    def speak(self, text: str) -> bool:
        """Directly synthesize and play audio through speaker."""
        pass

    def prewarm(self) -> None:
        """Load any model needed by the first request, if the engine has one."""

    def _synthesize_via_tempfile(self, text: str) -> Optional[bytes]:
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if self.synthesize_to_file(text, tmp.name):
                with open(tmp.name, "rb") as f:
                    return f.read()
        return None


class PiperTTSEngine(BaseTTSEngine):
    """
    Offline neural Text-to-Speech engine using Piper ONNX.
    Very natural sounding voice with low latency and lightweight RAM footprint,
    making it the premier choice for Raspberry Pi 4B smart speaker setups.
    """

    def __init__(
        self,
        model_path: Optional[str] = None,
        config_path: Optional[str] = None,
        piper_bin: str = "piper",
        language: str = "vi",
    ):
        resolved, resolved_config = resolve_tts_model(
            model_path or os.environ.get("PIPER_MODEL_PATH"), language
        )
        self.model_path = resolved
        self.config_path = config_path or resolved_config
        self.piper_bin = piper_bin
        self._voice = None
        self._lock = threading.Lock()

    @property
    def name(self) -> str:
        return "piper"

    def prewarm(self) -> None:
        # Loading the ONNX voice costs seconds on a Pi 4; do it before the
        # first request instead of inside it.
        if not self.is_available() or not self.model_path:
            return
        try:
            with self._lock:
                self._load_voice()
        except Exception:
            logger.warning("Piper voice preload failed", exc_info=True)

    def is_available(self) -> bool:
        model_exists = bool(self.model_path) and os.path.exists(self.model_path)
        if not model_exists:
            logger.warning("No Piper voice model found; using a fallback engine")
            return False
        if self._missing_phonemizer():
            return False
        if self._piper_api_available():
            return True
        if shutil.which(self.piper_bin) is None:
            logger.warning("Piper binary '%s' not found in PATH", self.piper_bin)
            return False
        return True

    def missing_dependency(self) -> str:
        """Name the phonemizer this voice needs but the install lacks."""
        return self._missing_phonemizer()

    def _missing_phonemizer(self) -> str:
        cache_key = (self.model_path, self.config_path)
        cached = getattr(self, "_cached_phonemizer_key", None)
        if cached == cache_key:
            return getattr(self, "_cached_missing_phonemizer", "")
        if not self.model_path:
            return ""
        try:
            with open(
                self.config_path or f"{self.model_path}.json", encoding="utf-8"
            ) as fh:
                phoneme_type = json.load(fh).get("phoneme_type")
        except Exception:
            self._cached_phonemizer_key = cache_key
            self._cached_missing_phonemizer = ""
            return ""
        missing = ""
        if phoneme_type == "japanese":
            try:
                import pyopenjtalk  # noqa: F401
            except Exception:
                missing = "pyopenjtalk"
        self._cached_phonemizer_key = cache_key
        self._cached_missing_phonemizer = missing
        return missing

    @staticmethod
    def _piper_api_available() -> bool:
        try:
            import piper  # noqa: F401
        except Exception:
            return False
        return True

    def _load_voice(self):
        if self._voice is None:
            from piper import PiperVoice

            self._voice = PiperVoice.load(
                self.model_path, config_path=self.config_path or None
            )
        return self._voice

    def _synthesize_with_cli(self, text: str, output_wav_path: str) -> bool:
        cmd = [
            self.piper_bin,
            "--model",
            self.model_path,
            "--output_file",
            output_wav_path,
        ]
        if self.config_path and os.path.exists(self.config_path):
            cmd.extend(["--config", self.config_path])
        try:
            proc = subprocess.run(
                cmd,
                input=text.encode("utf-8"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=30,
                check=True,
            )
            return proc.returncode == 0 and os.path.exists(output_wav_path)
        except Exception:
            logger.warning("Piper CLI synthesis failed", exc_info=True)
            return False

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        if not self.is_available() or not self.model_path:
            return False
        with self._lock:
            try:
                voice = self._load_voice()
                with wave.open(output_wav_path, "wb") as wav_file:
                    voice.synthesize_wav(text, wav_file)
                return (
                    os.path.exists(output_wav_path)
                    and os.path.getsize(output_wav_path) > 44
                )
            except Exception:
                logger.warning(
                    "Piper synthesis failed; falling back to CLI", exc_info=True
                )
                if shutil.which(self.piper_bin) is None:
                    return False
                return self._synthesize_with_cli(text, output_wav_path)

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        if not self.is_available() or not self.model_path:
            return None
        if self._piper_api_available():
            with self._lock:
                try:
                    voice = self._load_voice()
                    buf = io.BytesIO()
                    with wave.open(buf, "wb") as wav_file:
                        voice.synthesize_wav(text, wav_file)
                    data = buf.getvalue()
                    if len(data) > 44:
                        return data
                except Exception:
                    logger.warning(
                        "Piper in-memory synthesis failed; falling back to CLI",
                        exc_info=True,
                    )
        return self._synthesize_via_tempfile(text)

    def speak(self, text: str) -> bool:
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if self.synthesize_to_file(text, tmp.name):
                # Use aplay or paplay on Linux/Pi
                aplay = shutil.which("aplay") or shutil.which("paplay")
                if aplay:
                    try:
                        res = subprocess.run([aplay, tmp.name], timeout=15)
                        return res.returncode == 0
                    except subprocess.TimeoutExpired:
                        logger.warning("aplay timed out during Piper speak")
                        return False
        return False


class ESpeakTTSEngine(BaseTTSEngine):
    """
    Offline formant-based Text-to-Speech engine using eSpeak-ng / eSpeak.
    Ultra-lightweight (<10MB RAM) with instant start-up, natively available
    on Raspberry Pi OS and Debian.
    """

    def __init__(self, language: str = "vi", speed: int = 150):
        self.language = language
        self.speed = speed
        self._bin = shutil.which("espeak-ng") or shutil.which("espeak")

    @property
    def name(self) -> str:
        return "espeak"

    def is_available(self) -> bool:
        return self._bin is not None

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        if not self.is_available() or not self._bin:
            return False
        try:
            cmd = [
                self._bin,
                "-v",
                self.language,
                "-s",
                str(self.speed),
                "-w",
                output_wav_path,
                "--",
                text,
            ]
            res = subprocess.run(cmd, timeout=8, check=True)
            return res.returncode == 0 and os.path.exists(output_wav_path)
        except Exception:
            return False

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        if not self.is_available():
            return None
        return self._synthesize_via_tempfile(text)

    def speak(self, text: str) -> bool:
        if not self.is_available() or not self._bin:
            return False
        try:
            cmd = [self._bin, "-v", self.language, "-s", str(self.speed), "--", text]
            res = subprocess.run(cmd, timeout=8)
            return res.returncode == 0
        except Exception:
            return False


class Pyttsx3TTSEngine(BaseTTSEngine):
    """Cross-platform offline wrapper using pyttsx3."""

    def __init__(self):
        self._engine = None
        try:
            import pyttsx3  # type: ignore

            self._engine = pyttsx3.init()
        except Exception:
            self._engine = None

    @property
    def name(self) -> str:
        return "pyttsx3"

    def is_available(self) -> bool:
        return self._engine is not None

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        if not self._engine:
            return False
        try:
            self._engine.save_to_file(text, output_wav_path)
            self._engine.runAndWait()
            return os.path.exists(output_wav_path)
        except Exception:
            return False

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        if not self.is_available():
            return None
        return self._synthesize_via_tempfile(text)

    def speak(self, text: str) -> bool:
        if not self._engine:
            return False
        try:
            self._engine.say(text)
            self._engine.runAndWait()
            return True
        except Exception:
            return False


_GOOGLE_TTS_VOICES = {
    "vi": ("vi-VN", "vi-VN-Neural2-A"),
    "en": ("en-US", "en-US-Neural2-F"),
    "ja": ("ja-JP", "ja-JP-Neural2-B"),
}


class GoogleCloudTTSEngine(BaseTTSEngine):
    """Online Google Cloud Text-to-Speech (Neural2) returning WAV audio directly."""

    def __init__(
        self,
        api_key: str,
        language: str = "vi",
        voice_name: str = "",
        timeout: float = 4.0,
    ) -> None:
        self.api_key = (api_key or "").strip()
        self.language = language
        self.voice_name = (voice_name or "").strip()
        self.timeout = timeout

    @property
    def name(self) -> str:
        return "google_tts"

    def is_available(self) -> bool:
        return bool(self.api_key)

    def _voice_spec(self) -> tuple[str, str]:
        lang_key = (self.language or "en").split("-")[0].strip().lower()
        lang_code, default_voice = _GOOGLE_TTS_VOICES.get(
            lang_key, _GOOGLE_TTS_VOICES["en"]
        )
        return lang_code, (self.voice_name or default_voice)

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        if not self.api_key or not text or not text.strip():
            return None
        lang_code, voice_name = self._voice_spec()
        body = json.dumps(
            {
                "input": {"text": text},
                "voice": {"languageCode": lang_code, "name": voice_name},
                "audioConfig": {
                    "audioEncoding": "LINEAR16",
                    "sampleRateHertz": 24000,
                },
            }
        ).encode("utf-8")
        url = (
            "https://texttospeech.googleapis.com/v1/text:synthesize?key="
            f"{urllib.parse.quote(self.api_key, safe='')}"
        )
        req = urllib.request.Request(
            url,
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        audio_b64 = payload.get("audioContent")
        if not audio_b64:
            return None
        return base64.b64decode(audio_b64)

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        data = self.synthesize_to_bytes(text)
        if not data:
            return False
        with open(output_wav_path, "wb") as fh:
            fh.write(data)
        return True

    def speak(self, text: str) -> bool:
        data = self.synthesize_to_bytes(text)
        if not data:
            return False
        aplay = shutil.which("aplay")
        if not aplay:
            return False
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            tmp.write(data)
            tmp.flush()
            res = subprocess.run([aplay, tmp.name], timeout=15, check=False)
            return res.returncode == 0


class HybridTTSEngine(BaseTTSEngine):
    """Cloud-first TTS with automatic cooldown backoff and offline local fallback."""

    def __init__(
        self,
        cloud_engine: BaseTTSEngine,
        fallback: BaseTTSEngine,
        *,
        backoff_seconds: float = 30.0,
    ) -> None:
        self._cloud = cloud_engine
        self._fallback = fallback
        self._backoff_seconds = backoff_seconds
        self._backoff_until = 0.0
        self._lock = threading.Lock()

    @property
    def name(self) -> str:
        return f"{self._cloud.name}+fallback"

    @property
    def language(self) -> str:
        return str(getattr(self._cloud, "language", "vi"))

    @language.setter
    def language(self, value: str) -> None:
        if hasattr(self._cloud, "language"):
            self._cloud.language = value
        if hasattr(self._fallback, "language"):
            self._fallback.language = value

    def prewarm(self) -> None:
        self._fallback.prewarm()

    def _cloud_ready(self) -> bool:
        with self._lock:
            return time.monotonic() >= self._backoff_until

    def _mark_cloud_failed(self, exc: Exception) -> None:
        logger.warning(
            "Cloud TTS %s failed (%s); falling back to offline TTS",
            self._cloud.name,
            exc,
        )
        with self._lock:
            self._backoff_until = time.monotonic() + self._backoff_seconds

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        if self._cloud_ready():
            try:
                audio = self._cloud.synthesize_to_bytes(text)
                if audio:
                    return audio
            except Exception as exc:
                self._mark_cloud_failed(exc)
        return self._fallback.synthesize_to_bytes(text)

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        if self._cloud_ready():
            try:
                if self._cloud.synthesize_to_file(text, output_wav_path):
                    return True
            except Exception as exc:
                self._mark_cloud_failed(exc)
        return self._fallback.synthesize_to_file(text, output_wav_path)

    def speak(self, text: str) -> bool:
        if self._cloud_ready():
            try:
                if self._cloud.speak(text):
                    return True
            except Exception as exc:
                self._mark_cloud_failed(exc)
        return self._fallback.speak(text)


_EDGE_VOICES = {
    "en": "en-US-AriaNeural",
    "vi": "vi-VN-HoaiMyNeural",
    "ja": "ja-JP-NanamiNeural",
    "zh": "zh-CN-XiaoxiaoNeural",
    "ru": "ru-RU-SvetlanaNeural",
    "ko": "ko-KR-SunHiNeural",
    "fr": "fr-FR-DeniseNeural",
    "de": "de-DE-KatjaNeural",
    "es": "es-ES-ElviraNeural",
}

_VI_CHARS_RE = re.compile(
    r"[ăâđêôơưĂÂĐÊÔƠƯáàảãạấầẩẫậắằẳẵặéèẻẽẹếềểễệíìỉĩịóòỏõọốồổỗộớờởỡợúùủũụứừửữựýỳỷỹỵ]"
)
_CYRILLIC_RE = re.compile(r"[\u0400-\u04FF]")
_KANA_RE = re.compile(r"[\u3040-\u30FF]")
_HANGUL_RE = re.compile(r"[\uAC00-\uD7AF\u1100-\u11FF]")
_CJK_RE = re.compile(r"[\u4E00-\u9FFF]")


def detect_tts_language(text: str, fallback: str = "en") -> str:
    """Detect reply language from Unicode script so Edge TTS picks a native voice."""
    sample = text or ""
    if _KANA_RE.search(sample):
        return "ja"
    if _HANGUL_RE.search(sample):
        return "ko"
    if _CJK_RE.search(sample):
        return "zh"
    if _CYRILLIC_RE.search(sample):
        return "ru"
    if _VI_CHARS_RE.search(sample):
        return "vi"
    base = (fallback or "en").lower()[:2]
    return base if base in _EDGE_VOICES else "en"


_MD_LINK_RE = re.compile(r"\[([^\]]+)\]\([^)]+\)")
_MD_BULLET_RE = re.compile(r"(?m)^\s*(?:[-*•]+|\d+\.)\s+")
_MD_HEADING_RE = re.compile(r"(?m)^\s*#{1,6}\s+")
_MD_MARKS_RE = re.compile(r"[*_`~]+")


def clean_text_for_tts(text: str) -> str:
    """Strip Markdown formatting so TTS reads responses naturally."""
    cleaned = (text or "").strip()
    if not cleaned:
        return ""
    cleaned = _MD_LINK_RE.sub(r"\1", cleaned)
    cleaned = _MD_HEADING_RE.sub("", cleaned)
    cleaned = _MD_BULLET_RE.sub("", cleaned)
    cleaned = _MD_MARKS_RE.sub("", cleaned)
    cleaned = re.sub(r"\n{2,}", ". ", cleaned)
    cleaned = re.sub(r"\s+", " ", cleaned).strip()
    return cleaned


class EdgeTTSEngine(BaseTTSEngine):
    """Fast neural cloud TTS via Microsoft Edge TTS with ffmpeg WAV conversion."""

    def __init__(self, language: str = "vi", timeout: float = 30.0):
        self.language = language or "vi"
        self.timeout = timeout

    @property
    def name(self) -> str:
        return "edge_tts"

    def is_available(self) -> bool:
        try:
            import edge_tts  # noqa: F401
        except Exception:
            return False
        return shutil.which("ffmpeg") is not None

    def _voice_for_language(self, text: str = "") -> str:
        lang = detect_tts_language(text, fallback=self.language)
        return _EDGE_VOICES.get(lang, _EDGE_VOICES["en"])

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        cleaned = clean_text_for_tts(text)
        if not cleaned:
            return None
        import asyncio

        import edge_tts

        voice = self._voice_for_language(cleaned)

        async def _fetch_mp3() -> bytes:
            communicate = edge_tts.Communicate(cleaned, voice)
            chunks: list[bytes] = []
            async for chunk in communicate.stream():
                if chunk.get("type") == "audio":
                    data = chunk.get("data")
                    if data:
                        chunks.append(data)
            return b"".join(chunks)

        mp3_bytes = asyncio.run(asyncio.wait_for(_fetch_mp3(), timeout=self.timeout))
        if not mp3_bytes:
            return None

        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            raise RuntimeError("ffmpeg is required for EdgeTTSEngine")
        proc = subprocess.run(
            [
                ffmpeg,
                "-hide_banner",
                "-loglevel",
                "error",
                "-i",
                "pipe:0",
                "-f",
                "wav",
                "-ar",
                "16000",
                "-ac",
                "1",
                "pipe:1",
            ],
            input=mp3_bytes,
            capture_output=True,
            timeout=self.timeout,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout:
            err = proc.stderr.decode("utf-8", errors="ignore").strip()
            raise RuntimeError(f"ffmpeg decode failed: {err}")
        return proc.stdout

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        data = self.synthesize_to_bytes(text)
        if not data:
            return False
        with open(output_wav_path, "wb") as f:
            f.write(data)
        return True

    def speak(self, text: str) -> bool:
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if not self.synthesize_to_file(text, tmp.name):
                return False
            aplay = shutil.which("aplay")
            if not aplay:
                return False
            proc = subprocess.run([aplay, "-q", tmp.name], check=False)
            return proc.returncode == 0


def _create_local_tts_engine(
    engine_name: str = "piper",
    model_path: Optional[str] = None,
    language: str = "vi",
) -> BaseTTSEngine:
    engine_lower = (engine_name or "piper").lower()
    if engine_lower in ("piper", "auto", "google", "edge", "edge_tts"):
        engine = PiperTTSEngine(model_path=model_path, language=language)
        if engine.is_available():
            return engine
        missing = engine.missing_dependency()
        if missing:
            logger.error(
                "Piper voice '%s' needs %s, which is not installed",
                os.path.basename(engine.model_path or ""),
                missing,
            )
        espeak = ESpeakTTSEngine(language=language)
        if espeak.is_available():
            logger.warning("Piper unavailable; speaking with eSpeak instead")
            return espeak
        pyttsx = Pyttsx3TTSEngine()
        if pyttsx.is_available():
            logger.warning("Piper unavailable; speaking with pyttsx3 instead")
            return pyttsx
        logger.error(
            "No text-to-speech engine available: install piper-tts with a voice "
            "model or espeak-ng. Responses will be shown on screen only."
        )
        return engine
    if engine_lower == "espeak":
        return ESpeakTTSEngine(language=language)
    if engine_lower == "pyttsx3":
        return Pyttsx3TTSEngine()
    return PiperTTSEngine(model_path=model_path, language=language)


def create_tts_engine(
    engine_name: str = "piper",
    model_path: Optional[str] = None,
    language: str = "vi",
    *,
    google_api_key: str = "",
) -> BaseTTSEngine:
    local_engine = _create_local_tts_engine(
        engine_name=engine_name, model_path=model_path, language=language
    )
    mode = (engine_name or "piper").strip().lower()
    if mode in ("auto", "google") and (google_api_key or "").strip():
        return HybridTTSEngine(
            GoogleCloudTTSEngine(google_api_key, language=language),
            local_engine,
        )
    if mode in ("edge", "edge_tts", "auto"):
        edge = EdgeTTSEngine(language=language)
        if edge.is_available():
            return HybridTTSEngine(edge, local_engine)
    return local_engine
