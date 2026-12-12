#!/bin/bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Mount a removable USB volume read-only so the brain can read documents.
# Invoked by udev on block add; never writes to the device.

set -u

MOUNT_POINT=/run/daqiao/usb
NAS_MOUNT_POINT=/srv/daqiao/nas
ENV_FILE=/run/daqiao-usb.env
STATE_FILE=/run/daqiao/usb-state.json

write_state() {
    local mounted="$1"
    local dev="$2"
    local docs=0
    local audio=0
    if [[ "$mounted" == "true" && -d "$MOUNT_POINT" ]]; then
        docs=$(find "$MOUNT_POINT" -maxdepth 4 -type f \( -iname '*.pdf' -o -iname '*.docx' -o -iname '*.txt' -o -iname '*.md' \) 2>/dev/null | wc -l)
        audio=$(find "$MOUNT_POINT" -maxdepth 4 -type f \( -iname '*.mp3' -o -iname '*.wav' -o -iname '*.flac' -o -iname '*.ogg' -o -iname '*.m4a' \) 2>/dev/null | wc -l)
    fi
    mkdir -p /run/daqiao
    printf '{"mounted":%s,"device":"%s","mount_point":"%s","doc_count":%d,"audio_count":%d}\n' \
        "$mounted" "$dev" "$MOUNT_POINT" "$docs" "$audio" > "${STATE_FILE}.tmp"
    mv "${STATE_FILE}.tmp" "$STATE_FILE"
}

# udev cannot pass the device name to a systemd unit, so record it first.
if [[ "${1:-}" == "--request" ]]; then
    printf 'DEVNAME=%s\nACTION=%s\n' "${DEVNAME:-}" "${ACTION:-add}" > "$ENV_FILE"
    systemctl --no-block restart daqiao-usb-mount.service
    exit 0
fi

device="${DEVNAME:-}"
action="${ACTION:-add}"

should_unmount_target() {
    local target="$1"
    if ! mountpoint -q "$target"; then
        return 1
    fi
    if [[ -z "$device" ]]; then
        return 0
    fi
    local src
    src="$(findmnt -n -o SOURCE "$target" 2>/dev/null || true)"
    [[ -z "$src" || "$src" == "$device" || ! -b "$src" ]]
}

if [[ "$action" == "remove" ]]; then
    if should_unmount_target "$MOUNT_POINT"; then
        umount "$MOUNT_POINT" 2>/dev/null || umount -l "$MOUNT_POINT" 2>/dev/null || true
        echo "[INFO] Unmounted $MOUNT_POINT after device removal"
    fi
    if should_unmount_target "$NAS_MOUNT_POINT"; then
        umount "$NAS_MOUNT_POINT" 2>/dev/null || umount -l "$NAS_MOUNT_POINT" 2>/dev/null || true
        echo "[INFO] Unmounted $NAS_MOUNT_POINT after device removal"
    fi
    if ! mountpoint -q "$MOUNT_POINT"; then
        write_state "false" "$device"
    fi
    exit 0
fi

if [[ -z "$device" || ! -b "$device" ]]; then
    echo "[WARN] No block device supplied; nothing to mount" >&2
    exit 0
fi

mkdir -p "$MOUNT_POINT"

# One volume at a time; a new stick replaces the previous mount.
if mountpoint -q "$MOUNT_POINT"; then
    umount "$MOUNT_POINT" 2>/dev/null || umount -l "$MOUNT_POINT" 2>/dev/null || true
fi

# -o ro,nodev,nosuid,noexec: no code execution or device nodes from removable media.
if ! mount -o ro,nodev,nosuid,noexec "$device" "$MOUNT_POINT"; then
    echo "[ERROR] Could not mount $device read-only at $MOUNT_POINT" >&2
    exit 1
fi

if [[ -f "${MOUNT_POINT}/.daqiao-nas" ]]; then
    umount "$MOUNT_POINT" 2>/dev/null || true
    mkdir -p "$NAS_MOUNT_POINT"
    if mountpoint -q "$NAS_MOUNT_POINT"; then
        umount "$NAS_MOUNT_POINT" 2>/dev/null || umount -l "$NAS_MOUNT_POINT" 2>/dev/null || true
    fi
    if mount -o rw,nodev,nosuid,noexec "$device" "$NAS_MOUNT_POINT"; then
        echo "[INFO] Mounted NAS volume $device at $NAS_MOUNT_POINT (read-write)"
        write_state "false" "$device"
        exit 0
    fi
    echo "[ERROR] Could not mount NAS volume $device at $NAS_MOUNT_POINT" >&2
    exit 1
fi

echo "[INFO] Mounted $device at $MOUNT_POINT (read-only)"
write_state "true" "$device"
