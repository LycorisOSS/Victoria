#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
"""Train openWakeWord-compatible ONNX wake word models for common assistant names."""

from __future__ import annotations

import argparse
import hashlib
import inspect
import os
import random
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Sequence

import numpy as np
import onnx
import onnxruntime as ort
import torch
import torch.nn as nn
from huggingface_hub import hf_hub_download
from openwakeword.model import Model as OpenWakeWordModel
from openwakeword.utils import AudioFeatures
from piper_tts import PiperVoice, SynthesisConfig
from scipy import signal

SAMPLE_RATE = 16000
CLIP_SAMPLES = SAMPLE_RATE * 2  # 2.0 s -> 16 openWakeWord embedding frames
EMBEDDING_FRAMES = 16
EMBEDDING_DIM = 96

PIPER_VOICES: tuple[tuple[str, str], ...] = (
    (
        "en/en_US/libritts_r/medium/en_US-libritts_r-medium.onnx",
        "en/en_US/libritts_r/medium/en_US-libritts_r-medium.onnx.json",
    ),
    (
        "en/en_GB/vctk/medium/en_GB-vctk-medium.onnx",
        "en/en_GB/vctk/medium/en_GB-vctk-medium.onnx.json",
    ),
)

SHARED_NEGATIVES: tuple[str, ...] = (
    "hey",
    "hey there",
    "hey you",
    "hey everyone",
    "hey buddy",
    "hey friend",
    "hey guys",
    "hey google",
    "hey siri",
    "hey alexa",
    "hey jarvis",
    "hey mycroft",
    "hey cortana",
    "ok google",
    "hello there",
    "hi everyone",
    "good morning",
    "good evening",
    "turn on the lights",
    "turn off the bedroom light",
    "what time is it right now",
    "how is the weather today",
    "set a timer for five minutes",
    "play some music please",
    "stop the music",
    "volume up",
    "volume down",
    "remind me to buy groceries",
    "what is on my calendar",
    "tell me a joke",
)


@dataclass(frozen=True)
class WakeSpec:
    slug: str
    phrase: str
    variants: tuple[str, ...]
    confusables: tuple[str, ...]


