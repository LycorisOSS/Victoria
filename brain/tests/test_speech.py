#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import sys
import tempfile
import types
import unittest
import wave
from pathlib import Path
from unittest import mock

from daqiao_brain.speech.stt import FasterWhisperSTTEngine, create_stt_engine
from daqiao_brain.speech.tts import (
    ESpeakTTSEngine,
    PiperTTSEngine,
    create_tts_engine,
)


class TestSpeechEngines(unittest.TestCase):
    def test_faster_whisper_engine(self):
        stt = FasterWhisperSTTEngine(model_size_or_path="tiny", language="vi")
        self.assertEqual(stt.name, "faster_whisper")
        self.assertEqual(stt.language, "vi")

    def test_piper_engine(self):
        tts = PiperTTSEngine(model_path="nonexistent.onnx")
        self.assertEqual(tts.name, "piper")
        self.assertFalse(tts.is_available())

    def test_piper_api_synthesis(self):
        class FakeVoice:
            @classmethod
            def load(cls, model_path, config_path=None):
                return cls()

            def synthesize_wav(self, text, wav_file):
                wav_file.setnchannels(1)
                wav_file.setsampwidth(2)
                wav_file.setframerate(16000)
                wav_file.writeframes(b"\0\0" * 1600)

        with tempfile.TemporaryDirectory() as tmp:
            model = Path(tmp) / "voice.onnx"
            model.write_bytes(b"")
            output = Path(tmp) / "out.wav"
            fake = types.SimpleNamespace(PiperVoice=FakeVoice)
            with mock.patch.dict(sys.modules, {"piper": fake}):
                tts = PiperTTSEngine(model_path=str(model))
                self.assertTrue(tts.is_available())
                self.assertTrue(tts.synthesize_to_file("hello", str(output)))

            with wave.open(str(output), "rb") as wav_file:
                self.assertEqual(wav_file.getnchannels(), 1)
                self.assertEqual(wav_file.getframerate(), 16000)

    def test_espeak_engine(self):
        espeak = ESpeakTTSEngine(language="vi")
        self.assertEqual(espeak.name, "espeak")
        self.assertEqual(espeak.language, "vi")

    def test_factory_creation(self):
        stt = create_stt_engine("faster_whisper")
        self.assertEqual(stt.name, "faster_whisper")

        tts = create_tts_engine("piper")
        self.assertIn(tts.name, ("piper", "espeak", "pyttsx3"))


if __name__ == "__main__":
    unittest.main()
