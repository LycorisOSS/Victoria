# Voice and text query

Voice and text query lets a user ask Victoria a question over IPC, receive an `assistant_response` from local hooks or the router, and confirm the turn was recorded in SQLite history.

## Sub-features

- `query-time` answers a local time query without external LLM credentials.
- `query-offline-knowledge` answers a built-in assistant identity query.
- `query-history` persists the query and response in `history`.

## How to get to it (user POV)

- Speak after the wake word on the Pi microphone or trigger a test query in the GUI.
- Send a `text_query` IPC command from the GUI chat bar or connected client.

## Driving it with verify_victoria

Preconditions:

- `verify_victoria.py doctor --run-id "$RUN_ID"` exits `0`.
- `victoria.toml` has `[i18n] default_language = "en"`.

- **Time query.** Send a `text_query` for the current time. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"text_query","text":"What time is it?"}' --expect assistant_response --timeout 8 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/voice-and-text-query" --artifact-name time_query`. Output contains `"type": "assistant_response"` with `"source": "hook"` and a non-empty `"response"`.
- **Offline knowledge query.** Ask who the assistant is. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"text_query","text":"Who are you?"}' --expect assistant_response --timeout 8 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/voice-and-text-query" --artifact-name identity_query`. Output contains `"type": "assistant_response"` with a non-empty `"response"`.
- **Confirm history.** Inspect the database from a second read-only view. Run `python3 .agents/skills/verify/scripts/verify_victoria.py db-dump --run-id "$RUN_ID" --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/voice-and-text-query"`. The `conversation_history` array in `db_snapshot.json` contains rows for `"What time is it?"` and `"Who are you?"`.

## Gotchas

- Open-ended LLM queries require an active Ollama/Gemini/OpenAI provider and will return `errors.llm_unavailable` in an offline test environment.
- `play_audio` / `playback_done` may arrive asynchronously after `assistant_response` depending on the configured TTS engine.
