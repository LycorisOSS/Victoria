#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Launch the full Daqiao stack (daemon + brain + GUI) on a PC for local
# development and testing without flashing a Raspberry Pi image.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT=48123
CONFIG_PATH="${REPO_ROOT}/daqiao.dev.toml"
GUI_ONLY=false
REBUILD_GUI=false
FLUTTER_BIN=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --port)
            PORT="$2"
            shift 2
            ;;
        --config)
            CONFIG_PATH="$2"
            shift 2
            ;;
        --gui-only)
            GUI_ONLY=true
            shift
            ;;
        --rebuild)
            REBUILD_GUI=true
            shift
            ;;
        --flutter)
            FLUTTER_BIN="$2"
            shift 2
            ;;
        -h|--help)
            cat <<'EOF'
Usage: scripts/dev_pc.sh [options]

Options:
  --port <port>      IPC TCP port (default: 48123)
  --config <path>    TOML config path (default: ./daqiao.dev.toml)
  --gui-only         Launch GUI in standalone simulation mode without daemon/brain
  --rebuild          Force rebuild of the Linux GUI release bundle
  --flutter <path>   Path to flutter binary (auto-detected if omitted)
EOF
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ -z "$FLUTTER_BIN" ]]; then
    if command -v flutter >/dev/null 2>&1; then
        FLUTTER_BIN="$(command -v flutter)"
    elif [[ -x "${REPO_ROOT}/../stuff/flutter/bin/flutter" ]]; then
        FLUTTER_BIN="${REPO_ROOT}/../stuff/flutter/bin/flutter"
    else
        echo "[ERROR] flutter not found in PATH or ../stuff/flutter/bin/flutter" >&2
        exit 1
    fi
fi

if [[ ! -f "$CONFIG_PATH" ]]; then
    cp "${REPO_ROOT}/daqiao.example.toml" "$CONFIG_PATH"
    echo "[INFO] Created dev config at ${CONFIG_PATH}"
fi

GUI_DIR="${REPO_ROOT}/gui"
GUI_BIN="${GUI_DIR}/build/linux/x64/release/bundle/daqiao_gui"

if [[ ! -d "${GUI_DIR}/linux" ]]; then
    echo "[INFO] Generating Linux desktop runner in gui/linux..."
    (cd "$GUI_DIR" && "$FLUTTER_BIN" create --platforms=linux .)
fi

if [[ "$REBUILD_GUI" == true || ! -x "$GUI_BIN" ]]; then
    echo "[INFO] Building Linux GUI release bundle..."
    (cd "$GUI_DIR" && "$FLUTTER_BIN" build linux --release --no-pub)
fi

DAEMON_PID=""
BRAIN_PID=""
LIBRESPOT_PID=""

cleanup() {
    echo "[INFO] Stopping Daqiao PC dev stack..."
    if [[ -n "$LIBRESPOT_PID" ]] && kill -0 "$LIBRESPOT_PID" 2>/dev/null; then
        kill "$LIBRESPOT_PID" 2>/dev/null || true
    fi
    if [[ -n "$BRAIN_PID" ]] && kill -0 "$BRAIN_PID" 2>/dev/null; then
        kill "$BRAIN_PID" 2>/dev/null || true
    fi
    if [[ -n "$DAEMON_PID" ]] && kill -0 "$DAEMON_PID" 2>/dev/null; then
        kill "$DAEMON_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

GUI_ENV=(DAQIAO_DEBUG_KEYS=1)
if [[ -S /tmp/.X11-unix/X0 ]]; then
    GUI_ENV+=(DISPLAY=:0 GDK_BACKEND=x11)
fi

if [[ "$GUI_ONLY" == true ]]; then
    echo "[INFO] Launching GUI in standalone simulation mode (DAQIAO_SIMULATE=1)..."
    env "${GUI_ENV[@]}" DAQIAO_SIMULATE=1 \
    "$GUI_BIN" --config "$CONFIG_PATH"
    exit 0
fi

echo "[INFO] Building daqiao-daemon..."
cargo build --manifest-path "${REPO_ROOT}/daemon/Cargo.toml"
DAEMON_BIN="${REPO_ROOT}/target/debug/daqiao-daemon"

echo "[INFO] Starting daqiao-daemon on 127.0.0.1:${PORT}..."
"$DAEMON_BIN" --config "$CONFIG_PATH" --port "$PORT" --allow-insecure &
DAEMON_PID=$!

# Wait briefly for the daemon TCP socket before connecting the brain and GUI.
for _ in $(seq 1 30); do
    if python3 -c "import socket; s=socket.create_connection(('127.0.0.1', ${PORT}), 0.2); s.close()" 2>/dev/null; then
        break
    fi
    sleep 0.2
done

echo "[INFO] Starting daqiao-brain..."
PYTHONPATH="${REPO_ROOT}/brain" \
python3 -m daqiao_brain.cli --config "$CONFIG_PATH" connect --port "$PORT" &
BRAIN_PID=$!

LIBRESPOT_BIN="${REPO_ROOT}/target/bin/librespot"
if [[ ! -x "$LIBRESPOT_BIN" ]] && command -v librespot >/dev/null 2>&1; then
    LIBRESPOT_BIN="$(command -v librespot)"
fi
if [[ -x "$LIBRESPOT_BIN" ]]; then
    echo "[INFO] Starting librespot (Daqiao Speaker)..."
    LIBRESPOT_TOKEN="$(PYTHONPATH="${REPO_ROOT}/brain" python3 - "$CONFIG_PATH" <<'PY' 2>/dev/null || true
import sys, tomllib
from daqiao_brain.spotify.client import SpotifyWebClient
with open(sys.argv[1], "rb") as f:
    sp = tomllib.load(f).get("spotify", {})
if sp.get("client_id") and sp.get("refresh_token"):
    c = SpotifyWebClient(
        client_id=sp["client_id"],
        client_secret=sp.get("client_secret", ""),
        refresh_token=sp["refresh_token"],
    )
    if c._ensure_access_token():
        print(c.access_token)
PY
)"
    if [[ -n "$LIBRESPOT_TOKEN" ]]; then
        "$LIBRESPOT_BIN" --name "Daqiao Speaker" --backend pulseaudio --cache "${REPO_ROOT}/target/librespot-cache" -k "$LIBRESPOT_TOKEN" &
    else
        "$LIBRESPOT_BIN" --name "Daqiao Speaker" --backend pulseaudio --cache "${REPO_ROOT}/target/librespot-cache" &
    fi
    LIBRESPOT_PID=$!
fi

echo "[INFO] Launching daqiao_gui (Debug keys enabled: 1-4 voice, D panel, F backdrop, 8 settings)..."
env "${GUI_ENV[@]}" \
"$GUI_BIN" --config "$CONFIG_PATH" --host 127.0.0.1 --port "$PORT"
