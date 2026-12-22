#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

import logging
import queue
import threading
import time
from collections import deque
from dataclasses import dataclass
from typing import Callable, Optional

logger = logging.getLogger(__name__)

_FRAME_SAMPLES = 512
_SAMPLE_RATE = 16000
_CONTEXT_SAMPLES = 64


class SileroVADUnavailable(RuntimeError):
    """Raised when Silero VAD ONNX runtime or model assets are unavailable."""


class SileroVADModelWrapper:
    """Stateful single-frame wrapper around faster-whisper's bundled Silero ONNX model."""

    def __init__(self, session=None) -> None:
        try:
            import numpy as np
        except Exception as exc:
            raise SileroVADUnavailable("numpy is required for Silero VAD") from exc

        if session is None:
            try:
                from faster_whisper.vad import get_vad_model

                vad_model = get_vad_model()
                session = getattr(vad_model, "session", vad_model)
            except Exception as exc:
                raise SileroVADUnavailable(
                    f"Silero VAD model unavailable: {exc}"
                ) from exc

        self._np = np
        self._session = session
        inputs = {inp.name: inp for inp in session.get_inputs()}
        self._input_names = set(inputs.keys())
        self._has_state = "state" in self._input_names
        self._has_hc = "h" in self._input_names and "c" in self._input_names
        self._state_shape = self._resolve_shape(inputs.get("state"), (2, 1, 128))
        self._hc_shape = self._resolve_shape(inputs.get("h"), (2, 1, 64))
        self._use_context = False
        if (self._has_state or self._has_hc) and "input" in inputs:
            shape = getattr(inputs["input"], "shape", None) or []
            if len(shape) >= 2:
                dim1 = shape[1]
                if dim1 == _FRAME_SAMPLES + _CONTEXT_SAMPLES or (
                    not isinstance(dim1, int)
                    and (self._has_state or self._hc_shape == (1, 1, 128))
                ):
                    self._use_context = True
        self.reset()

    @staticmethod
    def _resolve_shape(inp, default: tuple[int, ...]) -> tuple[int, ...]:
        raw = getattr(inp, "shape", None) if inp is not None else None
        if not raw or len(raw) != len(default):
            return default
        return tuple(
            dim if isinstance(dim, int) and dim > 0 else fallback
            for dim, fallback in zip(raw, default)
        )

    def reset(self) -> None:
        np = self._np
        self._context = np.zeros((1, _CONTEXT_SAMPLES), dtype=np.float32)
        if self._has_state:
            self._state = np.zeros(self._state_shape, dtype=np.float32)
        elif self._has_hc:
            self._h = np.zeros(self._hc_shape, dtype=np.float32)
            self._c = np.zeros(self._hc_shape, dtype=np.float32)

    def score_frame(self, pcm_int16) -> float:
        np = self._np
        audio = np.asarray(pcm_int16, dtype=np.float32).reshape(1, -1) / 32768.0
        if self._use_context:
            x = np.concatenate([self._context, audio], axis=1)
            self._context = audio[:, -_CONTEXT_SAMPLES:]
        else:
            x = audio
        if self._has_state:
            feeds = {"input": x, "state": self._state}
            if "sr" in self._input_names:
                feeds["sr"] = np.array(_SAMPLE_RATE, dtype=np.int64)
            out, state = self._session.run(None, feeds)
            self._state = state
            return float(np.asarray(out).reshape(-1)[0])

        if self._has_hc:
            feeds = {
                "input": x,
                "h": self._h,
                "c": self._c,
            }
            if "sr" in self._input_names:
                feeds["sr"] = np.array(_SAMPLE_RATE, dtype=np.int64)
            out, h, c = self._session.run(None, feeds)
            self._h = h
            self._c = c
            return float(np.asarray(out).reshape(-1)[0])

        out = self._session(audio.reshape(-1), num_samples=_FRAME_SAMPLES)
        return float(np.asarray(out).reshape(-1)[0])


@dataclass
class SegmentEvent:
    started: bool = False
    pcm_bytes: Optional[bytes] = None
    continuation: bool = False
    partial_pcm_bytes: Optional[bytes] = None