DEFAULT_WAKE_SPECS: dict[str, WakeSpec] = {
    "hey_victoria": WakeSpec(
        slug="hey_victoria",
        phrase="hey victoria",
        variants=(
            "Hey Victoria",
            "Hey, Victoria",
            "Hey Victoria!",
            "Hey Victoria?",
        ),
        confusables=(
            "hey victor",
            "victory",
            "hey victory",
            "hey historia",
            "hey gloria",
            "hey euphoria",
            "hey valeria",
            "hey maria",
            "hey editorial",
            "hey material",
            "hey tutorial",
            "hey cafeteria",
            "hey pizzeria",
            "hey bacteria",
            "victorian",
            "victoria secret",
            "hey vector",
            "hey Hector",
            "hey aurora",
            "hey daria",
        ),
    ),
    "hey_luna": WakeSpec(
        slug="hey_luna",
        phrase="hey luna",
        variants=(
            "Hey Luna",
            "Hey, Luna",
            "Hey Luna!",
            "Hey Luna?",
        ),
        confusables=(
            "hey tuna",
            "hey lunar",
            "hey lula",
            "hey lina",
            "hey lana",
            "hey nina",
            "hey mona",
            "hey bruno",
            "hey june",
            "hey loon",
            "hey balloon",
            "hey lagoon",
            "hey soon",
            "hey noon",
            "hey luke",
            "hey luca",
            "hey lucy",
            "hey lola",
            "lunar eclipse",
            "tuna sandwich",
        ),
    ),
    "hey_nova": WakeSpec(
        slug="hey_nova",
        phrase="hey nova",
        variants=(
            "Hey Nova",
            "Hey, Nova",
            "Hey Nova!",
            "Hey Nova?",
        ),
        confusables=(
            "hey over",
            "hey sofa",
            "hey rover",
            "hey dover",
            "hey clover",
            "hey nora",
            "hey noah",
            "hey know",
            "hey never",
            "hey lava",
            "hey java",
            "hey super",
            "hey motor",
            "hey november",
            "hey noble",
            "hey notice",
            "hey norman",
            "hey mona",
            "supernova",
            "over there",
        ),
    ),
    "hey_aria": WakeSpec(
        slug="hey_aria",
        phrase="hey aria",
        variants=(
            "Hey Aria",
            "Hey, Aria",
            "Hey Aria!",
            "Hey Aria?",
        ),
        confusables=(
            "hey area",
            "hey maria",
            "hey daria",
            "hey aaron",
            "hey eric",
            "hey opera",
            "hey aurora",
            "hey laura",
            "hey sarah",
            "hey clara",
            "hey tara",
            "hey barrier",
            "hey carrier",
            "hey harriet",
            "hey harry",
            "hey carry",
            "hey mario",
            "hey darius",
            "area code",
            "in this area",
        ),
    ),
    "hey_friday": WakeSpec(
        slug="hey_friday",
        phrase="hey friday",
        variants=(
            "Hey Friday",
            "Hey, Friday",
            "Hey Friday!",
            "Hey Friday?",
        ),
        confusables=(
            "hey monday",
            "hey tuesday",
            "hey wednesday",
            "hey thursday",
            "hey saturday",
            "hey sunday",
            "hey today",
            "hey holiday",
            "hey highway",
            "hey driveway",
            "hey sideways",
            "hey fried",
            "hey bright day",
            "hey my day",
            "hey freddy",
            "hey frankie",
            "hey freya",
            "hey pride",
            "black friday",
            "good friday",
        ),
    ),
    "hey_alice": WakeSpec(
        slug="hey_alice",
        phrase="hey alice",
        variants=(
            "Hey Alice",
            "Hey, Alice",
            "Hey Alice!",
            "Hey Alice?",
        ),
        confusables=(
            "hey alex",
            "hey allison",
            "hey palace",
            "hey dallas",
            "hey malice",
            "hey chalice",
            "hey atlas",
            "hey elise",
            "hey ellis",
            "hey alicia",
            "hey allen",
            "hey alyssa",
            "hey always",
            "hey alan",
            "hey alistair",
            "hey iris",
            "hey harris",
            "hey paris",
            "crystal palace",
            "in dallas",
        ),
    ),
}


class WakeWordClassifier(nn.Module):
    """Feed-forward classifier over openWakeWord (16, 96) embedding windows."""

    def __init__(self, hidden_dim: int = 128, dropout: float = 0.25) -> None:
        super().__init__()
        self.net = nn.Sequential(
            nn.Flatten(start_dim=1),
            nn.Linear(EMBEDDING_FRAMES * EMBEDDING_DIM, hidden_dim),
            nn.LayerNorm(hidden_dim),
            nn.ReLU(),
            nn.Dropout(dropout),
            nn.Linear(hidden_dim, hidden_dim),
            nn.LayerNorm(hidden_dim),
            nn.ReLU(),
            nn.Dropout(dropout),
            nn.Linear(hidden_dim, 1),
            nn.Sigmoid(),
        )

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        return self.net(x)


def _seed_everything(seed: int) -> None:
    random.seed(seed)
    np.random.seed(seed)
    torch.manual_seed(seed)


def _download_assets(cache_dir: Path) -> tuple[list[Path], Path]:
    cache_dir.mkdir(parents=True, exist_ok=True)
    voice_paths: list[Path] = []
    for onnx_rel, json_rel in PIPER_VOICES:
        onnx_path = Path(
            hf_hub_download(
                repo_id="rhasspy/piper-voices",
                filename=onnx_rel,
                cache_dir=str(cache_dir / "hf"),
            )
        )
        hf_hub_download(
            repo_id="rhasspy/piper-voices",
            filename=json_rel,
            cache_dir=str(cache_dir / "hf"),
        )
        voice_paths.append(onnx_path)

    val_features_path = Path(
        hf_hub_download(
            repo_id="davidscripka/openwakeword_features",
            repo_type="dataset",
            filename="validation_set_features.npy",
            cache_dir=str(cache_dir / "hf"),
        )
    )
    return voice_paths, val_features_path


