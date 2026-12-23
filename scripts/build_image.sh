#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Turnkey Appliance Image Builder for Victoria Smart Assistant on Raspberry Pi 4B.
# Injects cross-compiled daemon, brain code, systemd services, and configuration
# into an official Raspberry Pi OS Lite (64-bit) image.
#

set -euo pipefail

# Default configuration parameters
DEFAULT_IMAGE_URL="https://downloads.raspberrypi.com/raspios_lite_arm64_latest"
BASE_IMAGE=""
OUTPUT_FILE="victoria-pi4b-arm64.img.xz"
DAEMON_BIN=""
FLUTTER_ASSETS=""
FLUTTER_PI_BIN=""
FLUTTER_ENGINE_DIR=""
APPLIANCE_HOSTNAME="victoria"
DEFAULT_LANG="vi"
WIFI_SSID=""
WIFI_PASS=""
WIFI_COUNTRY="VN"
APPLIANCE_PASS=""
SSH_KEY_PATH=""
ENABLE_SSH=false
EXPAND_MB=5500
EXTRA_DEBS_DIR=""
SPEECH_BUNDLE_DIR=""
LLM_BUNDLE_DIR=""
SPOTIFY_SOLOIST_API_KEY="${SPOTIFY_SOLOIST_API_KEY:-}"
SPOTIFY_DEVICE_NAME="${SPOTIFY_DEVICE_NAME:-}"
CACHE_DIR="${VICTORIA_CACHE_DIR:-${HOME}/.cache/victoria-build}"
WORK_DIR=""
LOOP_DEV=""

print_usage() {
    cat << EOF
Victoria Smart Assistant - Raspberry Pi 4B Appliance Image Builder

Usage:
  sudo ./scripts/build_image.sh [options]

Options:
  --image <path_or_url>   Path to local .img/.img.xz or HTTP(S) URL
                          (Default: $DEFAULT_IMAGE_URL)
  --output <path>         Output path for generated image (.img or .img.xz)
                          (Default: $OUTPUT_FILE)
  --daemon-bin <path>     Path to precompiled aarch64 victoria-daemon binary
                          (Default: checks target/aarch64-unknown-linux-gnu/release/victoria-daemon)
  --flutter-assets <dir>  Path to precompiled Flutter assets bundle
                          (Default: checks gui/build/flutter_assets)
  --flutter-pi-bin <path> Path to precompiled aarch64 flutter-pi binary
  --flutter-engine-dir <dir> Path to directory with precompiled aarch64 Flutter engine
                          (libflutter_engine.so.* and icudtl.dat)
  --hostname <name>       Appliance hostname (Default: $APPLIANCE_HOSTNAME)
  --lang <vi|en|ja>       Default assistant language (Default: $DEFAULT_LANG)
  --wifi-ssid <ssid>      Pre-configure Wi-Fi network SSID (optional)
  --wifi-pass <password>  Pre-configure Wi-Fi network password (optional)
  --wifi-country <code>   Wi-Fi regulatory country code (Default: $WIFI_COUNTRY)
  --password <password>   Set custom password for victoria user (optional)
  --ssh-key <path>        Path to SSH public key for victoria user (optional)
  --enable-ssh            Enable SSH service (Default: disabled)
  --extra-debs <dir>      Directory with pre-downloaded .deb packages to bundle
  --speech-bundle <dir>   Offline speech stack cache from scripts/speech_bundle.sh
                          (Default: $CACHE_DIR/speech)
  --llm-bundle <dir>      Offline LLM cache from scripts/llm_bundle.sh
                          (Default: $CACHE_DIR/llm)
  --expand <MB>           Megabytes to expand root partition (Default: $EXPAND_MB)
  -h, --help              Show this help message
EOF
}

# Parse command line options
while [[ $# -gt 0 ]]; do
    case "$1" in
        --image)
            BASE_IMAGE="$2"
            shift 2
            ;;
        --output)
            OUTPUT_FILE="$2"
            shift 2
            ;;
        --daemon-bin)
            DAEMON_BIN="$2"
            shift 2
            ;;
        --flutter-assets)
            FLUTTER_ASSETS="$2"
            shift 2
            ;;
        --flutter-pi-bin)
            FLUTTER_PI_BIN="$2"
            shift 2
            ;;
        --flutter-engine-dir)
            FLUTTER_ENGINE_DIR="$2"
            shift 2
            ;;
        --hostname)
            APPLIANCE_HOSTNAME="$2"
            shift 2
            ;;
        --lang)
            DEFAULT_LANG="$2"
            shift 2
            ;;
        --wifi-ssid)
            WIFI_SSID="$2"
            shift 2
            ;;
        --wifi-pass)
            WIFI_PASS="$2"
            shift 2
            ;;
        --wifi-country)
            WIFI_COUNTRY="$2"
            shift 2
            ;;
        --password)
            APPLIANCE_PASS="$2"
            shift 2
            ;;
        --ssh-key)
            SSH_KEY_PATH="$2"
            ENABLE_SSH=true
            shift 2
            ;;
        --enable-ssh)
            ENABLE_SSH=true
            shift 1
            ;;
        --extra-debs)
            EXTRA_DEBS_DIR="$2"
            shift 2
            ;;
        --speech-bundle)
            SPEECH_BUNDLE_DIR="$2"
            shift 2
            ;;
        --llm-bundle)
            LLM_BUNDLE_DIR="$2"
            shift 2
            ;;
        --spotify-soloist-api-key)
            SPOTIFY_SOLOIST_API_KEY="$2"
            shift 2
            ;;
        --spotify-device-name)
            SPOTIFY_DEVICE_NAME="$2"
            shift 2
            ;;
        --expand)
            EXPAND_MB="$2"
            shift 2
            ;;
        -h|--help)
            print_usage
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: $1" >&2
            print_usage
            exit 1
            ;;
    esac
done

# Ensure running with root privileges for loopback and mount operations
if [[ "$EUID" -ne 0 ]]; then
    echo "[ERROR] This script requires root privileges to mount and resize disk images." >&2
    echo "Please re-run with: sudo $0 $*" >&2
    exit 1
fi

# Locate repository root relative to script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Check required host utilities
REQUIRED_TOOLS=("parted" "losetup" "e2fsck" "resize2fs" "xz" "openssl")
for tool in "${REQUIRED_TOOLS[@]}"; do
    if ! command -v "$tool" &> /dev/null; then
        echo "[ERROR] Missing required host utility '$tool'. Please install it." >&2
        exit 1
    fi
done

# Fallback daemon binary discovery
if [[ -z "$DAEMON_BIN" ]]; then
    CANDIDATES=(
        "${REPO_ROOT}/target/aarch64-unknown-linux-musl/release/victoria-daemon"
        "${REPO_ROOT}/target/aarch64-unknown-linux-gnu/release/victoria-daemon"
        "${REPO_ROOT}/daemon/target/aarch64-unknown-linux-musl/release/victoria-daemon"
        "${REPO_ROOT}/daemon/target/aarch64-unknown-linux-gnu/release/victoria-daemon"
        "${REPO_ROOT}/target/release/victoria-daemon"
    )
    for c in "${CANDIDATES[@]}"; do
        if [[ -f "$c" ]]; then
            DAEMON_BIN="$c"
            break
        fi
    done

    # Attempt cross-compilation if toolchain exists on host
    if [[ -z "$DAEMON_BIN" ]] && command -v cargo &>/dev/null; then
        if command -v aarch64-linux-gnu-gcc &>/dev/null; then
            echo "[INFO] Attempting to cross-compile victoria-daemon for aarch64-unknown-linux-gnu..."
            if CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
                cargo build --locked --release --target aarch64-unknown-linux-gnu --manifest-path "${REPO_ROOT}/daemon/Cargo.toml" 2>/dev/null; then
                DAEMON_BIN="${REPO_ROOT}/target/aarch64-unknown-linux-gnu/release/victoria-daemon"
            fi
        fi
        if [[ -z "$DAEMON_BIN" ]]; then
            echo "[INFO] Attempting static cross-compilation for aarch64-unknown-linux-musl via rust-lld..."
            if RUSTFLAGS="-C link-self-contained=yes -C linker=rust-lld" \
                cargo build --locked --release --target aarch64-unknown-linux-musl --manifest-path "${REPO_ROOT}/daemon/Cargo.toml" 2>/dev/null; then
                DAEMON_BIN="${REPO_ROOT}/target/aarch64-unknown-linux-musl/release/victoria-daemon"
            fi
        fi
    fi
fi

if [[ -n "$DAEMON_BIN" && -f "$DAEMON_BIN" ]]; then
    echo "[INFO] Using victoria-daemon binary: $DAEMON_BIN"
else
    echo "[WARN] No precompiled victoria-daemon binary found. Daemon will need compilation on device." >&2
fi

