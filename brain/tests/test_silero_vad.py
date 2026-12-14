#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import struct
import unittest
from unittest.mock import MagicMock, patch

from daqiao_brain.client import DaemonClient
from daqiao_brain.config import AppConfig, AudioConfig, WakeConfig
from daqiao_brain.db import AssistantDB
from daqiao_brain.engine import AssistantEngine
from daqiao_brain.llm import MultiProviderRouter, OllamaProvider
from daqiao_brain.protocol import IPCMessage
from daqiao_brain.speech.vad import SpeechSegmenter


def _pcm_frame(sample: int = 100) -> bytes:
    return struct.pack("<512h", *([sample] * 512))


class TestSileroVAD(unittest.TestCase):
    def test_segmenter_captures_preroll_and_ends_on_silence(self):
        probs = iter(
            [
                0.05,
                0.05,  # preroll
                0.90,
                0.10,  # single impulse rejected
                0.85,
                0.88,
                0.92,  # speech onset (3 frames)
                0.60,
                0.40,  # sustained speech above neg_threshold=0.35
                0.10,
                0.10,
                0.10,  # silence (3 frames)
            ]
        )
        seg = SpeechSegmenter(
            lambda _b: next(probs, 0.0),
            threshold=0.5,
            neg_threshold=0.35,
            min_speech_frames=3,
            silence_frames=3,
            preroll_frames=2,
        )

        started_count = 0
        outputs = []
        for i in range(12):
            ev = seg.process_frame(_pcm_frame(i + 1))
            if ev.started:
                started_count += 1
            if ev.pcm_bytes is not None:
                outputs.append(ev)

        self.assertEqual(started_count, 1)
        self.assertEqual(len(outputs), 1)
        self.assertFalse(outputs[0].continuation)
        # 2 preroll/onset frames + 2 sustained frames + 3 silence frames = 7 frames total
        self.assertEqual(len(outputs[0].pcm_bytes), 7 * 512 * 2)

    def test_start_listening_bypasses_phrase_gate_and_skips_double_vad(self):
        db = AssistantDB(":memory:")
        engine = AssistantEngine(db=db, router=MultiProviderRouter([OllamaProvider()]))
        stt = MagicMock()
        stt.transcribe_bytes.return_value = "open spotify"
        cfg = AppConfig(
            audio=AudioConfig(sample_rate=16000),
            wake=WakeConfig(enabled=True, engine="phrase", phrase="hey daqiao"),
        )
        client = DaemonClient(engine=engine, config=cfg, stt_engine=stt)
        sent = []
        client._send_message = sent.append
        client._vad_listener = MagicMock()
        client._phrase_gate = True

        client._handle_message(IPCMessage("start_listening", {}))
        # Silero VAD mode must not send wake_detected (keeps audio_frame streaming).
        self.assertFalse(any(m.msg_type == "wake_detected" for m in sent))

        with patch.object(client, "_handle_voice_query") as mock_voice:
            client._process_audio_utterance(
                _pcm_frame(500), continuation=False, pre_segmented=True
            )

        stt.transcribe_bytes.assert_called_once()
        self.assertIs(stt.transcribe_bytes.call_args.kwargs.get("vad_filter"), False)
        mock_voice.assert_called_once_with("open spotify", wake_triggered=True)

    def test_start_listening_triggers_wake_gate_when_onnx_wake_active(self):
        db = AssistantDB(":memory:")
        engine = AssistantEngine(db=db, router=MultiProviderRouter([OllamaProvider()]))
        client = DaemonClient(engine=engine)
        sent = []
        client._send_message = sent.append
        client._wake_listener = MagicMock()

        client._handle_message(IPCMessage("start_listening", {}))
        self.assertTrue(any(m.msg_type == "wake_detected" for m in sent))


if __name__ == "__main__":
    unittest.main()
