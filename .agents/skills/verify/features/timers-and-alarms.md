# Timers and alarms

Timers and alarms let a user set, list, pause, resume, or cancel countdown timers via voice/text or GUI timer controls and persist active alarms in SQLite.

## Sub-features

- `timer-create-text` creates a timer from natural language (`set a timer for 5 minutes`).
- `timer-list` returns active timers over IPC (`timer_update`).
- `timer-cancel` cancels an active timer by ID via `timer_command`.

## How to get to it (user POV)

- Say or type `"Set a timer for 5 minutes"` in the assistant view.
- Open the Timers section in the GUI to inspect, pause, or cancel active timers.

## Driving it with verify_victoria

Preconditions:

- `verify_victoria.py doctor --run-id "$RUN_ID"` exits `0`.

- **Create timer.** Send a timer creation query. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"text_query","text":"Set a timer for 5 minutes"}' --expect assistant_response --expect timer_update --timeout 8 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/timers-and-alarms" --artifact-name timer_create`. Output contains `assistant_response` (`"source": "timer"`) and `timer_update` with one active timer.
- **Confirm DB row.** Inspect SQLite `alarms`. Run `python3 .agents/skills/verify/scripts/verify_victoria.py db-dump --run-id "$RUN_ID" --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/timers-and-alarms"`. `db_snapshot.json` shows the created timer row in `alarms`.
- **Cancel timer.** Replace `<TIMER_ID>` with the `id` from `timer_create.json` and run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"timer_command","action":"cancel","id":<TIMER_ID>}' --expect timer_update --timeout 5 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/timers-and-alarms" --artifact-name timer_cancel`. The `timer_update` payload no longer lists `<TIMER_ID>` as active.

## Gotchas

- Never hardcode `id: 1` when reusing a DB across tests; read the returned `id` from `timer_create.json`.
