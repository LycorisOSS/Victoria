#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""
End-to-end pipeline latency and throughput benchmark for Victoria Smart Assistant.
Measures latency breakdown across DB cache, intent parsing, hooks, and synthesis.
"""

import os
import sys
import tempfile
import time

# Ensure brain module is importable
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "brain"))

from victoria_brain.db import AssistantDB
from victoria_brain.engine import AssistantEngine
from victoria_brain.llm import MultiProviderRouter, OllamaProvider
from victoria_brain.smarthome import SmartHomeManager, UnconfiguredSmartHomeClient
from victoria_brain.speech import create_stt_engine, create_tts_engine
from victoria_brain.spotify import UnconfiguredSpotifyClient


def run_benchmark():
    with tempfile.TemporaryDirectory() as tmp_dir:
        db_path = os.path.join(tmp_dir, "bench.db")
        db = AssistantDB(db_path)
        sh_client = UnconfiguredSmartHomeClient()
        sh_manager = SmartHomeManager(client=sh_client, db=db)
        sp_client = UnconfiguredSpotifyClient()
        stt = create_stt_engine()
        tts = create_tts_engine()

        router = MultiProviderRouter([OllamaProvider()])
        engine = AssistantEngine(
            db=db,
            router=router,
            smarthome_manager=sh_manager,
            spotify_client=sp_client,
        )

        test_queries = [
            ("Time Query (VI)", "Mấy giờ rồi"),
            ("Time Query (EN)", "What time is it?"),
            ("Smart Home Actuation (VI)", "Bật đèn phòng khách"),
            ("Smart Home Actuation (EN)", "Turn off living room light"),
            ("Smart Home Sensor (VI)", "Nhiệt độ hiện tại là bao nhiêu"),
            ("Spotify Playback (VI)", "Phát nhạc lofi"),
            ("Spotify Control (EN)", "Skip to next song"),
            ("Offline Knowledge (VI)", "Bạn là ai"),
            ("Offline Knowledge (EN)", "Who made you"),
            ("Cache Hit Test", "Mấy giờ rồi"),
        ]

        # Warmup
        for _, q in test_queries:
            engine.process_query(q)

        total_tests = len(test_queries)
        print(f"[INFO] Benchmarking pipeline latency across {total_tests} queries...")

        passes = []
        failures = []
        latencies = []

        for idx, (label, q) in enumerate(test_queries, 1):
            print(f"[INFO] Benchmarking query [{idx}/{total_tests}]: {label}")
            try:
                start = time.perf_counter()
                res = engine.process_query(q)
                elapsed_ms = (time.perf_counter() - start) * 1000.0
                latencies.append(elapsed_ms)
                passes.append(f"{label} ({elapsed_ms:.2f}ms, source: {res.source})")
            except Exception as e:
                failures.append(f"{label}: {e}")

        # Benchmark speech synthesis components
        stt_start = time.perf_counter()
        stt.transcribe_bytes(b"\x00" * 32000)
        stt_ms = (time.perf_counter() - stt_start) * 1000.0

        tts_start = time.perf_counter()
        tts.synthesize_to_bytes("Đã bật đèn phòng khách thành công.")
        tts_ms = (time.perf_counter() - tts_start) * 1000.0

        avg_hook_latency = sum(latencies) / len(latencies) if latencies else 0.0
        total_latency = avg_hook_latency + stt_ms + tts_ms

        print("\nTest passes are:")
        for p in passes:
            print(f"- {p}")

        if failures:
            print("\nFailed tests:")
            for f in failures:
                print(f"- {f}")

        print(
            f"\n[INFO] Latency summary: hook={avg_hook_latency:.2f}ms, "
            f"stt={stt_ms:.2f}ms, tts={tts_ms:.2f}ms, total=~{total_latency:.2f}ms"
        )


if __name__ == "__main__":
    run_benchmark()
