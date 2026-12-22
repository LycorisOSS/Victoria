# Setup portal and config

Setup portal and config let a user update assistant settings (such as `user_name` or language) over IPC or launch the temporary HTTP setup portal for mobile onboarding.

## Sub-features

- `config-update` applies settings live, persists `victoria.toml` and `settings`, and returns `config_response`.
- `portal-start` starts the HTTP `SetupPortalServer` and emits `setup_portal_status`.
- `portal-stop` shuts down the HTTP server cleanly.

## How to get to it (user POV)

- Edit settings in the GUI Settings view and save.
- Open the Setup wizard or Settings portal QR button to start the phone companion web portal.

## Driving it with verify_victoria

Preconditions:

- `verify_victoria.py doctor --run-id "$RUN_ID"` exits `0`.

- **Update user name.** Send a `config_update`. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"config_update","user_name":"Minh"}' --expect config_response --timeout 8 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/setup-portal-and-config" --artifact-name config_update`. `config_response` has `"success": true`.
- **Verify persistence.** Run `python3 .agents/skills/verify/scripts/verify_victoria.py db-dump --run-id "$RUN_ID" --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/setup-portal-and-config"`. `settings` contains `user_name = "Minh"`, and `victoria.toml` contains `name = "Minh"`.
- **Start portal.** Send `start_setup_portal`. Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"start_setup_portal"}' --expect setup_portal_status --timeout 8 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/setup-portal-and-config" --artifact-name portal_start`. Output contains `"running": true` and a `"url"`.
- **Check HTTP page.** Pass the returned URL to `verify_victoria.py portal-check --url "<PORTAL_URL>" --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/setup-portal-and-config"`. Exit code is `0` and `portal.html` is saved.
- **Stop portal.** Run `python3 .agents/skills/verify/scripts/verify_victoria.py ipc --run-id "$RUN_ID" --send '{"type":"stop_setup_portal"}' --expect setup_portal_status --timeout 5 --evidence-dir "/tmp/victoria-verify-evidence-$RUN_ID/setup-portal-and-config" --artifact-name portal_stop`. Output shows `"running": false`.

## Gotchas

- `SetupPortalServer` binds an ephemeral or configured port; always read the live `url` from `setup_portal_status` rather than assuming `8080`.
- Always send `stop_setup_portal` or run `cleanup` so no HTTP listener is left behind.
