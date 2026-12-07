#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Bounded explicit-state model checker for Daqiao playback arbitration."""

from __future__ import annotations

import sys
from collections import deque
from dataclasses import dataclass

MAX_GEN = 4


@dataclass(frozen=True)
class State:
    playback_gen: int
    is_playing: bool
    active_aplay_gens: tuple[int, ...]
    pending_playback_done: int
    wake_pending: bool
    followup_active: bool
    spotify_playing: bool
    spotify_paused_for_assistant: bool
    suppress_spotify_resume: bool


def initial_states() -> list[State]:
    return [
        State(
            playback_gen=0,
            is_playing=False,
            active_aplay_gens=(),
            pending_playback_done=0,
            wake_pending=False,
            followup_active=False,
            spotify_playing=sp,
            spotify_paused_for_assistant=False,
            suppress_spotify_resume=False,
        )
        for sp in (False, True)
    ]


def step(s: State) -> list[tuple[str, State]]:
    transitions: list[tuple[str, State]] = []

    # 1. daemon/src/server.rs: PlayAudio (preempts active task, bumps playback_gen)
    if s.playback_gen < MAX_GEN:
        next_gen = s.playback_gen + 1
        # playback_task.lock().await aborts and awaits prior handle (kill_on_drop)
        # before spawning next_gen
        transitions.append(
            (
                f"PlayAudio(gen={next_gen})",
                State(
                    playback_gen=next_gen,
                    is_playing=True,
                    active_aplay_gens=(next_gen,),
                    pending_playback_done=s.pending_playback_done,
                    wake_pending=s.wake_pending,
                    followup_active=s.followup_active,
                    spotify_playing=False if s.spotify_playing else s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant
                    or s.spotify_playing,
                    suppress_spotify_resume=False
                    if s.spotify_playing
                    else s.suppress_spotify_resume,
                ),
            )
        )

    # 2. daemon/src/server.rs: PlayTestTone (preempts active task, bumps playback_gen)
    if s.playback_gen < MAX_GEN:
        next_gen = s.playback_gen + 1
        transitions.append(
            (
                f"PlayTestTone(gen={next_gen})",
                State(
                    playback_gen=next_gen,
                    is_playing=True,
                    active_aplay_gens=(next_gen,),
                    pending_playback_done=s.pending_playback_done,
                    wake_pending=s.wake_pending,
                    followup_active=s.followup_active,
                    spotify_playing=s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant,
                    suppress_spotify_resume=s.suppress_spotify_resume,
                ),
            )
        )

    # 3. daemon/src/server.rs: StopAudio (aborts+awaits task, bumps gen, emits PlaybackDone)
    if s.playback_gen < MAX_GEN and (s.is_playing or s.active_aplay_gens):
        next_gen = s.playback_gen + 1
        transitions.append(
            (
                f"StopAudio(gen={next_gen})",
                State(
                    playback_gen=next_gen,
                    is_playing=False,
                    active_aplay_gens=(),
                    pending_playback_done=s.pending_playback_done + 1,
                    wake_pending=s.wake_pending,
                    followup_active=s.followup_active,
                    spotify_playing=s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant,
                    suppress_spotify_resume=s.suppress_spotify_resume,
                ),
            )
        )

    # 4. Active aplay task finishes normally
    for g in s.active_aplay_gens:
        new_active = tuple(x for x in s.active_aplay_gens if x != g)
        if g == s.playback_gen:
            transitions.append(
                (
                    f"TaskFinish(gen={g}, current)",
                    State(
                        playback_gen=s.playback_gen,
                        is_playing=False,
                        active_aplay_gens=new_active,
                        pending_playback_done=s.pending_playback_done + 1,
                        wake_pending=s.wake_pending,
                        followup_active=s.followup_active,
                        spotify_playing=s.spotify_playing,
                        spotify_paused_for_assistant=s.spotify_paused_for_assistant,
                        suppress_spotify_resume=s.suppress_spotify_resume,
                    ),
                )
            )
        else:
            transitions.append(
                (
                    f"TaskFinish(gen={g}, stale_ignored)",
                    State(
                        playback_gen=s.playback_gen,
                        is_playing=s.is_playing,
                        active_aplay_gens=new_active,
                        pending_playback_done=s.pending_playback_done,
                        wake_pending=s.wake_pending,
                        followup_active=s.followup_active,
                        spotify_playing=s.spotify_playing,
                        spotify_paused_for_assistant=s.spotify_paused_for_assistant,
                        suppress_spotify_resume=s.suppress_spotify_resume,
                    ),
                )
            )

    # 5. brain/daqiao_brain/client.py: _on_wake_word
    if not s.wake_pending:
        transitions.append(
            (
                "WakeWordDetected",
                State(
                    playback_gen=s.playback_gen,
                    is_playing=s.is_playing,
                    active_aplay_gens=s.active_aplay_gens,
                    pending_playback_done=s.pending_playback_done,
                    wake_pending=True,
                    followup_active=s.followup_active,
                    spotify_playing=False if s.spotify_playing else s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant
                    or s.spotify_playing,
                    suppress_spotify_resume=False
                    if s.spotify_playing
                    else s.suppress_spotify_resume,
                ),
            )
        )

    # 6. brain/daqiao_brain/client.py: wake_pending timeout (>15s in audio_frame)
    if s.wake_pending:
        can_resume = (
            not s.followup_active
            and not s.is_playing
            and s.pending_playback_done == 0
            and s.spotify_paused_for_assistant
            and not s.suppress_spotify_resume
        )
        transitions.append(
            (
                "WakeCaptureTimeout",
                State(
                    playback_gen=s.playback_gen,
                    is_playing=s.is_playing,
                    active_aplay_gens=s.active_aplay_gens,
                    pending_playback_done=s.pending_playback_done,
                    wake_pending=False,
                    followup_active=s.followup_active,
                    spotify_playing=True if can_resume else s.spotify_playing,
                    spotify_paused_for_assistant=False
                    if (
                        not s.followup_active
                        and not s.is_playing
                        and s.pending_playback_done == 0
                    )
                    else s.spotify_paused_for_assistant,
                    suppress_spotify_resume=False
                    if (
                        not s.followup_active
                        and not s.is_playing
                        and s.pending_playback_done == 0
                    )
                    else s.suppress_spotify_resume,
                ),
            )
        )

    # 7. brain/daqiao_brain/client.py: playback_done handled
    if s.pending_playback_done > 0:
        can_resume = (
            not s.wake_pending
            and not s.followup_active
            and s.spotify_paused_for_assistant
            and not s.suppress_spotify_resume
        )
        transitions.append(
            (
                "HandlePlaybackDone",
                State(
                    playback_gen=s.playback_gen,
                    is_playing=s.is_playing,
                    active_aplay_gens=s.active_aplay_gens,
                    pending_playback_done=s.pending_playback_done - 1,
                    wake_pending=s.wake_pending,
                    followup_active=s.followup_active,
                    spotify_playing=True if can_resume else s.spotify_playing,
                    spotify_paused_for_assistant=False
                    if (not s.wake_pending and not s.followup_active)
                    else s.spotify_paused_for_assistant,
                    suppress_spotify_resume=False
                    if (not s.wake_pending and not s.followup_active)
                    else s.suppress_spotify_resume,
                ),
            )
        )

    return transitions