# Fallback discovery for flutter assets
if [[ -z "$FLUTTER_ASSETS" ]]; then
    if [[ -d "${REPO_ROOT}/gui/build/flutter_assets" ]]; then
        FLUTTER_ASSETS="${REPO_ROOT}/gui/build/flutter_assets"
    elif command -v flutter &>/dev/null; then
        echo "[INFO] Compiling Flutter GUI assets bundle..."
        (cd "${REPO_ROOT}/gui" && flutter pub get && flutter build bundle) || true
        if [[ -d "${REPO_ROOT}/gui/build/flutter_assets" ]]; then
            FLUTTER_ASSETS="${REPO_ROOT}/gui/build/flutter_assets"
        fi
    fi
fi
if [[ -n "$FLUTTER_ASSETS" && -d "$FLUTTER_ASSETS" ]]; then
    echo "[INFO] Using Flutter assets bundle: $FLUTTER_ASSETS"
else
    echo "[WARN] No Flutter assets bundle found. GUI service will be installed but inactive until built." >&2
fi

# Fallback discovery for flutter-pi binary
if [[ -z "$FLUTTER_PI_BIN" ]]; then
    CANDIDATES=(
        "${REPO_ROOT}/bin-aarch64/flutter-pi"
        "${REPO_ROOT}/bin/flutter-pi"
        "${CACHE_DIR}/flutter-pi-aarch64/flutter-pi"
    )
    for c in "${CANDIDATES[@]}"; do
        if [[ -f "$c" ]]; then
            FLUTTER_PI_BIN="$c"
            break
        fi
    done
fi

if [[ -z "$FLUTTER_PI_BIN" || ! -f "$FLUTTER_PI_BIN" ]]; then
    echo "[INFO] Attempting to fetch precompiled aarch64 flutter-pi binary..."
    mkdir -p "${CACHE_DIR}/flutter-pi-aarch64"
    FLUTTER_PI_URL="https://github.com/ardera/flutter-pi/releases/download/release/1.1.1/flutterpi-aarch64-linux-gnu-release.tar.xz"
    CACHED_ARCHIVE="${CACHE_DIR}/flutterpi-aarch64.tar.xz"

    if [[ ! -f "$CACHED_ARCHIVE" ]]; then
        if curl -f -sSL "$FLUTTER_PI_URL" -o "$CACHED_ARCHIVE"; then
            echo "[INFO] Downloaded flutter-pi aarch64 archive"
        else
            echo "[WARN] Failed to download flutter-pi from $FLUTTER_PI_URL" >&2
            rm -f "$CACHED_ARCHIVE"
        fi
    fi

    if [[ -f "$CACHED_ARCHIVE" ]]; then
        if tar -xJf "$CACHED_ARCHIVE" -C "${CACHE_DIR}/flutter-pi-aarch64/"; then
            if [[ -f "${CACHE_DIR}/flutter-pi-aarch64/flutter-pi" ]]; then
                chmod +x "${CACHE_DIR}/flutter-pi-aarch64/flutter-pi"
                FLUTTER_PI_BIN="${CACHE_DIR}/flutter-pi-aarch64/flutter-pi"
            fi
        else
            rm -f "$CACHED_ARCHIVE"
        fi
    fi
fi

if [[ -n "$FLUTTER_PI_BIN" && -f "$FLUTTER_PI_BIN" ]]; then
    echo "[INFO] Using flutter-pi binary: $FLUTTER_PI_BIN"
fi

# Fallback discovery for flutter engine binaries (libflutter_engine.so and icudtl.dat)
FLUTTER_VERSION="${VICTORIA_FLUTTER_VERSION:-}"
if [[ -z "$FLUTTER_VERSION" && -n "${FLUTTER_ROOT:-}" && -f "${FLUTTER_ROOT}/version" ]]; then
    FLUTTER_VERSION="$(tr -d '[:space:]' < "${FLUTTER_ROOT}/version")"
fi
if [[ -z "$FLUTTER_VERSION" ]] && command -v flutter >/dev/null 2>&1; then
    FLUTTER_VERSION="$(flutter --version 2>/dev/null | head -n 1 | awk '{print $2}')"
fi
FLUTTER_ENGINE="${VICTORIA_FLUTTER_ENGINE:-}"
if [[ -z "$FLUTTER_ENGINE" && -n "${FLUTTER_ROOT:-}" && -f "${FLUTTER_ROOT}/bin/internal/engine.version" ]]; then
    FLUTTER_ENGINE="$(tr -d '[:space:]' < "${FLUTTER_ROOT}/bin/internal/engine.version")"
fi
CACHED_ENGINE_DIR="${CACHE_DIR}/flutter-engine-aarch64"
ENGINE_STAMP="${FLUTTER_VERSION}-${FLUTTER_ENGINE}"
if [[ -n "$FLUTTER_VERSION" && -d "$CACHED_ENGINE_DIR" ]] &&
    [[ "$(cat "$CACHED_ENGINE_DIR/.flutter_version" 2>/dev/null)" != "$ENGINE_STAMP" ]]; then
    echo "[INFO] Refreshing Flutter engine for ${FLUTTER_VERSION} (${FLUTTER_ENGINE:-unknown})"
    rm -rf "$CACHED_ENGINE_DIR"
fi

if [[ -z "$FLUTTER_ENGINE_DIR" ]]; then
    CANDIDATES=(
        "${REPO_ROOT}/bin-aarch64/engine"
        "${REPO_ROOT}/bin/engine"
        "${CACHE_DIR}/flutter-engine-aarch64"
    )
    for c in "${CANDIDATES[@]}"; do
        if [[ -d "$c" && -f "$c/icudtl.dat" ]]; then
            FLUTTER_ENGINE_DIR="$c"
            break
        fi
    done
fi

if [[ -z "$FLUTTER_ENGINE_DIR" || ! -d "$FLUTTER_ENGINE_DIR" ]]; then
    echo "[INFO] Attempting to fetch precompiled aarch64 Flutter engine binaries..."
    mkdir -p "${CACHE_DIR}/flutter-engine-aarch64"
    ENGINE_REPO_URL="https://github.com/ardera/flutter-engine-binaries-for-arm.git"
    TEMP_ENGINE_CLONE="${CACHE_DIR}/engine-clone"
    ENGINE_BRANCH="engine_${FLUTTER_ENGINE}"
    rm -rf "$TEMP_ENGINE_CLONE"
    if [[ -n "$FLUTTER_ENGINE" ]] &&
        git ls-remote --heads "$ENGINE_REPO_URL" "$ENGINE_BRANCH" 2>/dev/null | grep -q .; then
        git clone --depth 1 --branch "$ENGINE_BRANCH" "$ENGINE_REPO_URL" "$TEMP_ENGINE_CLONE" 2>/dev/null
    else
        if [[ -n "$FLUTTER_ENGINE" ]]; then
            echo "[WARN] Flutter engine branch ${ENGINE_BRANCH} not found; using the repository default" >&2
        fi
        git clone --depth 1 "$ENGINE_REPO_URL" "$TEMP_ENGINE_CLONE" 2>/dev/null
    fi
    if [[ -d "$TEMP_ENGINE_CLONE" ]]; then
        cp "$TEMP_ENGINE_CLONE/arm64"/libflutter_engine.so.* "${CACHE_DIR}/flutter-engine-aarch64/" 2>/dev/null || true
        cp "$TEMP_ENGINE_CLONE/arm64"/icudtl.dat "${CACHE_DIR}/flutter-engine-aarch64/" 2>/dev/null || true
        rm -rf "$TEMP_ENGINE_CLONE"
        if [[ -f "${CACHE_DIR}/flutter-engine-aarch64/icudtl.dat" ]]; then
            if [[ -n "$FLUTTER_VERSION" ]]; then
                echo "$ENGINE_STAMP" \
                    > "${CACHE_DIR}/flutter-engine-aarch64/.flutter_version"
            fi
            FLUTTER_ENGINE_DIR="${CACHE_DIR}/flutter-engine-aarch64"
        fi
    else
        echo "[WARN] Failed to clone Flutter engine binaries from $ENGINE_REPO_URL" >&2
        rm -rf "$TEMP_ENGINE_CLONE"
    fi
fi

if [[ -n "$FLUTTER_ENGINE_DIR" && -d "$FLUTTER_ENGINE_DIR" ]]; then
    echo "[INFO] Using Flutter engine binaries directory: $FLUTTER_ENGINE_DIR"
fi

# Fallback discovery for bundled deb packages
if [[ -z "$EXTRA_DEBS_DIR" ]]; then
    if [[ -d "${REPO_ROOT}/debs" ]]; then
        EXTRA_DEBS_DIR="${REPO_ROOT}/debs"
    elif [[ -d "${CACHE_DIR}/debs" ]]; then
        EXTRA_DEBS_DIR="${CACHE_DIR}/debs"
    fi
fi
if [[ -n "$EXTRA_DEBS_DIR" && -d "$EXTRA_DEBS_DIR" ]]; then
    echo "[INFO] Using offline deb packages directory: $EXTRA_DEBS_DIR"
fi