def _load_voices(voice_paths: Sequence[Path]) -> list[tuple[PiperVoice, int]]:
    loaded: list[tuple[PiperVoice, int]] = []
    for path in voice_paths:
        voice = PiperVoice.load(str(path))
        num_speakers = max(1, int(getattr(voice.config, "num_speakers", 1)))
        loaded.append((voice, num_speakers))
    return loaded


def _synthesize_16k(
    voice: PiperVoice,
    text: str,
    speaker_id: int,
    rng: np.random.Generator,
) -> np.ndarray:
    cfg = SynthesisConfig(
        speaker_id=speaker_id,
        length_scale=float(rng.uniform(0.84, 1.18)),
        noise_scale=float(rng.uniform(0.45, 0.85)),
        noise_w_scale=float(rng.uniform(0.55, 0.90)),
        normalize_audio=True,
        volume=1.0,
    )
    chunks: list[np.ndarray] = []
    src_rate = int(voice.config.sample_rate)
    for chunk in voice.synthesize(text, syn_config=cfg):
        chunks.append(np.asarray(chunk.audio_float_array, dtype=np.float32))
    if not chunks:
        return np.zeros(0, dtype=np.float32)
    audio = np.concatenate(chunks)
    if src_rate != SAMPLE_RATE and audio.size > 0:
        audio = signal.resample_poly(audio, SAMPLE_RATE, src_rate).astype(np.float32)
    # Trim leading/trailing silence so wake alignment is consistent.
    peak = float(np.max(np.abs(audio))) if audio.size else 0.0
    if peak > 1e-4:
        mask = np.abs(audio) > peak * 0.02
        if np.any(mask):
            idx = np.flatnonzero(mask)
            start = max(0, int(idx[0]) - 400)
            end = min(audio.size, int(idx[-1]) + 400)
            audio = audio[start:end]
    return audio


def _generate_colored_noise(length: int, rng: np.random.Generator) -> np.ndarray:
    white = rng.standard_normal(length).astype(np.float32)
    kind = int(rng.integers(0, 3))
    if kind == 0:
        return white
    freqs = np.fft.rfftfreq(length, d=1.0 / SAMPLE_RATE)
    freqs[0] = 1.0
    exponent = 0.5 if kind == 1 else 1.0
    spectrum = np.fft.rfft(white) / (freqs**exponent)
    colored = np.fft.irfft(spectrum, n=length).astype(np.float32)
    std = float(np.std(colored))
    return colored / (std + 1e-6)


def _augment_to_window(
    audio: np.ndarray,
    rng: np.random.Generator,
    align_end: bool,
) -> np.ndarray:
    clip = audio.copy()
    if clip.size == 0:
        return np.zeros(CLIP_SAMPLES, dtype=np.int16)

    # Mild speed/pitch perturbation via resampling.
    if rng.random() < 0.5:
        factor = float(rng.uniform(0.92, 1.08))
        target_len = max(800, int(round(clip.size * factor)))
        clip = signal.resample(clip, target_len).astype(np.float32)

    # Simple synthetic room reverb on a subset of clips.
    if rng.random() < 0.35:
        rir_len = int(rng.integers(320, 1600))
        decay = np.exp(-np.linspace(0.0, float(rng.uniform(4.0, 8.0)), rir_len))
        rir = (rng.standard_normal(rir_len) * decay).astype(np.float32)
        rir[0] = 1.0
        rir /= np.sqrt(np.sum(rir**2) + 1e-8)
        clip = signal.fftconvolve(clip, rir, mode="full")[: clip.size].astype(
            np.float32
        )

    # Random high-pass / low-pass tilt to simulate varied microphones.
    if rng.random() < 0.35:
        low_hz = float(rng.uniform(80.0, 260.0))
        high_hz = float(rng.uniform(3400.0, 7200.0))
        sos = signal.butter(
            2, [low_hz, high_hz], btype="bandpass", fs=SAMPLE_RATE, output="sos"
        )
        clip = signal.sosfilt(sos, clip).astype(np.float32)

    # Normalize and apply random gain (-16 dB to +2 dB).
    peak = float(np.max(np.abs(clip)))
    if peak > 1e-5:
        clip = clip / peak
    gain = float(10.0 ** (rng.uniform(-16.0, -1.0) / 20.0))
    clip = clip * gain

    window = np.zeros(CLIP_SAMPLES, dtype=np.float32)
    if clip.size >= CLIP_SAMPLES:
        if align_end:
            window[:] = clip[-CLIP_SAMPLES:]
        else:
            start = int(rng.integers(0, clip.size - CLIP_SAMPLES + 1))
            window[:] = clip[start : start + CLIP_SAMPLES]
    else:
        if align_end:
            trail = int(rng.integers(0, min(4800, CLIP_SAMPLES - clip.size + 1)))
            end = CLIP_SAMPLES - trail
            window[end - clip.size : end] = clip
        else:
            offset = int(rng.integers(0, CLIP_SAMPLES - clip.size + 1))
            window[offset : offset + clip.size] = clip

    # Additive background noise.
    if rng.random() < 0.75:
        noise = _generate_colored_noise(CLIP_SAMPLES, rng)
        speech_rms = float(np.sqrt(np.mean(clip**2) + 1e-8))
        snr_db = float(rng.uniform(6.0, 32.0))
        noise_rms = speech_rms / (10.0 ** (snr_db / 20.0))
        noise_scale = noise_rms / (float(np.sqrt(np.mean(noise**2))) + 1e-8)
        window = window + noise * noise_scale

    window = np.clip(window, -0.99, 0.99)
    return (window * 32767.0).astype(np.int16)


