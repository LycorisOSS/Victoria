---
name: verify
description: Drive and verify the real Daqiao smart assistant stack (daqiao-daemon + daqiao-brain + SetupPortal HTTP) in an isolated instance, capture IPC/DB/HTTP proof artifacts, and clean up. Use when proving end-to-end assistant behavior after changes.
---

# Verify Daqiao

Drives the real `daqiao-daemon` (Rust TCP JSONL IPC) and `daqiao-brain` (Python assistant runtime + SQLite + SetupPortal HTTP) in an isolated temporary directory and port, captures IPC transcripts and SQLite/config side effects as proof, and tears down only the processes it started.

Note on GUI: The Flutter GUI (`gui/`) connects to the same `daqiao-daemon` TCP IPC socket. When `flutter` is not installed on the host, this skill verifies the full daemon, brain, and HTTP SetupPortal path; GUI rendering remains unverified until run with `scripts/dev_pc.sh` or on a Pi.

## Isolation

Two verification runs can run side by side without interfering:
- Each run uses its own `RUN_ID`, temporary workspace `/tmp/daqiao-verify-$RUN_ID`, isolated `daqiao.toml`, isolated `daqiao.db`, unique `auth_token`, and dynamically allocated TCP port.
- Never drive a running user session (`daqiao.dev.toml` or port `48123` unless launched by this run).

## Launch

Build `daqiao-daemon` if needed, then launch an isolated `daqiao-daemon` + `daqiao-brain` pair:

```bash
cargo build --manifest-path daemon/Cargo.toml
python3 .agents/skills/verify/scripts/verify_daqiao.py launch --run-id "$RUN_ID"
```

Ready criteria enforced by `launch`:
- `daqiao-daemon` binds `127.0.0.1:<port>` and sends `{"type":"daemon_ready",...}` upon connection.
- `daqiao-brain` connects and responds to a `get_timers` -> `timer_update` round-trip (proving both daemon IPC and Python brain DB/engine initialization completed).
- State is written to `/tmp/daqiao-verify-$RUN_ID/state.json`.

## Doctor

Run a read-only health check against the launched instance before driving features:

```bash
python3 .agents/skills/verify/scripts/verify_daqiao.py doctor --run-id "$RUN_ID"
```

Checks:
- Both `daemon_pid` and `brain_pid` from `state.json` are alive.
- Authenticated TCP IPC handshake succeeds (`daemon_ready` received).
- `ping` returns `pong` within 2 seconds.
- `daqiao.toml` and `daqiao.db` exist inside `/tmp/daqiao-verify-$RUN_ID`.

## Drive

Read [features/README.md](./features/README.md) first, then follow the matching feature file in `.agents/skills/verify/features/`.

Common driver commands:
```bash
# Send an IPC command and collect matching events
python3 .agents/skills/verify/scripts/verify_daqiao.py ipc \
  --run-id "$RUN_ID" \
  --send '{"type":"text_query","text":"What time is it?"}' \
  --expect assistant_response \
  --timeout 10 \
  --evidence-dir "/tmp/daqiao-verify-evidence-$RUN_ID/voice-query"

# Inspect SQLite tables as a read-only second view
python3 .agents/skills/verify/scripts/verify_daqiao.py db-dump \
  --run-id "$RUN_ID" \
  --evidence-dir "/tmp/daqiao-verify-evidence-$RUN_ID/voice-query"
```

## Evidence

- Store proof artifacts outside `/tmp/daqiao-verify-$RUN_ID` (for example `/tmp/daqiao-verify-evidence-$RUN_ID/<feature>/`) so cleanup never deletes them.
- Proof standards:
  - Exercise the real IPC JSONL command or SetupPortal HTTP endpoint, not internal Python/Rust unit helpers.
  - Capture the sent request, all received IPC events (or HTTP status + body), and a read-only second view (`db-dump` or `daqiao.toml` contents) for mutations.
  - Count errors (`auth_error`, `utterance_rejected`, non-200 HTTP, timeouts). Any unexpected error fails the verification step.

## Cleanup

Always tear down after a run (even on failure):

```bash
python3 .agents/skills/verify/scripts/verify_daqiao.py cleanup --run-id "$RUN_ID"
```

Cleanup sends `SIGTERM` (then `SIGKILL` if needed) ONLY to `daemon_pid` and `brain_pid` recorded in `/tmp/daqiao-verify-$RUN_ID/state.json`, removes `/tmp/daqiao-verify-$RUN_ID`, and leaves `/tmp/daqiao-verify-evidence-$RUN_ID` intact.

## Helpers

- [.agents/skills/verify/scripts/verify_daqiao.py](./scripts/verify_daqiao.py): Executable harness supporting `launch`, `doctor`, `ipc`, `portal-check`, `db-dump`, and `cleanup`.
