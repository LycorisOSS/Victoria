#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Atomic app-layer OTA updater for Victoria appliances.
# Preserves /etc/victoria/victoria.toml, /opt/victoria/victoria.db, and /opt/victoria/models.

set -euo pipefail

OTA_ROOT="${VICTORIA_OTA_ROOT:-/}"
OTA_ROOT="${OTA_ROOT%/}"
SKIP_SYSTEMCTL="${VICTORIA_OTA_SKIP_SYSTEMCTL:-0}"
HEALTHCHECK_CMD="${VICTORIA_OTA_HEALTHCHECK_CMD:-}"
OTA_REPO="${VICTORIA_OTA_REPO:-LycorisOSS/Victoria}"
OTA_TAG="${VICTORIA_OTA_TAG:-latest}"
BUNDLE_SRC="${VICTORIA_OTA_BUNDLE:-}"
SHA256_SRC="${VICTORIA_OTA_SHA256:-}"
USB_DIR="${VICTORIA_OTA_USB_DIR:-/run/victoria/usb}"
FROM_USB=0

rpath() {
    local rel="${1#/}"
    if [[ -z "$OTA_ROOT" ]]; then
        printf '/%s' "$rel"
    else
        printf '%s/%s' "$OTA_ROOT" "$rel"
    fi
}

usage() {
    cat <<'EOF'
Usage: victoria-update [options]

Options:
  --bundle <path-or-url>   Local .tar.xz bundle or http(s) URL
  --sha256 <path-or-hex>   SHA-256 hex digest, .sha256 file, or http(s) URL
  --usb [dir]              Detect update bundle in USB root (default: /run/victoria/usb)
  --repo <owner/repo>      GitHub repo for release downloads (default: LycorisOSS/Victoria)
  --tag <tag|latest>       Release tag to fetch (default: latest)
  -h, --help               Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --bundle) BUNDLE_SRC="${2:-}"; shift 2 ;;
        --sha256) SHA256_SRC="${2:-}"; shift 2 ;;
        --usb)
            FROM_USB=1
            if [[ -n "${2:-}" && "${2:0:1}" != "-" ]]; then
                USB_DIR="$2"
                shift 2
            else
                shift 1
            fi
            ;;
        --repo) OTA_REPO="${2:-}"; shift 2 ;;
        --tag) OTA_TAG="${2:-}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[ERROR] Unknown option: $1" >&2; exit 2 ;;
    esac
done

RELEASES_DIR="$(rpath "opt/victoria/releases")"
STAGING_DIR="${RELEASES_DIR}/.staging-$$"
BACKUP_DIR=""
UPDATE_SUCCEEDED=0
CURRENT_LINK="$(rpath "opt/victoria/current")"