def _split_speakers(
    voices: Sequence[tuple[PiperVoice, int]], val_fraction: float, seed: int
) -> tuple[list[tuple[int, int]], list[tuple[int, int]]]:
    rng = random.Random(seed)
    train_pool: list[tuple[int, int]] = []
    val_pool: list[tuple[int, int]] = []
    for voice_idx, (_, count) in enumerate(voices):
        ids = list(range(count))
        rng.shuffle(ids)
        n_val = max(1, int(round(count * val_fraction)))
        val_ids = ids[:n_val]
        train_ids = ids[n_val:] if count > n_val else ids
        train_pool.extend((voice_idx, sid) for sid in train_ids)
        val_pool.extend((voice_idx, sid) for sid in val_ids)
    return train_pool, val_pool


def _synthesize_clips(
    voices: Sequence[tuple[PiperVoice, int]],
    speaker_pool: Sequence[tuple[int, int]],
    phrases: Sequence[str],
    count: int,
    rng: np.random.Generator,
) -> list[np.ndarray]:
    clips: list[np.ndarray] = []
    n_speakers = len(speaker_pool)
    n_phrases = len(phrases)
    for i in range(count):
        voice_idx, speaker_id = speaker_pool[int(rng.integers(0, n_speakers))]
        text = phrases[i % n_phrases]
        audio = _synthesize_16k(voices[voice_idx][0], text, speaker_id, rng)
        if audio.size >= 1600:
            clips.append(audio)
    return clips


def _embed_augmented(
    af: AudioFeatures,
    clips: Sequence[np.ndarray],
    aug_per_clip: int,
    align_end: bool,
    rng: np.random.Generator,
    ncpu: int,
) -> np.ndarray:
    if not clips:
        return np.zeros((0, EMBEDDING_FRAMES, EMBEDDING_DIM), dtype=np.float32)
    windows = np.empty((len(clips) * aug_per_clip, CLIP_SAMPLES), dtype=np.int16)
    idx = 0
    for clip in clips:
        for _ in range(aug_per_clip):
            windows[idx] = _augment_to_window(clip, rng, align_end=align_end)
            idx += 1
    return af.embed_clips(windows, batch_size=128, ncpu=ncpu).astype(np.float32)


def _sample_real_negative_windows(
    features_2d: np.ndarray,
    num_windows: int,
    rng: np.random.Generator,
) -> np.ndarray:
    max_start = features_2d.shape[0] - EMBEDDING_FRAMES
    starts = rng.integers(0, max_start, size=num_windows)
    out = np.empty((num_windows, EMBEDDING_FRAMES, EMBEDDING_DIM), dtype=np.float32)
    for i, start in enumerate(starts):
        out[i] = features_2d[start : start + EMBEDDING_FRAMES]
    return out