# Fallback discovery for the offline speech stack bundle
if [[ -z "$SPEECH_BUNDLE_DIR" ]]; then
    if [[ -d "${CACHE_DIR}/speech" ]]; then
        SPEECH_BUNDLE_DIR="${CACHE_DIR}/speech"
    fi
fi
if [[ -n "$SPEECH_BUNDLE_DIR" && -d "$SPEECH_BUNDLE_DIR" ]]; then
    echo "[INFO] Using offline speech bundle: $SPEECH_BUNDLE_DIR"
else
    SPEECH_BUNDLE_DIR=""
    echo "[WARN] No offline speech bundle found; the appliance will have no offline STT, TTS, or wake word until packages are installed on device." >&2
fi

# Fallback discovery for the offline LLM bundle
if [[ -z "$LLM_BUNDLE_DIR" ]]; then
    if [[ -d "${CACHE_DIR}/llm" ]]; then
        LLM_BUNDLE_DIR="${CACHE_DIR}/llm"
    fi
fi
if [[ -n "$LLM_BUNDLE_DIR" && -x "${LLM_BUNDLE_DIR}/bin/llama-server" ]] &&
    compgen -G "${LLM_BUNDLE_DIR}/models/*.gguf" > /dev/null; then
    echo "[INFO] Using offline LLM bundle: $LLM_BUNDLE_DIR"
    LLM_MB=$(du -sm "${LLM_BUNDLE_DIR}/models" | cut -f1)
    if ((EXPAND_MB < LLM_MB + 3500)); then
        echo "[WARN] LLM bundle is ${LLM_MB}MB; use --expand $((LLM_MB + 3500)) or more." >&2
    fi
else
    LLM_BUNDLE_DIR=""
    echo "[WARN] No offline LLM bundle found; the appliance will use the configured cloud provider only." >&2
    echo "[WARN] Run scripts/llm_bundle.sh \"${CACHE_DIR}/llm\" to bundle local answers." >&2
fi

