#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import base64
import json
import unittest
from unittest.mock import MagicMock, patch

from victoria_brain.config import AppConfig
from victoria_brain.speech import (
    BaseSTTEngine,
    BaseTTSEngine,
    CloudWhisperSTTEngine,
    GoogleCloudSTTEngine,
    GoogleCloudTTSEngine,
    HybridSTTEngine,
    HybridTTSEngine,
)


class _DummySTT(BaseSTTEngine):
    def __init__(self, reply: str = "offline text", fail: bool = False):
        self.reply = reply
        self.fail = fail
        self.calls = 0
        self.language = "en"

    @property
    def name(self) -> str:
        return "dummy_stt"

    def is_available(self) -> bool:
        return True

    def transcribe_file(self, wav_path: str) -> str:
        return self.transcribe_bytes(b"00")

    def transcribe_bytes(self, pcm_bytes: bytes, sample_rate: int = 16000) -> str:
        self.calls += 1
        if self.fail:
            raise OSError("network down")
        return self.reply


class _DummyTTS(BaseTTSEngine):
    def __init__(self, payload: bytes = b"RIFFoffline", fail: bool = False):
        self.payload = payload
        self.fail = fail
        self.calls = 0
        self.language = "en"

    @property
    def name(self) -> str:
        return "dummy_tts"

    def synthesize_to_file(self, text: str, output_wav_path: str) -> bool:
        return True

    def synthesize_to_bytes(self, text: str) -> bytes | None:
        self.calls += 1
        if self.fail:
            raise OSError("network down")
        return self.payload

    def speak(self, text: str) -> bool:
        return True


class _FakeHTTPResponse:
    def __init__(self, payload: dict):
        self._raw = json.dumps(payload).encode("utf-8")

    def read(self) -> bytes:
        return self._raw

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False


class TestHybridSpeech(unittest.TestCase):
    def test_hybrid_stt_uses_cloud_then_backs_off_to_local_offline(self):
        cloud = _DummySTT(reply="cloud hello", fail=False)
        local = _DummySTT(reply="local hello", fail=False)
        hybrid = HybridSTTEngine([cloud], local, backoff_seconds=60.0)

        self.assertEqual(hybrid.transcribe_bytes(b"\x00\x01" * 100), "cloud hello")
        self.assertEqual(cloud.calls, 1)
        self.assertEqual(local.calls, 0)

        cloud.fail = True
        self.assertEqual(hybrid.transcribe_bytes(b"\x00\x01" * 100), "local hello")
        self.assertEqual(cloud.calls, 2)
        self.assertEqual(local.calls, 1)

        # Still inside backoff window: cloud should not be called again.
        self.assertEqual(hybrid.transcribe_bytes(b"\x00\x01" * 100), "local hello")
        self.assertEqual(cloud.calls, 2)
        self.assertEqual(local.calls, 2)

    def test_hybrid_tts_uses_cloud_then_backs_off_to_local_offline(self):
        cloud = _DummyTTS(payload=b"RIFFgoogle", fail=False)
        local = _DummyTTS(payload=b"RIFFpiper", fail=False)
        hybrid = HybridTTSEngine(cloud, local, backoff_seconds=60.0)

        self.assertEqual(hybrid.synthesize_to_bytes("hello"), b"RIFFgoogle")
        self.assertEqual(cloud.calls, 1)
        self.assertEqual(local.calls, 0)

        cloud.fail = True
        self.assertEqual(hybrid.synthesize_to_bytes("hello"), b"RIFFpiper")
        self.assertEqual(cloud.calls, 2)
        self.assertEqual(local.calls, 1)

        # Backoff skips cloud immediately while offline.
        self.assertEqual(hybrid.synthesize_to_bytes("hello"), b"RIFFpiper")
        self.assertEqual(cloud.calls, 2)
        self.assertEqual(local.calls, 2)

    @patch("urllib.request.urlopen")
    def test_google_cloud_stt_and_tts_and_groq_whisper(self, mock_open: MagicMock):
        mock_open.return_value = _FakeHTTPResponse(
            {"results": [{"alternatives": [{"transcript": "xin chao victoria"}]}]}
        )
        gstt = GoogleCloudSTTEngine("test-key", language="vi")
        self.assertEqual(gstt.transcribe_bytes(b"\x00\x00" * 320), "xin chao victoria")

        mock_open.return_value = _FakeHTTPResponse({"text": "hello from groq"})
        groq = CloudWhisperSTTEngine("gsk-test", provider="groq", language="en")
        self.assertEqual(groq.transcribe_bytes(b"\x00\x00" * 320), "")
        self.assertEqual(groq.transcribe_bytes(b"\x00\x08" * 320), "hello from groq")

        wav_bytes = b"RIFF\x24\x00\x00\x00WAVEfmt "
        mock_open.return_value = _FakeHTTPResponse(
            {"audioContent": base64.b64encode(wav_bytes).decode("ascii")}
        )
        gtts = GoogleCloudTTSEngine("test-key", language="en")
        self.assertEqual(gtts.synthesize_to_bytes("hi"), wav_bytes)

    def test_speech_config_persists_google_cloud_key_and_engines(self):
        cfg = AppConfig()
        cfg.apply_update(
            {
                "stt_engine": "auto",
                "tts_engine": "google",
                "google_cloud_api_key": "AIza-demo-key",
            }
        )
        self.assertEqual(cfg.speech.stt_engine, "auto")
        self.assertEqual(cfg.speech.tts_engine, "google")
        self.assertEqual(cfg.speech.google_cloud_api_key, "AIza-demo-key")
        toml_text = cfg.to_toml()
        self.assertIn('stt_engine = "auto"', toml_text)
        self.assertIn('tts_engine = "google"', toml_text)
        self.assertIn('google_cloud_api_key = "AIza-demo-key"', toml_text)

    def test_setup_portal_renders_voice_and_speech_section(self):
        from victoria_brain.setup_portal import render_portal_html

        page = render_portal_html(
            {
                "stt_engine": "auto",
                "tts_engine": "google",
                "has_google_cloud_api_key": True,
            }
        )
        self.assertIn("Voice &amp; Speech", page)
        self.assertIn("google_cloud_api_key", page)
        self.assertIn("stt_engine", page)
        self.assertIn("tts_engine", page)


if __name__ == "__main__":
    unittest.main()