def _evaluate_fp_per_hour(
    model: nn.Module,
    val_real_2d: np.ndarray,
    threshold: float = 0.5,
    cooldown_frames: int = 25,
) -> tuple[int, float, float]:
    model.eval()
    n_frames = val_real_2d.shape[0]
    n_windows = n_frames - EMBEDDING_FRAMES + 1
    # Each openWakeWord embedding frame steps by 80 ms.
    hours = (n_frames * 0.08) / 3600.0
    # Build strided view without copying.
    s0, s1 = val_real_2d.strides
    windows = np.lib.stride_tricks.as_strided(
        val_real_2d,
        shape=(n_windows, EMBEDDING_FRAMES, EMBEDDING_DIM),
        strides=(s0, s0, s1),
    )
    scores = np.empty(n_windows, dtype=np.float32)
    batch_size = 2048
    with torch.no_grad():
        for start in range(0, n_windows, batch_size):
            end = min(n_windows, start + batch_size)
            batch = torch.from_numpy(np.array(windows[start:end], copy=True))
            scores[start:end] = model(batch).squeeze(1).numpy()

    fp_count = 0
    last_trigger = -cooldown_frames
    for i, sc in enumerate(scores):
        if sc >= threshold and (i - last_trigger) >= cooldown_frames:
            fp_count += 1
            last_trigger = i
    fp_per_hour = fp_count / max(hours, 1e-6)
    return fp_count, hours, fp_per_hour


def _train_classifier(
    x_pos_train: np.ndarray,
    x_hard_neg_train: np.ndarray,
    x_real_neg_train: np.ndarray,
    x_pos_val: np.ndarray,
    x_hard_neg_val: np.ndarray,
    val_real_2d: np.ndarray,
    hidden_dim: int,
    steps: int,
    seed: int,
    neg_weight_max: float = 15.0,
) -> tuple[WakeWordClassifier, dict[str, float]]:
    _seed_everything(seed)
    model = WakeWordClassifier(hidden_dim=hidden_dim, dropout=0.25)
    optimizer = torch.optim.AdamW(model.parameters(), lr=1.5e-3, weight_decay=2e-4)
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(
        optimizer, T_max=steps, eta_min=5e-5
    )

    pos_t = torch.from_numpy(x_pos_train)
    hard_neg_t = torch.from_numpy(x_hard_neg_train)
    real_neg_t = torch.from_numpy(x_real_neg_train)
    pos_val_t = torch.from_numpy(x_pos_val)
    hard_neg_val_t = torch.from_numpy(x_hard_neg_val)

    n_pos = pos_t.shape[0]
    n_hard = hard_neg_t.shape[0]
    n_real = real_neg_t.shape[0]

    best_score = -1e9
    best_state: dict[str, torch.Tensor] | None = None
    best_metrics: dict[str, float] = {}

    b_pos = 64
    b_hard = 64
    b_real = 128

    for step in range(1, steps + 1):
        model.train()
        ip = torch.randint(0, n_pos, (b_pos,))
        ih = torch.randint(0, n_hard, (b_hard,))
        ir = torch.randint(0, n_real, (b_real,))

        xb = torch.cat([pos_t[ip], hard_neg_t[ih], real_neg_t[ir]], dim=0)
        yb = torch.cat(
            [
                torch.ones(b_pos, 1),
                torch.zeros(b_hard + b_real, 1),
            ],
            dim=0,
        )

        # Light feature-space Gaussian noise for regularization.
        xb = xb + torch.randn_like(xb) * 0.02

        preds = model(xb).clamp(1e-6, 1.0 - 1e-6)
        bce = -(yb * torch.log(preds) + (1.0 - yb) * torch.log(1.0 - preds))

        # Ramp negative weight so false positives are strongly penalized.
        neg_weight = 1.0 + max(1.0, neg_weight_max - 1.0) * (step / steps)
        weights = torch.ones_like(yb)
        neg_mask = yb < 0.5
        weights[neg_mask] = neg_weight
        # Extra penalty on confident false positives (hard-negative mining).
        hard_fp = neg_mask & (preds.detach() > 0.35)
        weights[hard_fp] = neg_weight * 2.5

        loss = (bce * weights).mean()
        optimizer.zero_grad()
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 2.0)
        optimizer.step()
        scheduler.step()

        if step % 500 == 0 or step == steps:
            model.eval()
            with torch.no_grad():
                val_pos_scores = model(pos_val_t).squeeze(1).numpy()
                val_hard_scores = model(hard_neg_val_t).squeeze(1).numpy()
            pos_recall = float(np.mean(val_pos_scores >= 0.5))
            hard_reject = float(np.mean(val_hard_scores < 0.5))
            fp_count, hours, fp_per_hour = _evaluate_fp_per_hour(
                model, val_real_2d, threshold=0.5
            )
            # Composite objective: high recall + high hard-negative rejection + low FP/hr.
            composite = pos_recall + 0.8 * hard_reject - 0.15 * fp_per_hour
            if composite > best_score:
                best_score = composite
                best_state = {
                    k: v.detach().cpu().clone() for k, v in model.state_dict().items()
                }
                best_metrics = {
                    "pos_recall": pos_recall,
                    "hard_reject": hard_reject,
                    "fp_count": float(fp_count),
                    "val_hours": hours,
                    "fp_per_hour": fp_per_hour,
                    "step": float(step),
                }

    if best_state is not None:
        model.load_state_dict(best_state)
    model.eval()
    return model, best_metrics


