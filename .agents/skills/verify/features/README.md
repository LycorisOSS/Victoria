# Victoria verification map

This directory is the maintained source for verifying the user-facing behavior of Victoria. Read this index before driving the stack, then follow the matching feature file.

## Baseline preconditions

- Build the daemon binary (`cargo build --manifest-path daemon/Cargo.toml`).
- Launch an isolated stack with `python3 .agents/skills/verify/scripts/verify_victoria.py launch --run-id "$RUN_ID"`.
- Run `python3 .agents/skills/verify/scripts/verify_victoria.py doctor --run-id "$RUN_ID"` and confirm `daemon_ready` + `pong` succeed.
- Never drive a user session (`victoria.dev.toml` or port `48123` unless started by this run).

## Driving conventions

- Start every recipe from the baseline state unless its preconditions say otherwise.
- Drive the stack through `verify_victoria.py ipc` (real TCP JSONL IPC) and `verify_victoria.py portal-check` (real HTTP).
- Treat every command as literal. Keep JSON payloads and event names unchanged.
- Do not remove `/tmp/victoria-verify-evidence-$RUN_ID` during cleanup.

## Proof and skip reporting

- Capture the sent request and received IPC events (`ipc_transcript.json`), not only exit codes.
- Mutation proofs must include a read-only second view (`verify_victoria.py db-dump` or `victoria.toml`).
- Count `auth_error`, `utterance_rejected`, non-200 HTTP responses, and timeouts as failures.
- Record the feature ID and entry point with every artifact.
- Report an unreachable path (for example, `victoria_gui` when `flutter` is absent) with the unmet precondition; do not claim it passed through a headless path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order.

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify_victoria` starts with `Preconditions:` and uses labeled bullets pairing each user action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [Voice and text query](./voice-and-text-query.md) covers local query routing, assistant replies, and SQLite history persistence.
- [TTS and speaker test](./tts-and-speaker-test.md) covers high-priority speaker greeting synthesis (`speak_test`) and audio playback completion.
- [Timers and alarms](./timers-and-alarms.md) covers timer creation, listing, pause/cancel commands, and SQLite persistence.
- [Setup portal and config](./setup-portal-and-config.md) covers live `config_update` persistence and SetupPortal HTTP availability.
