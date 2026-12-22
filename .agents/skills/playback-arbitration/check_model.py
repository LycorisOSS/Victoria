#!/usr/bin/env python3
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

"""Bounded explicit-state model checker for Victoria playback arbitration."""

from __future__ import annotations

import sys
from collections import deque
from dataclasses import dataclass, replace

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
    reply_pending: bool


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
            reply_pending=False,
        )
        for sp in (False, True)
    ]


def step(s: State) -> list[tuple[str, State]]:
    transitions: list[tuple[str, State]] = []

    # 1. brain/victoria_brain/client.py: _enqueue_tts reply reaching
    # daemon/src/server.rs PlayAudio. The daemon aborts and awaits the prior
    # task (kill_on_drop) before spawning, and _synthesize_and_play pauses
    # Spotify first.
    if s.reply_pending and s.playback_gen < MAX_GEN:
        next_gen = s.playback_gen + 1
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
                    reply_pending=False,
                ),
            )
        )

    # 2. daemon/src/server.rs: PlayTestTone (preempts active task, bumps gen)
    if s.playback_gen < MAX_GEN:
        next_gen = s.playback_gen + 1
        transitions.append(
            (
                f"PlayTestTone(gen={next_gen})",
                replace(
                    s,
                    playback_gen=next_gen,
                    is_playing=True,
                    active_aplay_gens=(next_gen,),
                ),
            )
        )

    # 3. daemon/src/server.rs: StopAudio (aborts+awaits task, bumps gen, emits
    # PlaybackDone)
    if s.playback_gen < MAX_GEN and (s.is_playing or s.active_aplay_gens):
        next_gen = s.playback_gen + 1
        transitions.append(
            (
                f"StopAudio(gen={next_gen})",
                replace(
                    s,
                    playback_gen=next_gen,
                    is_playing=False,
                    active_aplay_gens=(),
                    pending_playback_done=s.pending_playback_done + 1,
                ),
            )
        )

    # 4. Active aplay task finishes normally; only the current generation emits
    # PlaybackDone.
    for g in s.active_aplay_gens:
        new_active = tuple(x for x in s.active_aplay_gens if x != g)
        if g == s.playback_gen:
            transitions.append(
                (
                    f"TaskFinish(gen={g}, current)",
                    replace(
                        s,
                        is_playing=False,
                        active_aplay_gens=new_active,
                        pending_playback_done=s.pending_playback_done + 1,
                    ),
                )
            )
        else:
            transitions.append(
                (
                    f"TaskFinish(gen={g}, stale_ignored)",
                    replace(s, active_aplay_gens=new_active),
                )
            )

    # 5. brain/victoria_brain/client.py: _on_wake_word
    if not s.wake_pending:
        transitions.append(
            (
                "WakeWordDetected",
                replace(
                    s,
                    wake_pending=True,
                    spotify_playing=False if s.spotify_playing else s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant
                    or s.spotify_playing,
                    suppress_spotify_resume=False
                    if s.spotify_playing
                    else s.suppress_spotify_resume,
                ),
            )
        )

    # 6. brain/victoria_brain/client.py: wake_pending timeout (>15s in audio_frame)
    if s.wake_pending:
        can_resume = (
            not s.followup_active
            and not s.is_playing
            and s.pending_playback_done == 0
            and s.spotify_paused_for_assistant
            and not s.suppress_spotify_resume
        )
        idle = (
            not s.followup_active and not s.is_playing and s.pending_playback_done == 0
        )
        transitions.append(
            (
                "WakeCaptureTimeout",
                replace(
                    s,
                    wake_pending=False,
                    spotify_playing=True if can_resume else s.spotify_playing,
                    spotify_paused_for_assistant=False
                    if idle
                    else s.spotify_paused_for_assistant,
                    suppress_spotify_resume=False
                    if idle
                    else s.suppress_spotify_resume,
                ),
            )
        )

    # 7. brain/victoria_brain/client.py: playback_done handled
    if s.pending_playback_done > 0:
        can_resume = (
            not s.wake_pending
            and not s.followup_active
            and s.spotify_paused_for_assistant
            and not s.suppress_spotify_resume
        )
        idle = not s.wake_pending and not s.followup_active
        transitions.append(
            (
                "HandlePlaybackDone",
                replace(
                    s,
                    pending_playback_done=s.pending_playback_done - 1,
                    spotify_playing=True if can_resume else s.spotify_playing,
                    spotify_paused_for_assistant=False
                    if idle
                    else s.spotify_paused_for_assistant,
                    suppress_spotify_resume=False
                    if idle
                    else s.suppress_spotify_resume,
                ),
            )
        )

    # 8. brain/victoria_brain/client.py: utterance_audio, final chunk transcribed
    # during wake capture. `wake_triggered` was read from `_wake_pending`, so
    # _handle_voice_query pauses Spotify and queues a spoken reply.
    if s.wake_pending:
        transitions.append(
            (
                "UtteranceTranscribed",
                replace(
                    s,
                    wake_pending=False,
                    spotify_playing=False if s.spotify_playing else s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant
                    or s.spotify_playing,
                    reply_pending=True,
                ),
            )
        )

    # 8b. brain/victoria_brain/client.py: _handle_voice_query when the wake phrase
    # was said alone. It pauses Spotify, speaks a "Listening." ack, and opens a
    # 10 s follow-up window instead of replying to a command.
    if s.wake_pending and not s.followup_active:
        transitions.append(
            (
                "WakePromptFollowup",
                replace(
                    s,
                    wake_pending=False,
                    followup_active=True,
                    spotify_playing=False if s.spotify_playing else s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant
                    or s.spotify_playing,
                    reply_pending=True,
                ),
            )
        )

    # 9. brain/victoria_brain/client.py: the follow-up window expires with no
    # command, and the scheduled resume runs.
    if s.followup_active:
        transitions.append(
            (
                "FollowupExpires",
                replace(
                    s,
                    followup_active=False,
                    spotify_playing=(
                        True
                        if s.spotify_paused_for_assistant
                        and not s.suppress_spotify_resume
                        else s.spotify_playing
                    ),
                    spotify_paused_for_assistant=False,
                    suppress_spotify_resume=False,
                ),
            )
        )

    # 10. brain/victoria_brain/client.py: a command arrives inside the follow-up
    # window; it counts as wake-triggered, so Spotify stays paused for the reply.
    if s.followup_active:
        transitions.append(
            (
                "FollowupCommand",
                replace(
                    s,
                    followup_active=False,
                    spotify_playing=False if s.spotify_playing else s.spotify_playing,
                    spotify_paused_for_assistant=s.spotify_paused_for_assistant
                    or s.spotify_playing,
                    reply_pending=True,
                ),
            )
        )

    # 11. brain/victoria_brain/client.py: utterance_audio, final chunk transcribed
    # without a wake trigger (energy trigger or follow-up). No Spotify pause,
    # but a reply is queued.
    if not s.wake_pending and not s.followup_active:
        transitions.append(
            ("UtteranceTranscribedNoWake", replace(s, reply_pending=True))
        )

    # 12. brain/victoria_brain/client.py: _process_and_reply for a Spotify-backed
    # answer (source == "spotify" or metadata has "playback") keeps the assistant
    # from resuming Spotify, because the user asked for music.
    if s.reply_pending:
        transitions.append(
            (
                "SpotifyAnswerReply",
                replace(s, suppress_spotify_resume=True),
            )
        )

    # 13. brain/victoria_brain/client.py: utterance_audio, final chunk with no
    # speech. _wake_pending is cleared so capture is not gated for 15 s, and the
    # rejection resumes Spotify.
    if s.wake_pending:
        transitions.append(
            (
                "UtteranceRejected",
                replace(
                    s,
                    wake_pending=False,
                    spotify_playing=(
                        True
                        if s.spotify_paused_for_assistant
                        and not s.suppress_spotify_resume
                        else s.spotify_playing
                    ),
                    spotify_paused_for_assistant=False,
                    suppress_spotify_resume=False,
                ),
            )
        )

    # 14. brain/victoria_brain/client.py: utterance_audio rejected without a wake
    # trigger; this branch calls _resume_spotify_after_assistant directly.
    if not s.wake_pending:
        transitions.append(
            (
                "UtteranceRejectedNoWake",
                replace(
                    s,
                    spotify_playing=(
                        True
                        if s.spotify_paused_for_assistant
                        and not s.suppress_spotify_resume
                        else s.spotify_playing
                    ),
                    spotify_paused_for_assistant=False,
                    suppress_spotify_resume=False,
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
        and not s.reply_pending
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