def _export_onnx(model: nn.Module, out_path: Path) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    dummy = torch.zeros((1, EMBEDDING_FRAMES, EMBEDDING_DIM), dtype=torch.float32)
    # Export with legacy TorchScript exporter so weights stay embedded in one .onnx file.
    torch.onnx.export(
        model,
        (dummy,),
        str(out_path),
        input_names=["input"],
        output_names=["output"],
        opset_version=17,
        do_constant_folding=True,
        dynamo=False,
    )
    onnx_model = onnx.load(str(out_path))
    onnx.checker.check_model(onnx_model)


def _verify_streaming_oww(
    onnx_path: Path,
    pos_clips: Sequence[np.ndarray],
    neg_clips: Sequence[np.ndarray],
    threshold: float = 0.5,
) -> tuple[float, float]:
    """Verify the exported ONNX file end-to-end through openWakeWord.Model."""
    params = inspect.signature(OpenWakeWordModel.__init__).parameters
    kwargs: dict[str, object] = {}
    if "wakeword_models" in params:
        kwargs["wakeword_models"] = [str(onnx_path)]
    else:
        kwargs["wakeword_model_paths"] = [str(onnx_path)]
    if "inference_framework" in params:
        kwargs["inference_framework"] = "onnx"
    oww = OpenWakeWordModel(**kwargs)
    frame_len = 1280  # 80 ms at 16 kHz
    silence_pad = np.zeros(SAMPLE_RATE, dtype=np.int16)

    def _max_score(audio_f32: np.ndarray) -> float:
        oww.reset()
        pcm = (np.clip(audio_f32, -0.99, 0.99) * 32767.0).astype(np.int16)
        stream = np.concatenate([silence_pad, pcm, silence_pad])
        best = 0.0
        for pos in range(0, stream.size - frame_len + 1, frame_len):
            scores = oww.predict(stream[pos : pos + frame_len])
            if scores:
                best = max(best, max(float(v) for v in scores.values()))
        return best

    pos_hits = sum(1 for c in pos_clips[:30] if _max_score(c) >= threshold)
    neg_rejects = sum(1 for c in neg_clips[:30] if _max_score(c) < threshold)
    pos_rate = pos_hits / max(1, min(30, len(pos_clips)))
    neg_rate = neg_rejects / max(1, min(30, len(neg_clips)))
    return pos_rate, neg_rate


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _build_custom_spec(phrase: str) -> WakeSpec:
    clean = " ".join(phrase.strip().split())
    slug = clean.lower().replace(" ", "_")
    title = " ".join(w.capitalize() for w in clean.split())
    return WakeSpec(
        slug=slug,
        phrase=clean.lower(),
        variants=(title, f"{title}!", f"{title}?"),
        confusables=tuple(
            spec.phrase
            for spec in DEFAULT_WAKE_SPECS.values()
            if spec.phrase != clean.lower()
        ),
    )


