#!/bin/bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Mount a removable USB volume read-only so the brain can read documents.
# Invoked by udev on block add; never writes to the device.

set -u

MOUNT_POINT=/run/daqiao/usb
ENV_FILE=/run/daqiao-usb.env

# udev cannot pass the device name to a systemd unit, so record it first.
if [[ "${1:-}" == "--request" ]]; then
    printf 'DEVNAME=%s\nACTION=%s\n' "${DEVNAME:-}" "${ACTION:-add}" > "$ENV_FILE"
    systemctl --no-block start daqiao-usb-mount.service
    exit 0
fi

device="${DEVNAME:-}"
action="${ACTION:-add}"

if [[ "$action" == "remove" ]]; then
    if mountpoint -q "$MOUNT_POINT"; then
        umount "$MOUNT_POINT" 2>/dev/null || umount -l "$MOUNT_POINT" 2>/dev/null || true
        echo "[INFO] Unmounted $MOUNT_POINT after device removal"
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
echo "[INFO] Mounted $device at $MOUNT_POINT (read-only)"