class SpeechSegmenter:
    """Segments 16 kHz int16 frames into complete speech utterances using speech probabilities."""

    def __init__(
        self,
        scorer: Callable[[bytes], float],
        *,
        threshold: float = 0.5,
        neg_threshold: float = 0.35,
        min_speech_frames: int = 3,
        silence_frames: int = 28,
        preroll_frames: int = 10,
        max_utterance_frames: int = 350,
        max_continuations: int = 2,
        partial_interval_frames: int = 24,
    ) -> None:
        self._scorer = scorer
        self.threshold = threshold
        self.neg_threshold = neg_threshold
        self.min_speech_frames = max(1, min_speech_frames)
        self.silence_frames = max(1, silence_frames)
        self.preroll_frames = max(0, preroll_frames)
        self.max_utterance_frames = max(1, max_utterance_frames)
        self.max_continuations = max(0, max_continuations)
        self.partial_interval_frames = max(0, partial_interval_frames)

        self._active = False
        self._speech_streak = 0
        self._silence_count = 0
        self._active_frames = 0
        self._continuations = 0
        self._preroll: deque[bytes] = deque(maxlen=self.preroll_frames or 1)
        self._capture = bytearray()

    @property
    def is_active(self) -> bool:
        return self._active

    def reset(self) -> None:
        self._active = False
        self._speech_streak = 0
        self._silence_count = 0
        self._active_frames = 0
        self._continuations = 0
        self._preroll.clear()
        self._capture.clear()

    def process_frame(self, frame_bytes: bytes) -> SegmentEvent:
        prob = self._scorer(frame_bytes)
        started = False

        if not self._active:
            if prob >= self.threshold:
                self._speech_streak += 1
                self._preroll.append(frame_bytes)
                if self._speech_streak >= self.min_speech_frames:
                    self._active = True
                    self._silence_count = 0
                    self._active_frames = len(self._preroll)
                    self._continuations = 0
                    self._capture.clear()
                    for chunk in self._preroll:
                        self._capture.extend(chunk)
                    self._preroll.clear()
                    started = True
            else:
                self._speech_streak = 0
                if self.preroll_frames > 0:
                    self._preroll.append(frame_bytes)
            return SegmentEvent(started=started)

        self._capture.extend(frame_bytes)
        self._active_frames += 1

        if prob >= self.neg_threshold:
            self._silence_count = 0
        else:
            self._silence_count += 1

        if self._silence_count >= self.silence_frames:
            pcm = bytes(self._capture)
            self.reset()
            return SegmentEvent(pcm_bytes=pcm, continuation=False)

        if self._active_frames >= self.max_utterance_frames:
            pcm = bytes(self._capture)
            self._capture.clear()
            self._active_frames = 0
            self._silence_count = 0
            if self._continuations < self.max_continuations:
                self._continuations += 1
                return SegmentEvent(pcm_bytes=pcm, continuation=True)
            self.reset()
            return SegmentEvent(pcm_bytes=pcm, continuation=False)

        if (
            self.partial_interval_frames > 0
            and self._silence_count < 6
            and self._active_frames >= self.partial_interval_frames
            and self._active_frames % self.partial_interval_frames == 0
        ):
            return SegmentEvent(partial_pcm_bytes=bytes(self._capture))

        return SegmentEvent()


class SileroVADListener:
    """Runs live Silero VAD over streamed 16 kHz PCM frames on a background thread."""

    def __init__(
        self,
        on_start: Optional[Callable[[], None]] = None,
        on_utterance: Optional[Callable[[bytes, bool], None]] = None,
        on_partial: Optional[Callable[[bytes], None]] = None,
        *,
        threshold: float = 0.5,
        silence_frames: int = 28,
        partial_interval_frames: int = 24,
        model_wrapper: Optional[SileroVADModelWrapper] = None,
    ) -> None:
        self._model = model_wrapper or SileroVADModelWrapper()
        try:
            import numpy as np
        except Exception as exc:
            raise SileroVADUnavailable("numpy is required for Silero VAD") from exc

        self._np = np
        self._on_start = on_start
        self._on_utterance = on_utterance
        self._on_partial = on_partial
        self._segmenter = SpeechSegmenter(
            self._score_bytes,
            threshold=threshold,
            silence_frames=silence_frames,
            partial_interval_frames=partial_interval_frames,
        )
        self._queue: queue.Queue[bytes] = queue.Queue(maxsize=96)
        self._state_lock = threading.Lock()
        self._reset_pending = False
        self._running = True
        self._thread = threading.Thread(
            target=self._run,
            name="victoria-silero-vad",
            daemon=True,
        )
        self._thread.start()
        logger.info("Live Silero VAD listener started")

    def _score_bytes(self, frame_bytes: bytes) -> float:
        pcm = self._np.frombuffer(frame_bytes, dtype=self._np.int16)
        return self._model.score_frame(pcm)

    def feed(self, pcm_bytes: bytes) -> None:
        if not self._running or not pcm_bytes:
            return
        try:
            self._queue.put_nowait(pcm_bytes)
        except queue.Full:
            pass

    def set_partial_interval(self, frames: int) -> None:
        with self._state_lock:
            self._segmenter.partial_interval_frames = max(0, int(frames))

    def reset(self) -> None:
        while not self._queue.empty():
            try:
                self._queue.get_nowait()
            except queue.Empty:
                break
        with self._state_lock:
            self._segmenter.reset()
            self._model.reset()
            self._reset_pending = True

    def _run(self) -> None:
        raw_buf = bytearray()
        frame_bytes = _FRAME_SAMPLES * 2

        while self._running:
            try:
                chunk = self._queue.get(timeout=0.5)
            except queue.Empty:
                continue
            if not chunk:
                continue

            try:
                raw_buf.extend(chunk)
                while self._running and len(raw_buf) >= frame_bytes:
                    with self._state_lock:
                        if self._reset_pending:
                            raw_buf.clear()
                            self._reset_pending = False
                            break
                        frame = bytes(raw_buf[:frame_bytes])
                        del raw_buf[:frame_bytes]
                        ev = self._segmenter.process_frame(frame)
                    if ev.started and self._on_start:
                        self._on_start()
                    if ev.partial_pcm_bytes and self._on_partial:
                        self._on_partial(ev.partial_pcm_bytes)
                    if ev.pcm_bytes and self._on_utterance:
                        self._on_utterance(ev.pcm_bytes, ev.continuation)
            except Exception:
                logger.warning("Silero VAD inference failed", exc_info=True)
                time.sleep(0.05)

    def stop(self) -> None:
        self._running = False
        try:
            self._queue.put_nowait(b"")
        except queue.Full:
            pass
        if self._thread is not threading.current_thread():
            self._thread.join(timeout=1.0)
