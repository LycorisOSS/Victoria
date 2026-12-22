#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#

set -u

# Resolve output destination with fat32 boot partition preference
OUTPUT_PATH="${1:-}"
if [[ -z "$OUTPUT_PATH" ]]; then
    if [[ -d "/boot/firmware" && -w "/boot/firmware" ]]; then
        OUTPUT_PATH="/boot/firmware/victoria-dump.txt"
    elif [[ -d "/boot" && -w "/boot" ]]; then
        OUTPUT_PATH="/boot/victoria-dump.txt"
    else
        OUTPUT_PATH="/var/log/victoria-dump.txt"
    fi
fi

mkdir -p "$(dirname "$OUTPUT_PATH")" 2>/dev/null || true

dump_main() {
    echo "[INFO] Victoria appliance diagnostic dump generated at $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "[WARN] Notice: Diagnostic dump is stored on unencrypted FAT32 boot media. Secrets have been redacted."
    echo ""

    echo "=== System information ==="
    if [[ -f "/proc/device-tree/model" ]]; then
        echo "Model: $(tr -d '\0' < /proc/device-tree/model)"
    fi
    echo "Kernel: $(uname -srmo)"
    echo "Uptime: $(uptime -p 2>/dev/null || uptime)"
    echo ""

    echo "=== Memory and disk usage ==="
    free -h 2>/dev/null || true
    echo ""
    df -h / /boot /boot/firmware 2>/dev/null || df -h /
    echo ""

    echo "=== Audio hardware ==="
    if [[ -f "/proc/asound/cards" ]]; then
        echo "Sound cards (/proc/asound/cards):"
        cat /proc/asound/cards
        echo ""
    fi

    if command -v arecord &>/dev/null; then
        echo "Capture devices (arecord -l):"
        arecord -l 2>/dev/null || echo "No capture devices found"
        echo ""
    fi

    if command -v aplay &>/dev/null; then
        echo "Playback devices (aplay -l):"
        aplay -l 2>/dev/null || echo "No playback devices found"
        echo ""
    fi

    if [[ -f "/etc/asound.conf" ]]; then
        echo "ALSA profile (/etc/asound.conf):"
        cat /etc/asound.conf
        echo ""
    fi

    echo "=== USB devices ==="
    if command -v lsusb &>/dev/null; then
        lsusb
    else
        for dev in /sys/bus/usb/devices/*; do
            [[ -r "$dev/idVendor" ]] || continue
            printf '%s:%s %s\n' \
                "$(cat "$dev/idVendor" 2>/dev/null)" \
                "$(cat "$dev/idProduct" 2>/dev/null)" \
                "$(cat "$dev/product" 2>/dev/null || true)"
        done
    fi
    echo ""
    if command -v dmesg &>/dev/null; then
        echo "USB and audio kernel messages:"
        dmesg 2>/dev/null | grep -iE "usb|snd|audio" | tail -40 || true
        echo ""
    fi

    echo "=== Graphics and input devices ==="
    echo "DRM devices:"
    ls -la /dev/dri 2>/dev/null || echo "No /dev/dri devices present"
    echo ""
    if command -v modetest &>/dev/null; then
        echo "DRM connectors (modetest -c):"
        modetest -c 2>/dev/null | grep -E "id\s+encoder\s+status|connected|disconnected" || true
        echo ""
    fi
    echo "Flutter runtime files:"
    ls -la /usr/local/bin/flutter-pi /usr/lib/libflutter_engine* /usr/lib/icudtl.dat /opt/victoria/gui/build/flutter_assets 2>/dev/null || true
    echo ""
    echo "Input devices:"
    ls -la /dev/input/event* 2>/dev/null || echo "No /dev/input event nodes present"
    echo ""

    echo "=== Network status ==="
    if command -v ip &>/dev/null; then
        ip -br addr 2>/dev/null || ip addr
    elif command -v ifconfig &>/dev/null; then
        ifconfig
    fi
    echo ""
    if command -v rfkill &>/dev/null; then
        echo "RFKill status:"
        rfkill list 2>/dev/null || true
        echo ""
    fi
    if command -v nmcli &>/dev/null; then
        echo "NetworkManager status:"
        nmcli dev status 2>/dev/null || true
        nmcli con show 2>/dev/null || true
        echo ""
    fi

    echo "=== Victoria IPC socket check ==="
    if command -v ss &>/dev/null; then
        ss -tlpn | grep -E "48123|victoria" || echo "Port 48123 not actively bound"
    elif command -v netstat &>/dev/null; then
        netstat -tlpn 2>/dev/null | grep -E "48123|victoria" || echo "Port 48123 not actively bound"
    fi
    echo ""

    echo "=== Sanitized appliance configuration ==="
    if [[ -f "/etc/victoria/victoria.toml" ]]; then
        sed -E 's/(auth_token|api_key|client_secret|refresh_token|ha_token|password) = ".*"/\1 = "***REDACTED***"/g' /etc/victoria/victoria.toml
    else
        echo "No /etc/victoria/victoria.toml found"
    fi
    echo ""

    echo "=== Service status ==="
    for svc in victoria-audio victoria-audio-hotplug victoria-daemon victoria-brain victoria-gui victoria-firstboot; do
        echo "--- Status: $svc ---"
        systemctl status "$svc" --no-pager 2>&1 || true
        echo ""
    done

    echo "=== Service logs (last 50 lines, sanitized) ==="
    for svc in victoria-audio victoria-audio-hotplug victoria-daemon victoria-brain victoria-gui victoria-firstboot; do
        echo "--- Logs: $svc ---"
        journalctl -u "$svc" -n 50 --no-pager 2>&1 | sed -E \
            -e 's/(Bearer\s+)[A-Za-z0-9_\-\.]{8,}/\1***REDACTED***/g' \
            -e 's/("?(api_key|client_secret|refresh_token|ha_token|auth_token)"?\s*[:=]\s*"?[^",\s]+"?)/\2="***REDACTED***"/gI' || true
        echo ""
    done

    echo "[INFO] Diagnostic dump written to $OUTPUT_PATH"
}

# Run synchronously, write directly, and force flush to storage
dump_main | tee "$OUTPUT_PATH"
sync 2>/dev/null || true