# Setup cleanup trap
cleanup() {
    echo "[INFO] Cleaning up temporary mounts and loop devices..."
    set +e
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
        for m in sys proc dev/pts dev; do
            if mountpoint -q "${WORK_DIR}/rootfs/${m}" 2>/dev/null; then
                umount -l "${WORK_DIR}/rootfs/${m}" 2>/dev/null || true
            fi
        done
        if mountpoint -q "${WORK_DIR}/rootfs/boot/firmware" 2>/dev/null; then
            umount -l "${WORK_DIR}/rootfs/boot/firmware"
        elif mountpoint -q "${WORK_DIR}/rootfs/boot" 2>/dev/null; then
            umount -l "${WORK_DIR}/rootfs/boot"
        fi
        if mountpoint -q "${WORK_DIR}/rootfs" 2>/dev/null; then
            umount -l "${WORK_DIR}/rootfs"
        fi
    fi
    if [[ -n "$LOOP_DEV" ]]; then
        losetup -d "$LOOP_DEV" 2>/dev/null || true
    fi
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT INT TERM

# Step 1: Resolve base image source
mkdir -p "$CACHE_DIR"
if [[ -z "$BASE_IMAGE" ]]; then
    BASE_IMAGE="$DEFAULT_IMAGE_URL"
fi

IMAGE_ARCHIVE=""
if [[ "$BASE_IMAGE" =~ ^https?:// ]]; then
    ARCHIVE_SUFFIX=".img.xz"
    if [[ "$BASE_IMAGE" =~ \.zip$ ]]; then
        ARCHIVE_SUFFIX=".img.zip"
    fi
    ARCHIVE_NAME="base_image_$(echo -n "$BASE_IMAGE" | md5sum | cut -d' ' -f1)${ARCHIVE_SUFFIX}"
    CACHED_DOWNLOAD="${CACHE_DIR}/${ARCHIVE_NAME}"
    if [[ ! -f "$CACHED_DOWNLOAD" ]]; then
        echo "[INFO] Downloading base image from: $BASE_IMAGE"
        if command -v curl &> /dev/null; then
            if ! curl -fL --retry 3 --retry-delay 2 -o "$CACHED_DOWNLOAD" "$BASE_IMAGE"; then
                rm -f "$CACHED_DOWNLOAD"
                echo "[ERROR] Failed to download base image: $BASE_IMAGE" >&2
                exit 1
            fi
        elif command -v wget &> /dev/null; then
            if ! wget -O "$CACHED_DOWNLOAD" "$BASE_IMAGE"; then
                rm -f "$CACHED_DOWNLOAD"
                echo "[ERROR] Failed to download base image: $BASE_IMAGE" >&2
                exit 1
            fi
        else
            echo "[ERROR] Neither curl nor wget found to download image." >&2
            exit 1
        fi
    else
        echo "[INFO] Using cached base image: $CACHED_DOWNLOAD"
    fi
    IMAGE_ARCHIVE="$CACHED_DOWNLOAD"
else
    if [[ ! -f "$BASE_IMAGE" ]]; then
        echo "[ERROR] Local image not found: $BASE_IMAGE" >&2
        exit 1
    fi
    IMAGE_ARCHIVE="$BASE_IMAGE"
fi

# Step 2: Prepare working raw image
WORK_DIR=$(mktemp -d /tmp/victoria-build.XXXXXX)
WORK_IMG="${WORK_DIR}/appliance.img"

echo "[INFO] Extracting raw image to working space..."
if [[ "$IMAGE_ARCHIVE" =~ \.xz$ ]]; then
    xz -dc "$IMAGE_ARCHIVE" > "$WORK_IMG"
elif [[ "$IMAGE_ARCHIVE" =~ \.zip$ ]]; then
    unzip -p "$IMAGE_ARCHIVE" > "$WORK_IMG"
else
    cp "$IMAGE_ARCHIVE" "$WORK_IMG"
fi

# Step 3: Expand image and resize root filesystem
echo "[INFO] Expanding image by +${EXPAND_MB}MB..."
truncate -s "+${EXPAND_MB}M" "$WORK_IMG"

echo "[INFO] Resizing second (root) partition..."
parted "$WORK_IMG" --script resizepart 2 100%

LOOP_DEV=$(losetup -Pf --show "$WORK_IMG")
echo "[INFO] Attached loop device: $LOOP_DEV"

# Refresh partition table
partprobe "$LOOP_DEV" 2>/dev/null || true
sleep 1

ROOT_PART="${LOOP_DEV}p2"
BOOT_PART="${LOOP_DEV}p1"

echo "[INFO] Resizing ext4 filesystem on $ROOT_PART..."
e2fsck -fy "$ROOT_PART" || true
resize2fs "$ROOT_PART"

# Step 4: Mount root and boot partitions
ROOT_MNT="${WORK_DIR}/rootfs"
mkdir -p "$ROOT_MNT"
mount "$ROOT_PART" "$ROOT_MNT"

# Determine boot mount point (Bookworm uses /boot/firmware; Bullseye uses /boot)
if [[ -d "${ROOT_MNT}/boot/firmware" ]]; then
    BOOT_MNT="${ROOT_MNT}/boot/firmware"
else
    BOOT_MNT="${ROOT_MNT}/boot"
fi
mount "$BOOT_PART" "$BOOT_MNT"

# Step 5: Inject Victoria components
echo "[INFO] Injecting Victoria Assistant components..."

# 1. Daemon binary & service launcher scripts
mkdir -p "${ROOT_MNT}/usr/local/bin"
if [[ -n "$DAEMON_BIN" && -f "$DAEMON_BIN" ]]; then
    cp "$DAEMON_BIN" "${ROOT_MNT}/usr/local/bin/victoria-daemon"
    chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-daemon"
    SPLASH_BIN="$(dirname "$DAEMON_BIN")/victoria-splash"
    if [[ -f "$SPLASH_BIN" ]]; then
        cp "$SPLASH_BIN" "${ROOT_MNT}/usr/local/bin/victoria-splash"
        chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-splash"
    fi
fi

# 1b. Python Brain service launcher (works immediately with system Python, upgrades to venv once ready)
cat << 'EOF' > "${ROOT_MNT}/usr/local/bin/victoria-brain"
#!/usr/bin/env bash
set -e
if [ -x "/opt/victoria/venv/bin/victoria-brain" ]; then
    exec /opt/victoria/venv/bin/victoria-brain "$@"
elif [ -x "/opt/victoria/venv/bin/python" ]; then
    export PYTHONPATH="/opt/victoria/brain:${PYTHONPATH:-}"
    exec /opt/victoria/venv/bin/python -m victoria_brain.cli "$@"
else
    export PYTHONPATH="/opt/victoria/brain:${PYTHONPATH:-}"
    exec /usr/bin/python3 -m victoria_brain.cli "$@"
fi
EOF
chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-brain"

# 1c. flutter-pi binary and Flutter engine runtime libraries
if [[ -n "$FLUTTER_PI_BIN" && -f "$FLUTTER_PI_BIN" ]]; then
    cp "$FLUTTER_PI_BIN" "${ROOT_MNT}/usr/local/bin/flutter-pi"
    chmod 755 "${ROOT_MNT}/usr/local/bin/flutter-pi"
fi

if [[ -n "$FLUTTER_ENGINE_DIR" && -d "$FLUTTER_ENGINE_DIR" ]]; then
    echo "[INFO] Installing Flutter engine runtime libraries into appliance rootfs..."
    mkdir -p "${ROOT_MNT}/usr/lib" "${ROOT_MNT}/usr/share/flutter"
    cp -a "$FLUTTER_ENGINE_DIR"/libflutter_engine.so* "${ROOT_MNT}/usr/lib/" 2>/dev/null || true
    if [[ -f "$FLUTTER_ENGINE_DIR/icudtl.dat" ]]; then
        cp "$FLUTTER_ENGINE_DIR/icudtl.dat" "${ROOT_MNT}/usr/lib/icudtl.dat"
        cp "$FLUTTER_ENGINE_DIR/icudtl.dat" "${ROOT_MNT}/usr/share/flutter/icudtl.dat"
    fi
    if [[ ! -e "${ROOT_MNT}/usr/lib/libflutter_engine.so" ]]; then
        if [[ -f "${ROOT_MNT}/usr/lib/libflutter_engine.so.debug" ]]; then
            ln -sf libflutter_engine.so.debug "${ROOT_MNT}/usr/lib/libflutter_engine.so"
        elif [[ -f "${ROOT_MNT}/usr/lib/libflutter_engine.so.release" ]]; then
            ln -sf libflutter_engine.so.release "${ROOT_MNT}/usr/lib/libflutter_engine.so"
        fi
    fi
fi

# 1d. GUI service launcher (graceful DRM/KMS check + remote wireless observatory debugging)
cat << 'EOF' > "${ROOT_MNT}/usr/local/bin/victoria-gui"
#!/usr/bin/env bash
if [ ! -x "/usr/local/bin/flutter-pi" ]; then
    echo "[WARN] flutter-pi not found at /usr/local/bin/flutter-pi. Running headless." >&2
    exit 0
fi
BUNDLE_DIR="/opt/victoria/gui/build/flutter_assets"
if [ ! -d "$BUNDLE_DIR" ]; then
    echo "[WARN] Flutter assets not found at $BUNDLE_DIR. Running headless." >&2
    exit 0
fi
if [ ! -e "/dev/dri/card0" ] && [ ! -e "/dev/dri/card1" ]; then
    echo "[INFO] No DRM graphics card found. Running headless."
    exit 0
fi
for req_lib in "libgbm.so.1" "libEGL.so.1" "libGLESv2.so.2"; do
    if ! ldconfig -p 2>/dev/null | grep -q "$req_lib"; then
        echo "[WARN] Required graphics library $req_lib not found. Waiting for first-boot installation or running headless." >&2
        exit 0
    fi
done

if [ ! -f "/usr/lib/libflutter_engine.so" ] && [ ! -f "/usr/lib/libflutter_engine.so.debug" ] && [ ! -f "/usr/lib/libflutter_engine.so.release" ] && [ ! -f "${BUNDLE_DIR}/libflutter_engine.so" ]; then
    echo "[WARN] libflutter_engine.so not found. Running headless." >&2
    exit 0
fi
if [ ! -f "/usr/lib/icudtl.dat" ] && [ ! -f "/usr/share/flutter/icudtl.dat" ] && [ ! -f "${BUNDLE_DIR}/icudtl.dat" ]; then
    echo "[WARN] icudtl.dat not found. Running headless." >&2
    exit 0
fi

# Source optional GUI display configuration overrides (e.g. rotation, videomode)
if [ -f "/etc/default/victoria-gui" ]; then
    # shellcheck disable=SC1091
    source "/etc/default/victoria-gui"
fi

# In flutter-pi CLI syntax: flutter-pi [flutter-pi options] <bundle path> [flutter engine options]
PI_OPTS=()
if [ -f "${BUNDLE_DIR}/app.so" ]; then
    PI_OPTS+=(--release)
fi
if [ -n "${VICTORIA_GUI_ROTATION:-}" ]; then
    PI_OPTS+=(-r "$VICTORIA_GUI_ROTATION")
fi
if [ -n "${VICTORIA_GUI_VIDEOMODE:-}" ]; then
    PI_OPTS+=(--videomode "$VICTORIA_GUI_VIDEOMODE")
fi
if [ -n "${VICTORIA_GUI_DIMENSIONS:-}" ]; then
    PI_OPTS+=(-d "$VICTORIA_GUI_DIMENSIONS")
fi

ENGINE_OPTS=()
if [[ "${VICTORIA_OBSERVATORY:-1}" == "1" ]] && [ ! -f "${BUNDLE_DIR}/app.so" ]; then
    ENGINE_OPTS=(--observatory-host=0.0.0.0 --observatory-port=50300)
fi

exec /usr/local/bin/flutter-pi "${PI_OPTS[@]}" "$BUNDLE_DIR" "${ENGINE_OPTS[@]}" "$@"
EOF
chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-gui"

# 1e. Diagnostic log dumper utility
if [[ -f "${REPO_ROOT}/scripts/dump_logs.sh" ]]; then
    cp "${REPO_ROOT}/scripts/dump_logs.sh" "${ROOT_MNT}/usr/local/bin/victoria-dump"
    chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-dump"
fi

# 1f. Shared ALSA profile so speech, music, and the daemon can share one card
if [[ -f "${REPO_ROOT}/scripts/audio_setup.sh" ]]; then
    cp "${REPO_ROOT}/scripts/audio_setup.sh" "${ROOT_MNT}/usr/local/bin/victoria-audio-setup"
    chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-audio-setup"
fi
if [[ -f "${REPO_ROOT}/scripts/audio_hotplug.sh" ]]; then
    cp "${REPO_ROOT}/scripts/audio_hotplug.sh" "${ROOT_MNT}/usr/local/bin/victoria-audio-hotplug"
    chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-audio-hotplug"
fi
if [[ -f "${REPO_ROOT}/scripts/usb_mount.sh" ]]; then
    cp "${REPO_ROOT}/scripts/usb_mount.sh" "${ROOT_MNT}/usr/local/bin/victoria-usb-mount"
    chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-usb-mount"
fi
if [[ -f "${REPO_ROOT}/scripts/victoria_update.sh" ]]; then
    cp "${REPO_ROOT}/scripts/victoria_update.sh" "${ROOT_MNT}/usr/local/bin/victoria-update"
    chmod 755 "${ROOT_MNT}/usr/local/bin/victoria-update"
fi
mkdir -p "${ROOT_MNT}/run/victoria/usb"

# 2. Brain codebase, GUI assets, and scripts
mkdir -p "${ROOT_MNT}/opt/victoria"
cp -r "${REPO_ROOT}/brain" "${ROOT_MNT}/opt/victoria/"
cp -r "${REPO_ROOT}/scripts" "${ROOT_MNT}/opt/victoria/"
if [[ -d "${REPO_ROOT}/gui" ]]; then
    cp -r "${REPO_ROOT}/gui" "${ROOT_MNT}/opt/victoria/"
fi
if [[ -n "$FLUTTER_ASSETS" && -d "$FLUTTER_ASSETS" ]]; then
    mkdir -p "${ROOT_MNT}/opt/victoria/gui/build/flutter_assets"
    cp -r "$FLUTTER_ASSETS"/* "${ROOT_MNT}/opt/victoria/gui/build/flutter_assets/"
    if [[ -f "$(dirname "$FLUTTER_ASSETS")/app.so" ]]; then
        cp "$(dirname "$FLUTTER_ASSETS")/app.so" "${ROOT_MNT}/opt/victoria/gui/build/flutter_assets/app.so"
    elif [[ -f "${REPO_ROOT}/gui/build/flutter_assets/app.so" ]]; then
        cp "${REPO_ROOT}/gui/build/flutter_assets/app.so" "${ROOT_MNT}/opt/victoria/gui/build/flutter_assets/app.so"
    fi
    if [[ -f "${ROOT_MNT}/usr/lib/icudtl.dat" ]]; then
        cp "${ROOT_MNT}/usr/lib/icudtl.dat" "${ROOT_MNT}/opt/victoria/gui/build/flutter_assets/icudtl.dat"
    fi
fi
mkdir -p "${ROOT_MNT}/opt/victoria/models"
if [[ -d "${REPO_ROOT}/models/wake" ]] && compgen -G "${REPO_ROOT}/models/wake/*.onnx" > /dev/null; then
    mkdir -p "${ROOT_MNT}/opt/victoria/models/wake"
    cp -a "${REPO_ROOT}/models/wake/"*.onnx "${ROOT_MNT}/opt/victoria/models/wake/"
    echo "[INFO] Bundled $(find "${ROOT_MNT}/opt/victoria/models/wake" -name '*.onnx' | wc -l) wake word ONNX models"
fi

# 2b. Offline speech stack: aarch64 wheels, whisper/Piper models, soloist
mkdir -p "${ROOT_MNT}/opt/victoria/speech/wheels" "${ROOT_MNT}/opt/victoria/models"
if [[ -n "$SPEECH_BUNDLE_DIR" ]]; then
    if compgen -G "${SPEECH_BUNDLE_DIR}/wheels-aarch64/*.whl" > /dev/null; then
        cp "${SPEECH_BUNDLE_DIR}/wheels-aarch64/"*.whl "${ROOT_MNT}/opt/victoria/speech/wheels/"
    fi
    if [[ -d "${SPEECH_BUNDLE_DIR}/models" ]]; then
        cp -r "${SPEECH_BUNDLE_DIR}/models/." "${ROOT_MNT}/opt/victoria/models/"
    fi
    if [[ -x "${SPEECH_BUNDLE_DIR}/bin/soloist" ]]; then
        cp "${SPEECH_BUNDLE_DIR}/bin/soloist" "${ROOT_MNT}/usr/local/bin/soloist"
        chmod 755 "${ROOT_MNT}/usr/local/bin/soloist"
    fi
    echo "[INFO] Bundled $(find "${ROOT_MNT}/opt/victoria/speech/wheels" -name '*.whl' | wc -l) speech wheels"
fi

# 2c. Offline LLM: llama.cpp server and GGUF model
if [[ -n "$LLM_BUNDLE_DIR" ]]; then
    mkdir -p "${ROOT_MNT}/opt/victoria/llm/bin" "${ROOT_MNT}/opt/victoria/llm/lib" \
        "${ROOT_MNT}/opt/victoria/models/llm"
    cp "${LLM_BUNDLE_DIR}/bin/llama-server" "${ROOT_MNT}/opt/victoria/llm/bin/llama-server"
    chmod 755 "${ROOT_MNT}/opt/victoria/llm/bin/llama-server"
    if compgen -G "${LLM_BUNDLE_DIR}/lib/*.so*" > /dev/null; then
        cp -a "${LLM_BUNDLE_DIR}/lib/." "${ROOT_MNT}/opt/victoria/llm/lib/"
    fi
    if [[ -d "${LLM_BUNDLE_DIR}/licenses" ]]; then
        mkdir -p "${ROOT_MNT}/opt/victoria/llm/licenses"
        cp -a "${LLM_BUNDLE_DIR}/licenses/." "${ROOT_MNT}/opt/victoria/llm/licenses/"
    fi
    cp "${LLM_BUNDLE_DIR}/models/"*.gguf "${ROOT_MNT}/opt/victoria/models/llm/"
    echo "[INFO] Bundled local LLM ($(du -sh "${ROOT_MNT}/opt/victoria/models/llm" | cut -f1))"
fi

# 3. Appliance configuration (/etc/victoria/victoria.toml)
mkdir -p "${ROOT_MNT}/etc/victoria"
CONFIG_DEST="${ROOT_MNT}/etc/victoria/victoria.toml"
cp "${REPO_ROOT}/victoria.example.toml" "$CONFIG_DEST"

# Update language in config
sed -i "s/language = \"vi\"/language = \"${DEFAULT_LANG}\"/g" "$CONFIG_DEST"
sed -i "s/default_language = \"vi\"/default_language = \"${DEFAULT_LANG}\"/g" "$CONFIG_DEST"

# Prefer the bundled local model; cloud providers remain fallbacks
if [[ -n "$LLM_BUNDLE_DIR" ]]; then
    sed -i 's/^default_provider = "gemini"/default_provider = "local"/' "$CONFIG_DEST"
    sed -i 's#base_url = "http://localhost:11434/v1"#base_url = "http://127.0.0.1:11434/v1"#' "$CONFIG_DEST"
fi

# Leave auth_token = "" so victoria-firstboot generates a unique per-device token.

# Inject build-time Spotify Soloist configuration if provided
mkdir -p "${ROOT_MNT}/etc/default"
{
    printf 'SOLOIST_DEVICE_NAME=%s\n' "${SPOTIFY_DEVICE_NAME:-Victoria}"
    if [[ -n "$SPOTIFY_SOLOIST_API_KEY" ]]; then
        printf 'SOLOIST_API_KEY=%s\n' "$SPOTIFY_SOLOIST_API_KEY"
    fi
} > "${ROOT_MNT}/etc/default/soloist"
chmod 600 "${ROOT_MNT}/etc/default/soloist"
chown 1000:1000 "${ROOT_MNT}/etc/default/soloist"
if [[ -n "$SPOTIFY_SOLOIST_API_KEY" || -n "$SPOTIFY_DEVICE_NAME" ]]; then
    echo "[INFO] Applying build-time Spotify Soloist configuration..."
    SPOTIFY_SOLOIST_API_KEY="$SPOTIFY_SOLOIST_API_KEY" \
    SPOTIFY_DEVICE_NAME="$SPOTIFY_DEVICE_NAME" \
    python3 - "$CONFIG_DEST" <<'PY'
import os
import re
import sys

path = sys.argv[1]
updates = {
    "soloist_api_key": os.environ.get("SPOTIFY_SOLOIST_API_KEY", "").strip(),
    "device_name": os.environ.get("SPOTIFY_DEVICE_NAME", "").strip(),
}
updates = {k: v for k, v in updates.items() if v}

def toml_quote(val: str) -> str:
    return '"' + val.replace("\\", "\\\\").replace('"', '\\"') + '"'

with open(path, "r", encoding="utf-8") as f:
    lines = f.readlines()

out = []
in_spotify = False
seen = set()
for line in lines:
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        if in_spotify:
            for k, v in updates.items():
                if k not in seen:
                    out.append(f"{k} = {toml_quote(v)}\n")
        in_spotify = stripped == "[spotify]"
        out.append(line)
        continue
    if in_spotify:
        matched = False
        for k, v in updates.items():
            if re.match(rf"^{re.escape(k)}\s*=", stripped):
                out.append(f"{k} = {toml_quote(v)}\n")
                seen.add(k)
                matched = True
                break
        if matched:
            continue
    out.append(line)

if in_spotify:
    for k, v in updates.items():
        if k not in seen:
            out.append(f"{k} = {toml_quote(v)}\n")

with open(path, "w", encoding="utf-8") as f:
    f.writelines(out)
PY
fi

# Keep /etc/victoria traversable by webhost for webhost-nginx.conf while
# restricting victoria.toml secrets to 0600.
chmod 755 "${ROOT_MNT}/etc/victoria"
chmod 600 "$CONFIG_DEST"

# 4. Provision dedicated unprivileged appliance user
echo "[INFO] Provisioning dedicated 'victoria' system user..."
if [[ -n "$APPLIANCE_PASS" ]]; then
    USER_HASH=$(openssl passwd -6 "$APPLIANCE_PASS")
else
    # Default appliance password is 'victoria'
    USER_HASH='$6$victoria$QMZUEEgg4A3J33TfB7gJuC4KxKfbEo2UhLFyHq7/EIeSWqrs/4XVohfjK8iIbDbXxknniTfnx94ImtvAJwF3D.'
fi

existing_user="$(awk -F: '$3 == 1000 { print $1; exit }' "${ROOT_MNT}/etc/passwd")"
if [[ -n "$existing_user" && "$existing_user" != "victoria" ]]; then
    echo "[INFO] Renaming uid 1000 user '${existing_user}' to 'victoria'..."
    sed -i "s/^${existing_user}:/victoria:/" "${ROOT_MNT}/etc/passwd" "${ROOT_MNT}/etc/shadow"
    sed -i "s/\\b${existing_user}\\b/victoria/g" "${ROOT_MNT}/etc/group"
    sed -i "s|^victoria:\\([^:]*\\):\\([^:]*\\):\\([^:]*\\):\\([^:]*\\):[^:]*:|victoria:\\1:\\2:\\3:\\4:/home/victoria:|" "${ROOT_MNT}/etc/passwd"
    if [[ -d "${ROOT_MNT}/home/${existing_user}" && ! -e "${ROOT_MNT}/home/victoria" ]]; then
        mv "${ROOT_MNT}/home/${existing_user}" "${ROOT_MNT}/home/victoria"
    fi
fi

if ! grep -q "^victoria:" "${ROOT_MNT}/etc/passwd"; then
    echo "victoria:x:1000:1000:Victoria Appliance User:/home/victoria:/bin/bash" >> "${ROOT_MNT}/etc/passwd"
    echo "victoria:x:1000:" >> "${ROOT_MNT}/etc/group"
    echo "victoria:${USER_HASH}:19000:0:99999:7:::" >> "${ROOT_MNT}/etc/shadow"
else
    sed -i "s|^victoria:[^:]*:|victoria:${USER_HASH}:|" "${ROOT_MNT}/etc/shadow"
fi
for grp in sudo audio video render input gpio dialout tty netdev; do
    if grep -q "^${grp}:" "${ROOT_MNT}/etc/group" && ! grep -Eq "^${grp}:.*\\bvictoria\\b" "${ROOT_MNT}/etc/group"; then
        sed -i "s/^${grp}:.*/&,victoria/" "${ROOT_MNT}/etc/group"
        sed -i "s/:,victoria/:victoria/" "${ROOT_MNT}/etc/group"
    fi
done

# A renamed uid 1000 account keeps its original login shell, which on newer
# base images is nologin and makes sshd refuse every session.
sed -i "s|^victoria:\([^:]*\):\([^:]*\):\([^:]*\):\([^:]*\):[^:]*:[^:]*$|victoria:\1:\2:\3:\4:/home/victoria:/bin/bash|" "${ROOT_MNT}/etc/passwd"
mkdir -p "${ROOT_MNT}/home/victoria/.config/victoria"
chown -R 1000:1000 "${ROOT_MNT}/home/victoria" "${ROOT_MNT}/opt/victoria" "${ROOT_MNT}/etc/victoria"
chmod 755 "${ROOT_MNT}/etc/victoria"
chmod 600 "$CONFIG_DEST"
chmod 700 "${ROOT_MNT}/home/victoria/.config/victoria"

# Pre-create SSH drop-in files owned by victoria so WebHostManager can update SFTP keys under NoNewPrivileges
mkdir -p "${ROOT_MNT}/etc/ssh/sshd_config.d"
touch "${ROOT_MNT}/etc/ssh/victoria_webhost_keys" "${ROOT_MNT}/etc/ssh/sshd_config.d/99-victoria-webhost.conf"
chown 1000:1000 "${ROOT_MNT}/etc/ssh/victoria_webhost_keys" "${ROOT_MNT}/etc/ssh/sshd_config.d/99-victoria-webhost.conf"
chmod 644 "${ROOT_MNT}/etc/ssh/victoria_webhost_keys" "${ROOT_MNT}/etc/ssh/sshd_config.d/99-victoria-webhost.conf"

# Configure passwordless sudo for victoria user for seamless debugging
mkdir -p "${ROOT_MNT}/etc/sudoers.d"
echo "victoria ALL=(ALL) NOPASSWD: ALL" > "${ROOT_MNT}/etc/sudoers.d/010_victoria-nopasswd"
chmod 440 "${ROOT_MNT}/etc/sudoers.d/010_victoria-nopasswd"

# Allow the appliance UI to manage Wi-Fi without escalating privileges
mkdir -p "${ROOT_MNT}/etc/polkit-1/rules.d"
cat << 'EOF' > "${ROOT_MNT}/etc/polkit-1/rules.d/50-victoria-network.rules"
polkit.addRule(function(action, subject) {
    if (action.id.indexOf("org.freedesktop.NetworkManager.") === 0 &&
        subject.user === "victoria") {
        return polkit.Result.YES;
    }
});
EOF
chmod 644 "${ROOT_MNT}/etc/polkit-1/rules.d/50-victoria-network.rules"

# Allow victoria-brain to start/stop/restart appliance service units under NoNewPrivileges=true
cat << 'EOF' > "${ROOT_MNT}/etc/polkit-1/rules.d/50-victoria-systemd.rules"
polkit.addRule(function(action, subject) {
    if (action.id === "org.freedesktop.systemd1.manage-units" &&
        subject.user === "victoria") {
        var unit = action.lookup("unit");
        if (unit === "victoria-kodi.service" ||
            unit === "victoria-webhost.service" ||
            unit === "soloist.service" ||
            unit === "victoria-audio-hotplug.service" ||
            unit === "victoria-llm.service" ||
            unit === "victoria-update.service" ||
            unit === "victoria-nas-sync.service" ||
            unit === "ssh.service" ||
            unit === "smbd.service" ||
            unit === "nmbd.service") {
            return polkit.Result.YES;
        }
    }
});
EOF
chmod 644 "${ROOT_MNT}/etc/polkit-1/rules.d/50-victoria-systemd.rules"

# Mask getty on tty1 so systemd never claims tty1 or terminates the GUI kiosk service
ln -sf /dev/null "${ROOT_MNT}/etc/systemd/system/getty@tty1.service"

# Silence kernel printk and systemd status lines on tty1 during boot and service switches,
# while persisting kernel and service logs to disk.
mkdir -p "${ROOT_MNT}/etc/sysctl.d" "${ROOT_MNT}/etc/systemd/system.conf.d" "${ROOT_MNT}/etc/systemd/journald.conf.d" "${ROOT_MNT}/var/log/victoria"
cat << 'EOF' > "${ROOT_MNT}/etc/sysctl.d/99-victoria-quiet.conf"
kernel.printk = 0 4 1 7
EOF
cat << 'EOF' > "${ROOT_MNT}/etc/systemd/system.conf.d/99-victoria-quiet.conf"
[Manager]
ShowStatus=no
EOF
cat << 'EOF' > "${ROOT_MNT}/etc/systemd/journald.conf.d/99-victoria.conf"
[Journal]
Storage=persistent
SystemMaxUse=128M
ForwardToConsole=no
EOF

cat << 'EOF' > "${ROOT_MNT}/etc/systemd/system/victoria-bootlog.service"
[Unit]
Description=Victoria Boot Log Archiver
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'mkdir -p /var/log/victoria && dmesg -T > /var/log/victoria/dmesg.log 2>/dev/null || dmesg > /var/log/victoria/dmesg.log; journalctl -b --no-pager > /var/log/victoria/boot.log 2>/dev/null || true'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
ln -sf /etc/systemd/system/victoria-bootlog.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-bootlog.service"

# Configure automatic console login for victoria user on tty2 (virtual console)
mkdir -p "${ROOT_MNT}/etc/systemd/system/getty@tty2.service.d"
cat << 'EOF' > "${ROOT_MNT}/etc/systemd/system/getty@tty2.service.d/autologin.conf"
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin victoria --noclear %I $TERM
EOF
chmod 644 "${ROOT_MNT}/etc/systemd/system/getty@tty2.service.d/autologin.conf"

# Optional SSH authorized keys installation
if [[ -n "$SSH_KEY_PATH" && -f "$SSH_KEY_PATH" ]]; then
    echo "[INFO] Installing authorized SSH key for victoria user..."
    mkdir -p "${ROOT_MNT}/home/victoria/.ssh"
    cp "$SSH_KEY_PATH" "${ROOT_MNT}/home/victoria/.ssh/authorized_keys"
    chmod 700 "${ROOT_MNT}/home/victoria/.ssh"
    chmod 600 "${ROOT_MNT}/home/victoria/.ssh/authorized_keys"
    chown -R 1000:1000 "${ROOT_MNT}/home/victoria/.ssh"
fi

# Udev rules for unprivileged hardware access
mkdir -p "${ROOT_MNT}/etc/udev/rules.d"
cat << 'EOF' > "${ROOT_MNT}/etc/udev/rules.d/99-victoria-hardware.rules"
KERNEL=="event*", SUBSYSTEM=="input", MODE="0660", GROUP="input"
KERNEL=="card*", SUBSYSTEM=="drm", MODE="0660", GROUP="video"
KERNEL=="renderD*", SUBSYSTEM=="drm", MODE="0660", GROUP="render"
KERNEL=="tty[0-9]*", MODE="0660", GROUP="tty"
SUBSYSTEM=="sound", MODE="0660", GROUP="audio"
SUBSYSTEM=="sound", ACTION=="add|remove", KERNEL=="card[0-9]*", TEST=="/run/victoria-audio-ready", TAG+="systemd", ENV{SYSTEMD_WANTS}+="victoria-audio-hotplug.service"
SUBSYSTEM=="block", ACTION=="add|remove", ENV{ID_BUS}=="usb", ENV{DEVTYPE}=="partition", RUN+="/usr/local/bin/victoria-usb-mount --request"
EOF

# 4b. Inject and unpack bundled offline deb packages if available
if [[ -n "$EXTRA_DEBS_DIR" && -d "$EXTRA_DEBS_DIR" ]]; then
    echo "[INFO] Injecting offline deb packages from: $EXTRA_DEBS_DIR"
    mkdir -p "${ROOT_MNT}/opt/victoria/packages"
    for deb in "$EXTRA_DEBS_DIR"/*.deb; do
        if [[ -f "$deb" ]]; then
            dpkg -x "$deb" "${ROOT_MNT}" 2>/dev/null || true
            cp "$deb" "${ROOT_MNT}/opt/victoria/packages/"
        fi
    done
fi

# 4c. Pre-install graphics, audio, and hardware libraries directly into rootfs via chroot
QEMU_STATIC=""
if [[ -x /usr/bin/qemu-aarch64-static ]]; then
    QEMU_STATIC="/usr/bin/qemu-aarch64-static"
fi

can_run_arm64=false
if [[ "$(uname -m)" == "aarch64" ]]; then
    can_run_arm64=true
elif [[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
    can_run_arm64=true
fi

if [[ "$can_run_arm64" != "true" ]]; then
    if ! mountpoint -q /proc/sys/fs/binfmt_misc 2>/dev/null; then
        mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
    fi
    if command -v update-binfmts &> /dev/null; then
        update-binfmts --enable qemu-aarch64 &> /dev/null || true
    fi
    if command -v systemctl &> /dev/null; then
        systemctl restart systemd-binfmt &> /dev/null || true
    fi
    if [[ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
        can_run_arm64=true
    fi
fi

if [[ "$can_run_arm64" == "true" ]]; then
    echo "[INFO] ARM64 execution available. Pre-installing GUI and system runtime packages..."
    if [[ -n "$QEMU_STATIC" ]]; then
        cp "$QEMU_STATIC" "${ROOT_MNT}/usr/bin/qemu-aarch64-static"
    fi
    mkdir -p "${ROOT_MNT}/dev" "${ROOT_MNT}/dev/pts" "${ROOT_MNT}/proc" "${ROOT_MNT}/sys"
    mount --bind /dev "${ROOT_MNT}/dev"
    mount --bind /dev/pts "${ROOT_MNT}/dev/pts"
    mount --bind /proc "${ROOT_MNT}/proc"
    mount --bind /sys "${ROOT_MNT}/sys"
    if [[ -f /etc/resolv.conf ]]; then
        cp -L /etc/resolv.conf "${ROOT_MNT}/etc/resolv.conf" 2>/dev/null || true
    fi

    if ! DEBIAN_FRONTEND=noninteractive chroot "${ROOT_MNT}" apt-get update -qq; then
        echo "[WARN] apt-get update failed inside the image rootfs; using existing package lists." >&2
    fi
    if ! DEBIAN_FRONTEND=noninteractive chroot "${ROOT_MNT}" apt-get install -y --no-install-recommends \
        libgbm1 \
        libdrm2 \
        libegl1 \
        libegl-mesa0 \
        libgles2 \
        libgl1 \
        libgl1-mesa-dri \
        libvulkan1 \
        libgstreamer1.0-0 \
        libgstreamer-plugins-base1.0-0 \
        libinput10 \
        libxkbcommon0 \
        libgudev-1.0-0 \
        fontconfig \
        fonts-noto-cjk \
        alsa-utils \
        usbutils \
        poppler-utils \
        rfkill \
        network-manager \
        python3-requests \
        python3-venv \
        python3-pip \
        espeak-ng \
        libgomp1 \
        libpulse0 \
        pulseaudio \
        pulseaudio-utils \
        nginx-light \
        openssh-server \
        samba \
        ffmpeg \
        kodi; then
        echo "[ERROR] Failed to install runtime packages inside the image rootfs." >&2
        exit 1
    fi

    # Disable global user pulseaudio units so only victoria-pulse.service runs.
    rm -f "${ROOT_MNT}/etc/systemd/user/default.target.wants/pulseaudio.service" \
          "${ROOT_MNT}/etc/systemd/user/sockets.target.wants/pulseaudio.socket"

    # Preserve downloaded deb packages in host build cache
    mkdir -p "${CACHE_DIR}/debs"
    cp "${ROOT_MNT}/var/cache/apt/archives/"*.deb "${CACHE_DIR}/debs/" 2>/dev/null || true

    DEBIAN_FRONTEND=noninteractive chroot "${ROOT_MNT}" ldconfig 2>/dev/null || true
    chroot "${ROOT_MNT}" /bin/sh -c 'id webhost >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /srv/victoria/www --shell /usr/sbin/nologin webhost'
    mkdir -p "${ROOT_MNT}/srv/victoria/www/html"
    chown root:root "${ROOT_MNT}/srv/victoria/www"
    chmod 755 "${ROOT_MNT}/srv/victoria/www"
    chroot "${ROOT_MNT}" chown -R webhost:webhost /srv/victoria/www/html
    mkdir -p "${ROOT_MNT}/srv/victoria/nas"
    chroot "${ROOT_MNT}" chown -R 1000:1000 /srv/victoria/nas
    if [[ -f "${ROOT_MNT}/etc/samba/smb.conf" ]] && ! grep -q "victoria-shares.conf" "${ROOT_MNT}/etc/samba/smb.conf"; then
        printf '\ninclude = /etc/samba/victoria-shares.conf\n' >> "${ROOT_MNT}/etc/samba/smb.conf"
    fi
    chroot "${ROOT_MNT}" systemctl disable smbd nmbd nginx 2>/dev/null || true

    umount -l "${ROOT_MNT}/sys" 2>/dev/null || true
    umount -l "${ROOT_MNT}/proc" 2>/dev/null || true
    umount -l "${ROOT_MNT}/dev/pts" 2>/dev/null || true
    umount -l "${ROOT_MNT}/dev" 2>/dev/null || true
    if [[ -n "$QEMU_STATIC" ]]; then
        rm -f "${ROOT_MNT}/usr/bin/qemu-aarch64-static"
    fi
else
    echo "[WARN] No ARM64 execution support (qemu-aarch64-static or binfmt_misc)." >&2
    echo "[WARN] Install 'qemu-user-binfmt' on current Ubuntu, or 'qemu-user-static binfmt-support' on older releases." >&2
fi

# 5. Systemd services
echo "[INFO] Installing and enabling systemd services..."
mkdir -p "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants"
if [[ -d "${REPO_ROOT}/systemd" ]]; then
    cp "${REPO_ROOT}/systemd/"*.service "${ROOT_MNT}/etc/systemd/system/"
    if [[ -f "${REPO_ROOT}/systemd/pulse.pa" ]]; then
        cp "${REPO_ROOT}/systemd/pulse.pa" "${ROOT_MNT}/etc/victoria/pulse.pa"
        chmod 644 "${ROOT_MNT}/etc/victoria/pulse.pa"
    fi
    ln -sf /etc/systemd/system/victoria-splash.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-splash.service"
    ln -sf /etc/systemd/system/victoria-audio.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-audio.service"
    ln -sf /etc/systemd/system/victoria-pulse.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-pulse.service"
    ln -sf /etc/systemd/system/victoria-daemon.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-daemon.service"
    ln -sf /etc/systemd/system/victoria-brain.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-brain.service"
    ln -sf /etc/systemd/system/victoria-gui.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-gui.service"
    ln -sf /etc/systemd/system/soloist.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/soloist.service"
    ln -sf /etc/systemd/system/victoria-nas-sync.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-nas-sync.service"
    if [[ -n "$LLM_BUNDLE_DIR" ]]; then
        ln -sf /etc/systemd/system/victoria-llm.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-llm.service"
    fi
fi

# 5b. The USB audio hot-plug path is required for the appliance image.
for path in \
    usr/local/bin/victoria-audio-setup \
    usr/local/bin/victoria-audio-hotplug \
    etc/systemd/system/victoria-audio-hotplug.service; do
    if [[ ! -e "${ROOT_MNT}/${path}" ]]; then
        echo "[ERROR] Missing ${path} in the appliance image." >&2
        exit 1
    fi
done
if ! grep -q "victoria-audio-hotplug" "${ROOT_MNT}/etc/udev/rules.d/99-victoria-hardware.rules"; then
    echo "[ERROR] Missing the audio hot-plug udev rule." >&2
    exit 1
fi

# 6. First-boot automated initialization service
FIRSTBOOT_SCRIPT="${ROOT_MNT}/opt/victoria/firstboot_setup.sh"
cat << 'EOF' > "$FIRSTBOOT_SCRIPT"
#!/usr/bin/env bash
set +e
echo "[INFO] Running Victoria first-boot initialization..."
# Bring the radio up before the offline package work below, which takes minutes
# on a Pi 4 and used to hold Wi-Fi back until it finished.
rfkill unblock wifi 2>/dev/null || true
rfkill unblock all 2>/dev/null || true
if command -v nmcli 1>/dev/null 2>&1; then
    systemctl enable --now NetworkManager.service 2>/dev/null || true
    nmcli radio wifi on 2>/dev/null || true
    nmcli connection reload 2>/dev/null || true
    for _ in {1..8}; do
        if nmcli -t -f STATE g 2>/dev/null | grep -q "^connected"; then
            echo "[INFO] Network connection established."
            break
        fi
        nmcli connection up preconfigured 2>/dev/null || true
        sleep 2
    done
fi
if [ ! -d "/opt/victoria/venv" ]; then
    python3 -m venv /opt/victoria/venv 2>/dev/null || true
fi
if [ -x "/opt/victoria/venv/bin/pip" ]; then
    echo "[INFO] Installing offline speech stack into /opt/victoria/venv"
    if compgen -G "/opt/victoria/speech/wheels/*.whl" > /dev/null; then
        WHEEL_ARGS=()
        for wheel in /opt/victoria/speech/wheels/*.whl; do
            WHEEL_ARGS+=("$wheel")
        done
        /opt/victoria/venv/bin/pip install --no-index --no-deps "${WHEEL_ARGS[@]}" 2>/dev/null || \
            echo "[WARN] Some offline wheels failed to install; speech engines may be incomplete."
    else
        echo "[WARN] No offline wheels bundled; installing brain without speech extras."
    fi
    if [ -f "/opt/victoria/brain/pyproject.toml" ]; then
        /opt/victoria/venv/bin/pip install --no-index --no-build-isolation \
            --find-links /opt/victoria/speech/wheels \
            -e /opt/victoria/brain/ 2>/dev/null || true
    fi
fi
if ls /opt/victoria/packages/*.deb 1> /dev/null 2>&1; then
    echo "[INFO] Installing bundled offline deb packages..."
    dpkg -i --force-depends /opt/victoria/packages/*.deb 2>/dev/null || true
    ldconfig 2>/dev/null || true
fi

if ! ldconfig -p 2>/dev/null | grep -q "libEGL.so.1"; then
    echo "[INFO] Required graphics libraries missing. Attempting to install via apt..."
    DEBIAN_FRONTEND=noninteractive apt-get update -qq 2>/dev/null || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        libgbm1 libdrm2 libegl1 libegl-mesa0 libgles2 libgl1 libgl1-mesa-dri libvulkan1 \
        libgstreamer1.0-0 libgstreamer-plugins-base1.0-0 libinput10 libxkbcommon0 \
        libgudev-1.0-0 fontconfig alsa-utils 2>/dev/null || true
fi
if grep -q 'auth_token = ""' /etc/victoria/victoria.toml 2>/dev/null; then
    NEW_IPC_TOKEN=$(openssl rand -hex 16 2>/dev/null || tr -dc 'a-f0-9' < /dev/urandom | head -c 32)
    sed -i "s/auth_token = \"\"/auth_token = \"${NEW_IPC_TOKEN}\"/g" /etc/victoria/victoria.toml
fi
timedatectl set-timezone Asia/Ho_Chi_Minh 2>/dev/null || true
systemctl restart systemd-timesyncd 2>/dev/null || true
if [ -x "/usr/local/bin/victoria-audio-setup" ]; then
    /usr/local/bin/victoria-audio-setup --force || true
fi
touch /run/victoria-audio-ready 2>/dev/null || true
systemctl restart victoria-pulse.service victoria-daemon.service victoria-brain.service soloist.service 2>/dev/null || true
if [ -x "/usr/local/bin/victoria-dump" ]; then
    /usr/local/bin/victoria-dump 2>/dev/null || true
fi
systemctl disable victoria-firstboot.service 2>/dev/null || true
echo "[INFO] First-boot service initialization complete."
EOF
chmod 755 "$FIRSTBOOT_SCRIPT"

FIRSTBOOT_UNIT="${ROOT_MNT}/etc/systemd/system/victoria-firstboot.service"
cat << 'EOF' > "$FIRSTBOOT_UNIT"
[Unit]
Description=Victoria Assistant First Boot Initializer
After=network.target NetworkManager.service
Wants=NetworkManager.service

[Service]
Type=oneshot
ExecStart=/opt/victoria/firstboot_setup.sh
RemainAfterExit=yes
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
ln -sf /etc/systemd/system/victoria-firstboot.service "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/victoria-firstboot.service"

# Step 7: Pre-configure headless networking & host settings
echo "[INFO] Configuring headless networking and hostname..."

# Enable SSH service by default for wireless debugging
if [[ "$ENABLE_SSH" == true ]]; then
    touch "${BOOT_MNT}/ssh"
    touch "${BOOT_MNT}/ssh.txt"
fi

# The victoria user is provisioned in the rootfs; mask the OS first-run user
# service and remove seeded credentials so it cannot conflict on boot.
rm -f "${BOOT_MNT}/userconf.txt" "${BOOT_MNT}/userconf"
ln -sf /dev/null "${ROOT_MNT}/etc/systemd/system/userconfig.service"
rm -f "${ROOT_MNT}/etc/systemd/system/multi-user.target.wants/userconfig.service"
rm -f "${ROOT_MNT}/etc/systemd/system/sysinit.target.wants/userconfig.service"

# Set hostname
echo "$APPLIANCE_HOSTNAME" > "${ROOT_MNT}/etc/hostname"
if [[ -f "${ROOT_MNT}/etc/hosts" ]]; then
    sed -i "s/127\.0\.1\.1.*/127.0.1.1\t${APPLIANCE_HOSTNAME}/g" "${ROOT_MNT}/etc/hosts" || true
fi

# Set timezone (default Asia/Ho_Chi_Minh)
echo "Asia/Ho_Chi_Minh" > "${ROOT_MNT}/etc/timezone"
ln -sf /usr/share/zoneinfo/Asia/Ho_Chi_Minh "${ROOT_MNT}/etc/localtime"

# NetworkManager ignores the country= line in wpa_supplicant.conf, and an
# unset regdomain limits scanning to a narrow channel set, which slows the
# first association. Set it on the kernel command line instead.
if [[ -f "${BOOT_MNT}/cmdline.txt" ]]; then
    if ! grep -q "ieee80211_regdom" "${BOOT_MNT}/cmdline.txt"; then
        sed -i "1s|\$| cfg80211.ieee80211_regdom=${WIFI_COUNTRY:-VN}|" "${BOOT_MNT}/cmdline.txt"
    fi
    # Route console off tty1 and suppress kernel/systemd boot logs on the HDMI display
    sed -i 's/\bconsole=tty1\b/console=tty3/g' "${BOOT_MNT}/cmdline.txt"
    for flag in quiet "loglevel=0" "logo.nologo" "vt.global_cursor_default=0" "systemd.show_status=0" "rd.systemd.show_status=false"; do
        if ! grep -qw "$flag" "${BOOT_MNT}/cmdline.txt"; then
            sed -i "1s|\$| ${flag}|" "${BOOT_MNT}/cmdline.txt"
        fi
    done
fi

# NetworkManager & wpa_supplicant Wi-Fi configuration (Bookworm / Trixie)
if [[ -n "$WIFI_SSID" ]]; then
    echo "[INFO] Pre-configuring NetworkManager Wi-Fi profile for SSID: $WIFI_SSID (country: $WIFI_COUNTRY)"
    NM_DIR="${ROOT_MNT}/etc/NetworkManager/system-connections"
    mkdir -p "$NM_DIR"
    NM_CONF="${NM_DIR}/preconfigured.nmconnection"
    cat << EOF > "$NM_CONF"
[connection]
id=preconfigured
uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || echo "a1b2c3d4-e5f6-7890-abcd-ef1234567890")
type=wifi
autoconnect=true
autoconnect-priority=100

[wifi]
mode=infrastructure
ssid=${WIFI_SSID}

[wifi-security]
auth-alg=open
key-mgmt=wpa-psk
psk=${WIFI_PASS}

[ipv4]
method=auto

[ipv6]
addr-gen-mode=default
method=auto
EOF
    chmod 600 "$NM_CONF"

    # Pre-seed wpa_supplicant.conf in boot partition and /etc/wpa_supplicant for regulatory domain & firstboot migration
    WPA_CONF="${ROOT_MNT}/etc/wpa_supplicant/wpa_supplicant.conf"
    mkdir -p "${ROOT_MNT}/etc/wpa_supplicant"
    cat << EOF > "$WPA_CONF"
ctrl_interface=DIR=/var/run/wpa_supplicant GROUP=netdev
update_config=1
country=${WIFI_COUNTRY:-VN}

network={
    ssid="${WIFI_SSID}"
    psk="${WIFI_PASS}"
    key_mgmt=WPA-PSK
}
EOF
    chmod 600 "$WPA_CONF"
    cp "$WPA_CONF" "${BOOT_MNT}/wpa_supplicant.conf" 2>/dev/null || true
fi

# Sync files to disk
sync

# Step 7: Unmount partitions and detach loopback
echo "[INFO] Unmounting partitions cleanly..."
umount "$BOOT_MNT"
umount "$ROOT_MNT"
losetup -d "$LOOP_DEV"
LOOP_DEV=""

# Step 8: Package final image
echo "[INFO] Generating final output image: $OUTPUT_FILE"
mkdir -p "$(dirname "$OUTPUT_FILE")"

if [[ "$OUTPUT_FILE" =~ \.xz$ ]]; then
    echo "[INFO] Compressing output with multi-threaded xz (-T0)..."
    xz -T0 -v -c "$WORK_IMG" > "$OUTPUT_FILE"
else
    mv "$WORK_IMG" "$OUTPUT_FILE"
fi

# Compute SHA-256 checksum
SHA_FILE="${OUTPUT_FILE}.sha256"
sha256sum "$OUTPUT_FILE" > "$SHA_FILE"

FINAL_SIZE=$(du -h "$OUTPUT_FILE" | cut -f1)
echo "[INFO] Appliance image build complete: $OUTPUT_FILE ($FINAL_SIZE)"
echo "[INFO] SHA-256 checksum generated at $SHA_FILE"