def check_invariants(s: State) -> str | None:
    if len(s.active_aplay_gens) > 1:
        return f"InvSingleAplay violated: active_aplay_gens={s.active_aplay_gens}"
    if s.is_playing and s.playback_gen not in s.active_aplay_gens:
        return (
            f"InvIsPlayingConsistent violated: is_playing=True "
            f"but playback_gen={s.playback_gen} not in {s.active_aplay_gens}"
        )
    if (
        not s.wake_pending
        and not s.followup_active
        and not s.is_playing
        and s.pending_playback_done == 0
        and s.spotify_paused_for_assistant
        and not s.suppress_spotify_resume
    ):
        return (
            "InvSpotifyResumesWhenDone violated: assistant idle with "
            "spotify_paused_for_assistant=True"
        )
    return None


def main() -> int:
    visited: set[State] = set()
    queue: deque[tuple[State, list[tuple[str, State]]]] = deque()
    for init in initial_states():
        visited.add(init)
        queue.append((init, [("INIT", init)]))

    violations: list[tuple[str, list[tuple[str, State]]]] = []
    while queue:
        cur, path = queue.popleft()
        err = check_invariants(cur)
        if err:
            violations.append((err, path))
            break
        for action, nxt in step(cur):
            if nxt not in visited:
                visited.add(nxt)
                queue.append((nxt, path + [(action, nxt)]))

    if violations:
        err, path = violations[0]
        print(f"[FAIL] {err} (explored {len(visited)} states)")
        for idx, (action, st) in enumerate(path):
            print(f"  step {idx}: {action} -> {st}")
        return 1

    print(f"[PASS] All playback arbitration invariants hold ({len(visited)} states)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
