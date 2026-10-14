#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import os
import shutil
import subprocess
import tempfile
import wave
from abc import ABC, abstractmethod
from typing import Optional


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
    ):
        self.model_path = model_path or os.environ.get("PIPER_MODEL_PATH")
        self.config_path = config_path
        self.piper_bin = piper_bin

    @property
    def name(self) -> str:
        return "piper"

    def is_available(self) -> bool:
        piper_exists = shutil.which(self.piper_bin) is not None
        model_exists = self.model_path and os.path.exists(self.model_path)
        return bool(piper_exists and model_exists)

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        if not self.is_available() or not self.model_path:
            return False
        try:
            cmd = [
                self.piper_bin,
                "--model",
                self.model_path,
                "--output_file",
                output_wav_path,
            ]
            if self.config_path and os.path.exists(self.config_path):
                cmd.extend(["--config", self.config_path])
            proc = subprocess.run(
                cmd,
                input=text.encode("utf-8"),
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=10,
                check=True,
            )
            return proc.returncode == 0 and os.path.exists(output_wav_path)
        except Exception:
            return False

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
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
                    res = subprocess.run([aplay, tmp.name])
                    return res.returncode == 0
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
                text,
            ]
            res = subprocess.run(cmd, timeout=8, check=True)
            return res.returncode == 0 and os.path.exists(output_wav_path)
        except Exception:
            return False

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=True) as tmp:
            if self.synthesize_to_file(text, tmp.name):
                with open(tmp.name, "rb") as f:
                    return f.read()
        return None

    def speak(self, text: str) -> bool:
        if not self.is_available() or not self._bin:
            return False
        try:
            cmd = [self._bin, "-v", self.language, "-s", str(self.speed), text]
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


class MockTTSEngine(BaseTTSEngine):
    """
    Mock TTS engine for testing and headless simulations.
    Generates synthetic valid WAV headers so downstream audio players can parse.
    """

    def __init__(self):
        self.last_spoken_text: Optional[str] = None

    @property
    def name(self) -> str:
        return "mock"

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        self.last_spoken_text = text
        try:
            with wave.open(output_wav_path, "wb") as wf:
                wf.setnchannels(1)
                wf.setsampwidth(2)
                wf.setframerate(16000)
                # 0.1s of silence
                wf.writeframes(b"\x00" * 3200)
            return True
        except Exception:
            return False

    def synthesize_to_bytes(self, text: str) -> Optional[bytes]:
        self.last_spoken_text = text
        import io

        buf = io.BytesIO()
        with wave.open(buf, "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(16000)
            wf.writeframes(b"\x00" * 3200)
        return buf.getvalue()

    def speak(self, text: str) -> bool:
        self.last_spoken_text = text
        return True


def create_tts_engine(
    engine_name: str = "piper",
    model_path: Optional[str] = None,
    language: str = "vi",
) -> BaseTTSEngine:
    engine_lower = (engine_name or "piper").lower()
    if engine_lower == "piper":
        engine = PiperTTSEngine(model_path=model_path)
        if engine.is_available():
            return engine
        # Fallback to espeak if available
        espeak = ESpeakTTSEngine(language=language)
        if espeak.is_available():
            return espeak
        return MockTTSEngine()
    elif engine_lower == "espeak":
        espeak = ESpeakTTSEngine(language=language)
        if espeak.is_available():
            return espeak
        return MockTTSEngine()
    elif engine_lower == "pyttsx3":
        engine = Pyttsx3TTSEngine()
        if engine.is_available():
            return engine
        return MockTTSEngine()
    elif engine_lower == "mock":
        return MockTTSEngine()

    return MockTTSEngine()
