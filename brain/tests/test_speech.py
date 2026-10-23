#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import unittest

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
