# TTS and speaker test

TTS and speaker test lets a user trigger a spoken greeting from Sound or Setup settings, synthesize audio immediately through the priority TTS worker, and play it through `victoria-daemon`.

## Sub-features

- `speak-test-greeting` synthesizes the localized welcome greeting for the requested or configured user name.
- `speak-test-priority` executes immediately even when other IPC work is active.
- `test-tone` plays the daemon synthesized two-note tone and reports `test_tone_result`.

## How to get to it (user POV)

- Press `Test speaker` in the Sound settings page or Setup wizard in the GUI.
- Press `Test tone` in the Sound settings page.

## Driving it with verify_victoria

Preconditions:

- `verify_victoria.py doctor --run-id "$RUN_ID"` exits `0`.
- `espeak-ng` (or a configured Piper voice) is installed on the host.

- **Trigger speaker test.** Request a spoken greeting for `"Alex"`. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"speak_test","name":"Alex","language":"en"}' --expect playback_done --timeout 10 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/tts-and-speaker-test" --artifact-name speak_test`. Output shows `speak_test` forwarded and `playback_done` received within timeout.
- **Trigger test tone.** Request the daemon tone. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"play_test_tone"}' --expect test_tone_result --timeout 8 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/tts-and-speaker-test" --artifact-name test_tone`. Output contains `test_tone_result`.

## Gotchas

- On headless containers with no ALSA output device, `aplay` exits non-zero quickly (`test_tone_result` has `"success": false`, while `playback_done` still fires). Check `daemon.log` if audio output is expected on hardware.
- If `espeak-ng` and Piper are both absent, `speak_test` logs an error and no `playback_done` event is emitted.
