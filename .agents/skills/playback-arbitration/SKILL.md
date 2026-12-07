---
name: playback-arbitration
description: Formally check Daqiao audio playback preemption, generation tracking, and Spotify pause/resume state transitions. Use when editing playback_task/playback_gen/is_playing in daemon/src/server.rs or wake/TTS/Spotify pause/resume in brain/daqiao_brain/client.py.
---

# Playback arbitration model check

Exhaustively checks all reachable interleavings of `PlayAudio`, `PlayTestTone`, `StopAudio`, task completion, wake detection, wake capture timeout, and `playback_done` handling.

## Coverage record

- **Covered code:**
  - `daemon/src/server.rs`: `BrainCommand::PlayAudio`, `BrainCommand::PlayTestTone`, `BrainCommand::StopAudio`, `playback_gen`, `playback_task`, `is_playing`, and `DaemonEvent::PlaybackDone`.
  - `brain/daqiao_brain/client.py`: `_on_wake_word`, `_pause_spotify_for_assistant`, `_resume_spotify_after_assistant`, `audio_frame` (`_wake_pending` timeout), `playback_done`, and `utterance_audio`.
- **Last confirmed in sync at commit:** `956fcd5`
- **Action for future agents:** Check `git log 956fcd5..HEAD -- daemon/src/server.rs brain/daqiao_brain/client.py` first. If any covered function changed, update `check_model.py` to match the new code before moving the sync commit forward.

## Tool choice and bounds

- **Tool:** Python 3 stdlib BFS explicit-state model checker (`check_model.py`), chosen because it needs zero external packages and runs identically locally and in GitHub Actions.
- **Bounds:** `MAX_GEN = 4` playback generations, single active `playback_task` slot, and abstracted single-flag Spotify state (`spotify_playing`). Real `aplay` OS process timing and multi-thread `ThreadPoolExecutor` scheduling inside Python are abstracted as atomic state transitions.

## Properties checked

1. **`InvSingleAplay`:** At most one `aplay` process is active at any time.
2. **`InvIsPlayingConsistent`:** `is_playing` is `True` only when the current `playback_gen` is actively running.
3. **`InvSpotifyResumesWhenDone`:** If Daqiao paused Spotify for wake or TTS, Spotify is never left paused once wake capture, followup, and playback finish without a user Spotify command.

## How to run

```bash
python3 .agents/skills/playback-arbitration/check_model.py
```

Exit code `0` means all invariants held across every reachable state within bounds. Exit code `1` prints the invariant name and the shortest step-by-step counterexample in code terms.

## Telling a real bug from modeling drift

- Open the file and line named by the counterexample step in `daemon/src/server.rs` or `brain/daqiao_brain/client.py`.
- If the real code performs that exact transition, it is a real bug; report the counterexample steps without weakening the invariant.
- If the real code forbids that transition (for example, after a fix), update `step()` in `check_model.py` and update the sync commit above.
