#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import tempfile
import unittest

from daqiao_brain.speech.stt import MockSTTEngine, create_stt_engine
from daqiao_brain.speech.tts import create_tts_engine


class TestSpeechEngines(unittest.TestCase):
    def test_stt_mock_and_factory(self):
        engine = create_stt_engine("mock")
        self.assertEqual(engine.name, "mock")
        text = engine.transcribe_bytes(b"\x00" * 3200)
        self.assertTrue(len(text) > 0)

        # Factory with faster_whisper fallback
        fw_engine = create_stt_engine("faster_whisper")
        self.assertIn(fw_engine.name, ("faster_whisper", "mock"))

        custom = MockSTTEngine(default_text="mở rèm cửa")
        self.assertEqual(custom.transcribe_file("dummy.wav"), "mở rèm cửa")

    def test_tts_mock_and_factory(self):
        engine = create_tts_engine("mock")
        self.assertEqual(engine.name, "mock")
        self.assertTrue(engine.speak("Xin chào bạn"))
        self.assertEqual(getattr(engine, "last_spoken_text", None), "Xin chào bạn")

        # Factory with piper fallback
        piper_engine = create_tts_engine("piper")
        self.assertIn(piper_engine.name, ("piper", "espeak", "mock"))

        audio_bytes = engine.synthesize_to_bytes("Kiểm tra âm thanh")
        self.assertIsNotNone(audio_bytes)
        self.assertTrue(audio_bytes.startswith(b"RIFF"))

        with tempfile.NamedTemporaryFile(suffix=".wav") as tmp:
            self.assertTrue(engine.synthesize_to_file("File test", tmp.name))


if __name__ == "__main__":
    unittest.main()
