#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Launch the full Victoria stack (daemon + brain + GUI) on a PC for local
# development and testing without flashing a Raspberry Pi image.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT=48123
CONFIG_PATH="${REPO_ROOT}/victoria.dev.toml"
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
  --config <path>    TOML config path (default: ./victoria.dev.toml)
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
    cp "${REPO_ROOT}/victoria.example.toml" "$CONFIG_PATH"
    echo "[INFO] Created dev config at ${CONFIG_PATH}"
fi

GUI_DIR="${REPO_ROOT}/gui"
GUI_BIN="${GUI_DIR}/build/linux/x64/release/bundle/victoria_gui"

if [[ ! -d "${GUI_DIR}/linux" ]]; then
    echo "[INFO] Generating Linux desktop runner in gui/linux..."
    (cd "$GUI_DIR" && "$FLUTTER_BIN" create --platforms=linux .)
fi

if [[ "$REBUILD_GUI" != true && -x "$GUI_BIN" ]]; then
    if [[ -n "$(find "${GUI_DIR}/lib" "${GUI_DIR}/pubspec.yaml" -newer "$GUI_BIN" -print -quit 2>/dev/null)" ]]; then
        echo "[INFO] Detected newer GUI sources; rebuilding Linux GUI release bundle..."
        REBUILD_GUI=true
    fi
fi

if [[ "$REBUILD_GUI" == true || ! -x "$GUI_BIN" ]]; then
    echo "[INFO] Building Linux GUI release bundle..."
    (cd "$GUI_DIR" && "$FLUTTER_BIN" build linux --release --no-pub)
fi

DAEMON_PID=""
BRAIN_PID=""
SOLOIST_PID=""

cleanup() {
    echo "[INFO] Stopping Victoria PC dev stack..."
    if [[ -n "$SOLOIST_PID" ]] && kill -0 "$SOLOIST_PID" 2>/dev/null; then
        kill "$SOLOIST_PID" 2>/dev/null || true
    fi
    if [[ -n "$BRAIN_PID" ]] && kill -0 "$BRAIN_PID" 2>/dev/null; then
        kill "$BRAIN_PID" 2>/dev/null || true
    fi
    if [[ -n "$DAEMON_PID" ]] && kill -0 "$DAEMON_PID" 2>/dev/null; then
        kill "$DAEMON_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

GUI_ENV=(VICTORIA_DEBUG_KEYS=1)

if [[ "$GUI_ONLY" == true ]]; then
    echo "[INFO] Launching GUI in standalone simulation mode (VICTORIA_SIMULATE=1)..."
    env "${GUI_ENV[@]}" VICTORIA_SIMULATE=1 \
    "$GUI_BIN" --config "$CONFIG_PATH"
    exit 0
fi

echo "[INFO] Building victoria-daemon..."
cargo build --manifest-path "${REPO_ROOT}/daemon/Cargo.toml"
DAEMON_BIN="${REPO_ROOT}/target/debug/victoria-daemon"

echo "[INFO] Starting victoria-daemon on 127.0.0.1:${PORT}..."
"$DAEMON_BIN" --config "$CONFIG_PATH" --port "$PORT" --allow-insecure &
DAEMON_PID=$!

# Wait briefly for the daemon TCP socket before connecting the brain and GUI.
for _ in $(seq 1 30); do
    if python3 -c "import socket; s=socket.create_connection(('127.0.0.1', ${PORT}), 0.2); s.close()" 2>/dev/null; then
        break
    fi
    sleep 0.2
done

echo "[INFO] Starting victoria-brain..."
PYTHONPATH="${REPO_ROOT}/brain" \
python3 -m victoria_brain.cli --config "$CONFIG_PATH" connect --port "$PORT" &
BRAIN_PID=$!

SOLOIST_BIN="${REPO_ROOT}/target/bin/soloist"
if [[ ! -x "$SOLOIST_BIN" ]] && command -v soloist >/dev/null 2>&1; then
    SOLOIST_BIN="$(command -v soloist)"
fi
if [[ ! -x "$SOLOIST_BIN" ]] && command -v curl >/dev/null 2>&1; then
    ARCH="$(uname -m)"
    case "$ARCH" in
        x86_64) SOLOIST_ARCH="x86_64" ;;
        aarch64|arm64) SOLOIST_ARCH="arm64" ;;
        armv7l) SOLOIST_ARCH="arm32" ;;
        *) SOLOIST_ARCH="" ;;
    esac
    if [[ -n "$SOLOIST_ARCH" ]]; then
        SOLOIST_URL="https://soloist-builds.spotifycdn.com/soloist_release_${SOLOIST_ARCH}.tar.gz"
        echo "[INFO] Downloading Spotify Soloist (${SOLOIST_ARCH}) from ${SOLOIST_URL}..."
        mkdir -p "${REPO_ROOT}/target/bin"
        if curl -fL --retry 2 -sS "$SOLOIST_URL" | tar -xz -C "${REPO_ROOT}/target/bin" soloist 2>/dev/null; then
            chmod 755 "${REPO_ROOT}/target/bin/soloist"
            SOLOIST_BIN="${REPO_ROOT}/target/bin/soloist"
        else
            echo "[WARN] Failed to download Spotify Soloist from ${SOLOIST_URL}"
        fi
    fi
fi
if [[ -x "$SOLOIST_BIN" ]]; then
    SOLOIST_META="$(python3 - "$CONFIG_PATH" <<'PY' 2>/dev/null || true
import sys, tomllib
with open(sys.argv[1], "rb") as f:
    cfg = tomllib.load(f)
sp = cfg.get("spotify", {})
dev = cfg.get("device", {})
print(sp.get("soloist_api_key", ""))
print(sp.get("device_name") or dev.get("name") or "Victoria")
PY
)"
    SOLOIST_API_KEY="$(printf '%s\n' "$SOLOIST_META" | sed -n '1p')"
    SOLOIST_DEVICE_NAME="$(printf '%s\n' "$SOLOIST_META" | sed -n '2p')"
    SOLOIST_DEVICE_NAME="${SOLOIST_DEVICE_NAME:-Victoria}"
    if [[ -n "$SOLOIST_API_KEY" ]]; then
        echo "[INFO] Starting Spotify Soloist (${SOLOIST_DEVICE_NAME})..."
        "$SOLOIST_BIN" \
            --device-name "$SOLOIST_DEVICE_NAME" \
            --api-key "$SOLOIST_API_KEY" \
            --ws "127.0.0.1:9455" \
            --data-dir "${REPO_ROOT}/target/soloist-data" \
            --cache-dir "${REPO_ROOT}/target/soloist-cache" &
        SOLOIST_PID=$!
    else
        echo "[WARN] spotify.soloist_api_key is not set in ${CONFIG_PATH}; skipping soloist"
    fi
fi

echo "[INFO] Launching victoria_gui (Debug keys enabled: 1-4 voice, D panel, F backdrop, 8 settings)..."
env "${GUI_ENV[@]}" \
"$GUI_BIN" --config "$CONFIG_PATH" --host 127.0.0.1 --port "$PORT"