cleanup() {
    rm -rf "$STAGING_DIR"
    if [[ "$UPDATE_SUCCEEDED" == "1" && -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
        rm -rf "$BACKUP_DIR"
    fi
}
trap cleanup EXIT

mkdir -p "$STAGING_DIR"

detect_usb_bundle() {
    local dir="$1"
    [[ -d "$dir" ]] || return 1
    local candidate=""
    if [[ -f "${dir}/victoria-ota-arm64.tar.xz" && ! -L "${dir}/victoria-ota-arm64.tar.xz" ]]; then
        candidate="${dir}/victoria-ota-arm64.tar.xz"
    else
        local f
        for f in "${dir}"/victoria-ota-*.tar.xz; do
            [[ -f "$f" && ! -L "$f" ]] || continue
            candidate="$f"
            break
        done
    fi
    [[ -n "$candidate" ]] || return 1
    BUNDLE_SRC="$candidate"
    if [[ -z "$SHA256_SRC" && -f "${candidate}.sha256" && ! -L "${candidate}.sha256" ]]; then
        SHA256_SRC="${candidate}.sha256"
    fi
    echo "[INFO] Detected local USB update bundle: ${BUNDLE_SRC}"
    return 0
}

if [[ "$FROM_USB" == "1" ]]; then
    if ! detect_usb_bundle "$USB_DIR"; then
        echo "[ERROR] No Victoria update bundle found in USB root: ${USB_DIR}" >&2
        exit 1
    fi
elif [[ -z "$BUNDLE_SRC" ]]; then
    if ! detect_usb_bundle "$USB_DIR"; then
        if [[ "$OTA_TAG" == "latest" ]]; then
            BASE_URL="https://github.com/${OTA_REPO}/releases/latest/download"
        else
            BASE_URL="https://github.com/${OTA_REPO}/releases/download/${OTA_TAG}"
        fi
        BUNDLE_SRC="${BASE_URL}/victoria-ota-arm64.tar.xz"
        if [[ -z "$SHA256_SRC" ]]; then
            SHA256_SRC="${BASE_URL}/victoria-ota-arm64.tar.xz.sha256"
        fi
    fi
fi

BUNDLE_FILE="${STAGING_DIR}/bundle.tar.xz"
if [[ "$BUNDLE_SRC" == https://* ]]; then
    echo "[INFO] Downloading OTA bundle from ${BUNDLE_SRC}..."
    curl -fsSL "$BUNDLE_SRC" -o "$BUNDLE_FILE"
elif [[ "$BUNDLE_SRC" == http://* ]]; then
    echo "[ERROR] Refusing insecure http:// OTA bundle URL: ${BUNDLE_SRC}" >&2
    exit 1
else
    if [[ ! -f "$BUNDLE_SRC" ]]; then
        echo "[ERROR] OTA bundle not found: ${BUNDLE_SRC}" >&2
        exit 1
    fi
    cp -f "$BUNDLE_SRC" "$BUNDLE_FILE"
fi

if [[ -z "$SHA256_SRC" ]]; then
    echo "[ERROR] Missing --sha256 checksum or URL." >&2
    exit 1
fi

EXPECTED_SHA=""
if [[ "$SHA256_SRC" =~ ^[0-9a-fA-F]{64}$ ]]; then
    EXPECTED_SHA="${SHA256_SRC,,}"
else
    SHA_FILE="${STAGING_DIR}/bundle.sha256"
    if [[ "$SHA256_SRC" == https://* ]]; then
        curl -fsSL "$SHA256_SRC" -o "$SHA_FILE"
    elif [[ "$SHA256_SRC" == http://* ]]; then
        echo "[ERROR] Refusing insecure http:// checksum URL: ${SHA256_SRC}" >&2
        exit 1
    elif [[ -f "$SHA256_SRC" ]]; then
        cp -f "$SHA256_SRC" "$SHA_FILE"
    else
        echo "[ERROR] Checksum file not found: ${SHA256_SRC}" >&2
        exit 1
    fi
    EXPECTED_SHA="$(awk 'NR==1 {print tolower($1)}' "$SHA_FILE")"
fi

if [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
    echo "[ERROR] Invalid SHA-256 digest: ${EXPECTED_SHA}" >&2
    exit 1
fi

ACTUAL_SHA="$(sha256sum "$BUNDLE_FILE" | awk '{print tolower($1)}')"
if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
    echo "[ERROR] SHA-256 mismatch (expected ${EXPECTED_SHA}, got ${ACTUAL_SHA})" >&2
    exit 1
fi
echo "[PASS] SHA-256 verified (${ACTUAL_SHA})"

UNPACK_DIR="${STAGING_DIR}/unpacked"
mkdir -p "$UNPACK_DIR"
tar -xf "$BUNDLE_FILE" -C "$UNPACK_DIR"

for req in manifest.json bin/victoria-daemon brain/victoria_brain; do
    if [[ ! -e "${UNPACK_DIR}/${req}" ]]; then
        echo "[ERROR] Invalid OTA bundle: missing ${req}" >&2
        exit 1
    fi
done

VERSION="$(python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print(str(d.get("version") or "").strip())' "${UNPACK_DIR}/manifest.json" 2>/dev/null || true)"
if [[ -z "$VERSION" ]]; then
    VERSION="$(date -u +%Y%m%d%H%M%S)"
fi
VERSION="${VERSION//\//_}"
if [[ "$VERSION" == "." || "$VERSION" == ".." || "$VERSION" == *".."* ]]; then
    VERSION="$(date -u +%Y%m%d%H%M%S)"
fi

RELEASE_DIR="${RELEASES_DIR}/${VERSION}"
if [[ -e "$RELEASE_DIR" ]]; then
    RELEASE_DIR="${RELEASE_DIR}-$$"
fi
mv "$UNPACK_DIR" "$RELEASE_DIR"

BACKUP_DIR="${RELEASES_DIR}/.backup-$(date -u +%Y%m%d%H%M%S)-$$"
mkdir -p "${BACKUP_DIR}/bin" "${BACKUP_DIR}/opt" "${BACKUP_DIR}/systemd"

snapshot_existing() {
    local bin_dir opt_dir sys_dir
    bin_dir="$(rpath "usr/local/bin")"
    opt_dir="$(rpath "opt/victoria")"
    sys_dir="$(rpath "etc/systemd/system")"

    for b in victoria-daemon victoria-splash flutter-pi victoria-update; do
        if [[ -e "${bin_dir}/${b}" ]]; then
            cp -a "${bin_dir}/${b}" "${BACKUP_DIR}/bin/${b}"
        fi
    done
    if [[ -d "${opt_dir}/brain" ]]; then
        cp -a "${opt_dir}/brain" "${BACKUP_DIR}/opt/brain"
    fi
    if [[ -d "${opt_dir}/models/wake" ]]; then
        mkdir -p "${BACKUP_DIR}/opt/models"
        cp -a "${opt_dir}/models/wake" "${BACKUP_DIR}/opt/models/wake"
    fi
    if [[ -d "${opt_dir}/scripts" ]]; then
        cp -a "${opt_dir}/scripts" "${BACKUP_DIR}/opt/scripts"
    fi
    if [[ -d "${opt_dir}/gui/build/flutter_assets" ]]; then
        mkdir -p "${BACKUP_DIR}/opt/gui/build"
        cp -a "${opt_dir}/gui/build/flutter_assets" "${BACKUP_DIR}/opt/gui/build/flutter_assets"
    fi
    if compgen -G "${sys_dir}/victoria-*.service" > /dev/null; then
        cp -a "${sys_dir}/"victoria-*.service "${BACKUP_DIR}/systemd/"
    fi
    if [[ -f "${sys_dir}/soloist.service" ]]; then
        cp -a "${sys_dir}/soloist.service" "${BACKUP_DIR}/systemd/"
    fi
    if [[ -L "$CURRENT_LINK" ]]; then
        readlink "$CURRENT_LINK" > "${BACKUP_DIR}/current.target" || true
    fi
}

restore_backup() {
    local bin_dir opt_dir sys_dir
    bin_dir="$(rpath "usr/local/bin")"
    opt_dir="$(rpath "opt/victoria")"
    sys_dir="$(rpath "etc/systemd/system")"

    for b in victoria-daemon victoria-splash flutter-pi victoria-update; do
        if [[ -e "${BACKUP_DIR}/bin/${b}" ]]; then
            install -m 755 "${BACKUP_DIR}/bin/${b}" "${bin_dir}/${b}.rollback"
            mv -f "${bin_dir}/${b}.rollback" "${bin_dir}/${b}"
        fi
    done
    if [[ -d "${BACKUP_DIR}/opt/brain" ]]; then
        rm -rf "${opt_dir}/brain"
        cp -a "${BACKUP_DIR}/opt/brain" "${opt_dir}/brain"
    fi
    if [[ -d "${BACKUP_DIR}/opt/models/wake" ]]; then
        mkdir -p "${opt_dir}/models"
        rm -rf "${opt_dir}/models/wake"
        cp -a "${BACKUP_DIR}/opt/models/wake" "${opt_dir}/models/wake"
    fi
    if [[ -d "${BACKUP_DIR}/opt/scripts" ]]; then
        rm -rf "${opt_dir}/scripts"
        cp -a "${BACKUP_DIR}/opt/scripts" "${opt_dir}/scripts"
    fi
    if [[ -d "${BACKUP_DIR}/opt/gui/build/flutter_assets" ]]; then
        mkdir -p "${opt_dir}/gui/build"
        rm -rf "${opt_dir}/gui/build/flutter_assets"
        cp -a "${BACKUP_DIR}/opt/gui/build/flutter_assets" "${opt_dir}/gui/build/flutter_assets"
    fi
    if compgen -G "${BACKUP_DIR}/systemd/*.service" > /dev/null; then
        cp -a "${BACKUP_DIR}/systemd/"*.service "${sys_dir}/"
    fi
    if [[ -f "${BACKUP_DIR}/current.target" ]]; then
        local prev_target
        prev_target="$(cat "${BACKUP_DIR}/current.target")"
        ln -sfn "$prev_target" "${CURRENT_LINK}.rollback"
        mv -Tf "${CURRENT_LINK}.rollback" "$CURRENT_LINK"
    else
        rm -f "$CURRENT_LINK"
    fi
    if [[ "$SKIP_SYSTEMCTL" != "1" ]] && command -v systemctl >/dev/null 2>&1; then
        systemctl daemon-reload 2>/dev/null || true
        systemctl restart victoria-daemon.service victoria-brain.service victoria-gui.service 2>/dev/null || true
    fi
    echo "[ERROR] OTA update failed; rolled back to previous release." >&2
}

apply_release() {
    local bin_dir lib_dir opt_dir sys_dir
    bin_dir="$(rpath "usr/local/bin")"
    lib_dir="$(rpath "usr/lib")"
    opt_dir="$(rpath "opt/victoria")"
    sys_dir="$(rpath "etc/systemd/system")"

    mkdir -p "$bin_dir" "$opt_dir" "$sys_dir"

    for bin_path in "${RELEASE_DIR}/bin/"*; do
        [[ -f "$bin_path" ]] || continue
        local name
        name="$(basename "$bin_path")"
        install -m 755 "$bin_path" "${bin_dir}/${name}.new"
        mv -f "${bin_dir}/${name}.new" "${bin_dir}/${name}"
    done

    if [[ -d "${RELEASE_DIR}/lib" ]] && compgen -G "${RELEASE_DIR}/lib/*" > /dev/null; then
        mkdir -p "$lib_dir"
        for lib_path in "${RELEASE_DIR}/lib/"*; do
            [[ -f "$lib_path" ]] || continue
            local lname
            lname="$(basename "$lib_path")"
            install -m 644 "$lib_path" "${lib_dir}/${lname}.new"
            mv -f "${lib_dir}/${lname}.new" "${lib_dir}/${lname}"
        done
        if [[ -f "${lib_dir}/libflutter_engine.so.release" ]] && [[ ! -e "${lib_dir}/libflutter_engine.so" ]]; then
            ln -sf "libflutter_engine.so.release" "${lib_dir}/libflutter_engine.so"
        fi
    fi

    rm -rf "${opt_dir}/brain.new"
    cp -a "${RELEASE_DIR}/brain" "${opt_dir}/brain.new"
    rm -rf "${opt_dir}/brain"
    mv "${opt_dir}/brain.new" "${opt_dir}/brain"

    if [[ -d "${RELEASE_DIR}/gui/build/flutter_assets" ]]; then
        mkdir -p "${opt_dir}/gui/build"
        rm -rf "${opt_dir}/gui/build/flutter_assets.new"
        cp -a "${RELEASE_DIR}/gui/build/flutter_assets" "${opt_dir}/gui/build/flutter_assets.new"
        rm -rf "${opt_dir}/gui/build/flutter_assets"
        mv "${opt_dir}/gui/build/flutter_assets.new" "${opt_dir}/gui/build/flutter_assets"
    fi

    if [[ -d "${RELEASE_DIR}/models/wake" ]] && compgen -G "${RELEASE_DIR}/models/wake/*.onnx" > /dev/null; then
        mkdir -p "${opt_dir}/models/wake"
        cp -a "${RELEASE_DIR}/models/wake/"*.onnx "${opt_dir}/models/wake/"
    fi

    if [[ -d "${RELEASE_DIR}/scripts" ]]; then
        rm -rf "${opt_dir}/scripts.new"
        cp -a "${RELEASE_DIR}/scripts" "${opt_dir}/scripts.new"
        rm -rf "${opt_dir}/scripts"
        mv "${opt_dir}/scripts.new" "${opt_dir}/scripts"
    fi

    if [[ -d "${RELEASE_DIR}/systemd" ]] && compgen -G "${RELEASE_DIR}/systemd/*.service" > /dev/null; then
        cp -a "${RELEASE_DIR}/systemd/"*.service "${sys_dir}/"
    fi

    if [[ "$SKIP_SYSTEMCTL" != "1" && -x "${opt_dir}/venv/bin/pip" && -f "${opt_dir}/brain/pyproject.toml" ]]; then
        "${opt_dir}/venv/bin/pip" install --no-index --no-deps --no-build-isolation -e "${opt_dir}/brain" >/dev/null 2>&1 || true
    fi

    ln -sfn "$RELEASE_DIR" "${CURRENT_LINK}.new"
    mv -Tf "${CURRENT_LINK}.new" "$CURRENT_LINK"
}

run_healthcheck() {
    if [[ -n "$HEALTHCHECK_CMD" ]]; then
        bash -c "$HEALTHCHECK_CMD"
        return $?
    fi
    if [[ "$SKIP_SYSTEMCTL" == "1" ]]; then
        return 0
    fi
    for _ in {1..15}; do
        if systemctl is-active --quiet victoria-daemon.service \
            && systemctl is-active --quiet victoria-brain.service \
            && python3 -c 'import socket; s = socket.create_connection(("127.0.0.1", 48123), timeout=2); data = s.recv(512); s.close(); assert b"daemon_ready" in data' 2>/dev/null; then
            return 0
        fi
        sleep 1
    done
    return 1
}

snapshot_existing

if ! apply_release; then
    restore_backup
    exit 1
fi

if [[ "$SKIP_SYSTEMCTL" != "1" ]] && command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload
    if ! systemctl restart victoria-daemon.service victoria-brain.service victoria-gui.service; then
        restore_backup
        exit 1
    fi
fi

if ! run_healthcheck; then
    restore_backup
    exit 1
fi

# Keep only the 2 newest releases to preserve SD card space.
mapfile -t old_releases < <(find "$RELEASES_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -printf '%T@ %p\n' 2>/dev/null | sort -rn | awk 'NR>2 {print $2}')
for old_dir in "${old_releases[@]}"; do
    if [[ "$old_dir" != "$RELEASE_DIR" ]]; then
        rm -rf "$old_dir"
    fi
done

UPDATE_SUCCEEDED=1
echo "[PASS] OTA update to ${VERSION} succeeded."