def main(argv: Iterable[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Train openWakeWord ONNX models for common assistant wake phrases."
    )
    parser.add_argument(
        "--models",
        nargs="+",
        default=["all"],
        help=f"Preset model slugs to train ({', '.join(DEFAULT_WAKE_SPECS)}), or 'all'.",
    )
    parser.add_argument(
        "--phrase",
        default="",
        help="Optional custom wake phrase to train (e.g. 'hey jarvis').",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("models/wake"),
        help="Directory to write exported .onnx models.",
    )
    parser.add_argument(
        "--cache-dir",
        type=Path,
        default=Path(".cache/wake_train"),
        help="Cache directory for Piper voices and negative feature datasets.",
    )
    parser.add_argument("--positive-clips", type=int, default=420)
    parser.add_argument("--hard-negative-clips", type=int, default=320)
    parser.add_argument("--real-neg-windows", type=int, default=40000)
    parser.add_argument("--steps", type=int, default=3500)
    parser.add_argument("--neg-weight-max", type=float, default=15.0)
    parser.add_argument("--hidden-dim", type=int, default=128)
    parser.add_argument("--ncpu", type=int, default=min(8, os.cpu_count() or 4))
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args(list(argv) if argv is not None else None)

    ort.set_default_logger_severity(3)
    _seed_everything(args.seed)

    specs: list[WakeSpec] = []
    if args.phrase.strip():
        specs.append(_build_custom_spec(args.phrase))
    else:
        requested = (
            list(DEFAULT_WAKE_SPECS.keys())
            if "all" in args.models
            else list(args.models)
        )
        for name in requested:
            if name not in DEFAULT_WAKE_SPECS:
                print(
                    f"[ERROR] Unknown preset '{name}'. Available: "
                    f"{', '.join(DEFAULT_WAKE_SPECS)}",
                    file=sys.stderr,
                )
                return 2
            specs.append(DEFAULT_WAKE_SPECS[name])

    print(
        f"[INFO] Downloading Piper voices and real-world negative features into {args.cache_dir}"
    )
    voice_paths, val_features_path = _download_assets(args.cache_dir)
    voices = _load_voices(voice_paths)
    train_speakers, val_speakers = _split_speakers(
        voices, val_fraction=0.15, seed=args.seed
    )
    print(
        f"[INFO] Loaded {len(voices)} multi-speaker Piper voices "
        f"({len(train_speakers)} train speakers, {len(val_speakers)} val speakers)"
    )

    real_features = np.load(str(val_features_path), mmap_mode="r")
    split_idx = int(real_features.shape[0] * 0.75)
    train_real_2d = np.array(real_features[:split_idx], dtype=np.float32)
    val_real_2d = np.array(real_features[split_idx:], dtype=np.float32)
    print(
        f"[INFO] Loaded real negative features: train={train_real_2d.shape[0]} frames, "
        f"val={val_real_2d.shape[0]} frames ({val_real_2d.shape[0] * 0.08 / 3600:.2f} hr)"
    )

    rng = np.random.default_rng(args.seed)
    af = AudioFeatures(ncpu=args.ncpu)

    # Pre-synthesize shared conversational negatives once and reuse across models.
    print("[INFO] Synthesizing shared conversational negative clips")
    shared_train_clips = _synthesize_clips(
        voices, train_speakers, SHARED_NEGATIVES, count=240, rng=rng
    )
    shared_val_clips = _synthesize_clips(
        voices, val_speakers, SHARED_NEGATIVES, count=60, rng=rng
    )
    x_shared_neg_train = _embed_augmented(
        af, shared_train_clips, aug_per_clip=2, align_end=False, rng=rng, ncpu=args.ncpu
    )
    x_shared_neg_val = _embed_augmented(
        af, shared_val_clips, aug_per_clip=1, align_end=False, rng=rng, ncpu=args.ncpu
    )

    x_real_neg_train = _sample_real_negative_windows(
        train_real_2d, args.real_neg_windows, rng
    )

    all_other_phrases = {s.slug: s.phrase for s in DEFAULT_WAKE_SPECS.values()}
    passed: list[str] = []
    failed: list[str] = []

    for idx, spec in enumerate(specs, 1):
        t0 = time.monotonic()
        print(
            f"[INFO] Training [{idx}/{len(specs)}] {spec.slug} (phrase: '{spec.phrase}')"
        )
        other_wake_phrases = tuple(
            p for k, p in all_other_phrases.items() if k != spec.slug
        )
        hard_neg_phrases = spec.confusables + other_wake_phrases

        n_pos_train = int(args.positive_clips * 0.85)
        n_pos_val = max(40, args.positive_clips - n_pos_train)
        n_neg_train = int(args.hard_negative_clips * 0.85)
        n_neg_val = max(40, args.hard_negative_clips - n_neg_train)

        pos_train_clips = _synthesize_clips(
            voices, train_speakers, spec.variants, count=n_pos_train, rng=rng
        )
        pos_val_clips = _synthesize_clips(
            voices, val_speakers, spec.variants, count=n_pos_val, rng=rng
        )
        hard_train_clips = _synthesize_clips(
            voices, train_speakers, hard_neg_phrases, count=n_neg_train, rng=rng
        )
        hard_val_clips = _synthesize_clips(
            voices, val_speakers, hard_neg_phrases, count=n_neg_val, rng=rng
        )

        x_pos_train = _embed_augmented(
            af, pos_train_clips, aug_per_clip=4, align_end=True, rng=rng, ncpu=args.ncpu
        )
        x_pos_val = _embed_augmented(
            af, pos_val_clips, aug_per_clip=2, align_end=True, rng=rng, ncpu=args.ncpu
        )
        x_hard_train = np.concatenate(
            [
                _embed_augmented(
                    af,
                    hard_train_clips,
                    aug_per_clip=3,
                    align_end=True,
                    rng=rng,
                    ncpu=args.ncpu,
                ),
                x_shared_neg_train,
            ],
            axis=0,
        )
        x_hard_val = np.concatenate(
            [
                _embed_augmented(
                    af,
                    hard_val_clips,
                    aug_per_clip=2,
                    align_end=True,
                    rng=rng,
                    ncpu=args.ncpu,
                ),
                x_shared_neg_val,
            ],
            axis=0,
        )

        model, metrics = _train_classifier(
            x_pos_train=x_pos_train,
            x_hard_neg_train=x_hard_train,
            x_real_neg_train=x_real_neg_train,
            x_pos_val=x_pos_val,
            x_hard_neg_val=x_hard_val,
            val_real_2d=val_real_2d,
            hidden_dim=args.hidden_dim,
            steps=args.steps,
            seed=args.seed + idx,
            neg_weight_max=args.neg_weight_max,
        )

        out_path = args.output_dir / f"{spec.slug}.onnx"
        _export_onnx(model, out_path)
        stream_pos, stream_neg = _verify_streaming_oww(
            out_path, pos_val_clips, hard_val_clips + shared_val_clips
        )
        elapsed = time.monotonic() - t0
        size_kb = out_path.stat().st_size / 1024.0

        status = (
            "[PASS]"
            if metrics["pos_recall"] >= 0.80
            and metrics["fp_per_hour"] <= 3.0
            and stream_pos >= 0.75
            and stream_neg >= 0.85
            else "[WARN]"
        )
        print(
            f"{status} {spec.slug}.onnx ({size_kb:.1f} KB, {elapsed:.1f}s) | "
            f"val_recall={metrics['pos_recall']:.3f}, "
            f"hard_neg_reject={metrics['hard_reject']:.3f}, "
            f"real_fp_hr={metrics['fp_per_hour']:.2f} "
            f"({int(metrics['fp_count'])}/{metrics['val_hours']:.2f}h) | "
            f"oww_stream_pos={stream_pos:.2f}, oww_stream_neg={stream_neg:.2f} | "
            f"sha256={_sha256(out_path)[:12]}"
        )
        if status == "[PASS]":
            passed.append(spec.slug)
        else:
            failed.append(spec.slug)

    print(
        f"[INFO] Finished training {len(specs)} models. Passed: {len(passed)}, Warn: {len(failed)}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
