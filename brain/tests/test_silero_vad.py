#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import struct
import unittest
from unittest.mock import MagicMock, patch

from victoria_brain.client import DaemonClient
from victoria_brain.config import AppConfig, AudioConfig, WakeConfig
from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.llm import MultiProviderRouter, OllamaProvider
from victoria_brain.protocol import IPCMessage
from victoria_brain.speech.vad import SpeechSegmenter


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
            wake=WakeConfig(enabled=True, engine="phrase", phrase="hey victoria"),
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

    def test_silero_vad_wrapper_supports_v6_hc_128_and_context(self):
        import sys
        import types

        from victoria_brain.speech.vad import SileroVADModelWrapper

        class FakeArr:
            def __init__(self, shape, data=None):
                self.shape = tuple(shape)
                self._data = data

            def reshape(self, *shape):
                if shape == (1, -1):
                    return FakeArr((1, 512), self._data)
                if shape == (-1,):
                    return self._data if self._data is not None else [0.85]
                return FakeArr(shape, self._data)

            def __truediv__(self, other):
                return self

            def __getitem__(self, item):
                return FakeArr((1, 64), self._data)

        fake_np = types.ModuleType("numpy")
        fake_np.float32 = "float32"
        fake_np.int64 = "int64"
        fake_np.int16 = "int16"
        fake_np.zeros = lambda shape, dtype=None: FakeArr(shape)
        fake_np.asarray = lambda obj, dtype=None: (
            obj if isinstance(obj, FakeArr) else FakeArr((1,), obj)
        )
        fake_np.array = lambda val, dtype=None: FakeArr((), val)
        fake_np.concatenate = lambda seq, axis=1: FakeArr(
            (1, sum(a.shape[1] for a in seq))
        )

        class FakeInput:
            def __init__(self, name, shape):
                self.name = name
                self.shape = shape

        class FakeV6Session:
            def __init__(self):
                self.seen_shapes = []

            def get_inputs(self):
                return [
                    FakeInput("input", [1, 576]),
                    FakeInput("h", [1, 1, 128]),
                    FakeInput("c", [1, 1, 128]),
                    FakeInput("sr", []),
                ]

            def run(self, _, feeds):
                self.seen_shapes.append(
                    (feeds["input"].shape, feeds["h"].shape, feeds["c"].shape)
                )
                assert feeds["input"].shape == (1, 576)
                assert feeds["h"].shape == (1, 1, 128)
                assert feeds["c"].shape == (1, 1, 128)
                return (
                    FakeArr((1, 1), [0.85]),
                    feeds["h"],
                    feeds["c"],
                )

        sess = FakeV6Session()
        with patch.dict(sys.modules, {"numpy": fake_np}):
            wrapper = SileroVADModelWrapper(session=sess)
            score = wrapper.score_frame(FakeArr((512,)))
        self.assertAlmostEqual(score, 0.85, places=4)
        self.assertEqual(sess.seen_shapes[0], ((1, 576), (1, 1, 128), (1, 1, 128)))


if __name__ == "__main__":
    unittest.main()
