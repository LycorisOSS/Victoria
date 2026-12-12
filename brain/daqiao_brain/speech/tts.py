#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import io
import json
import logging
import os
import shutil
import subprocess
import tempfile
import threading
import wave
from abc import ABC, abstractmethod
from typing import Optional

logger = logging.getLogger(__name__)

_LOCAL_MODEL_DIRS = (
    "/opt/daqiao/models/piper",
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
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if self.synthesize_to_file(text, tmp.name):
                with open(tmp.name, "rb") as f:
                    return f.read()
        return None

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
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if self.synthesize_to_file(text, tmp.name):
                with open(tmp.name, "rb") as f:
                    return f.read()
        return None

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
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if self.synthesize_to_file(text, tmp.name):
                with open(tmp.name, "rb") as f:
                    return f.read()
        return None

    def speak(self, text: str) -> bool:
        if not self._engine:
            return False
        try:
            self._engine.say(text)
            self._engine.runAndWait()
            return True
        except Exception:
            return False


def create_tts_engine(
    engine_name: str = "piper",
    model_path: Optional[str] = None,
    language: str = "vi",
) -> BaseTTSEngine:
    engine_lower = (engine_name or "piper").lower()
    if engine_lower == "piper":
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
    elif engine_lower == "espeak":
        return ESpeakTTSEngine(language=language)
    elif engine_lower == "pyttsx3":
        return Pyttsx3TTSEngine()

    return PiperTTSEngine(model_path=model_path, language=language)
