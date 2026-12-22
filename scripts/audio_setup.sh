#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Generates /etc/asound.conf so every Victoria process can share the selected
# audio hardware: dmix for playback and dsnoop for capture. Capture and
# playback may live on different cards, for example a USB microphone plus the
# onboard 3.5 mm output.
#
# Usage: victoria-audio-setup [--force] [--hotplug]
#

set -u

CONF_PATH="${VICTORIA_ASOUND_CONF:-/etc/asound.conf}"
CONFIG_PATH="${VICTORIA_CONFIG:-/etc/victoria/victoria.toml}"
ASOUND_ROOT="${VICTORIA_ASOUND_ROOT:-/proc/asound}"
CARDS_FILE="${VICTORIA_CARDS_FILE:-${ASOUND_ROOT}/cards}"
HOTPLUG=0

for arg in "$@"; do
    case "$arg" in
        --force) ;;
        --hotplug) HOTPLUG=1 ;;
        -h|--help)
            echo "Usage: $0 [--force] [--hotplug]"
            exit 0
            ;;
        *) echo "[WARN] Unknown argument: $arg" >&2 ;;
    esac
done

HINTS=("usb-audio" "usb" "respeaker" "seeed" "jabra" "emeet" "luna")

log() {
    echo "[INFO] $*"
}

warn() {
    echo "[WARN] $*" >&2
}

card_has() {
    local card="$1" kind="$2"
    case "$kind" in
        p) [[ -d "${ASOUND_ROOT}/card${card}/pcm0p" ]] ;;
        c) [[ -d "${ASOUND_ROOT}/card${card}/pcm0c" ]] ;;
        b) card_has "$card" p && card_has "$card" c ;;
        *) return 1 ;;
    esac
}

card_from_line() {
    local card rest
    read -r card rest <<< "$1"
    [[ "$card" =~ ^[0-9]+$ ]] && echo "$card"
}

detect_card() {
    local require="$1" hint line card lower
    [[ -r "$CARDS_FILE" ]] || return 1

    for hint in "${HINTS[@]}"; do
        while IFS= read -r line; do
            [[ "${line,,}" == *"$hint"* ]] || continue
            card="$(card_from_line "$line")" || continue
            if [[ -z "$require" ]] || card_has "$card" "$require"; then
                echo "$card"
                return 0
            fi
        done < "$CARDS_FILE"
    done

    while IFS= read -r line; do
        [[ "$line" == *"["* ]] || continue
        lower="${line,,}"
        [[ "$lower" == *dummy* || "$lower" == *loopback* || "$lower" == *bcm2835* || "$lower" == *hdmi* ]] && continue
        card="$(card_from_line "$line")" || continue
        if [[ -z "$require" ]] || card_has "$card" "$require"; then
            echo "$card"
            return 0
        fi
    done < "$CARDS_FILE"

    if [[ "$require" == "p" ]]; then
        while IFS= read -r line; do
            [[ "$line" == *"["* && "${line,,}" == *bcm2835* ]] || continue
            card="$(card_from_line "$line")" || continue
            card_has "$card" p && { echo "$card"; return 0; }
        done < "$CARDS_FILE"
    fi

    return 1
}

resolve_card() {
    local dev="$1" spec card line number
    case "$dev" in
        plughw:* | hw:*)
            spec="${dev#*:}"
            card="${spec%%,*}"
            [[ -z "$card" ]] && return 1
            [[ "$card" =~ ^[0-9]+$ ]] && { echo "$card"; return 0; }
            card="${card,,}"
            while IFS= read -r line; do
                [[ "${line,,}" == *"[${card}"* ]] || continue
                number="$(card_from_line "$line")" || continue
                echo "$number"
                return 0
            done < "$CARDS_FILE"
            ;;
    esac
    return 1
}

read_device_setting() {
    local key="$1"
    [[ -r "$CONFIG_PATH" ]] || return 1
    awk -v key="$key" '
        /^[[:space:]]*\[/ {
            in_audio = ($0 ~ /^[[:space:]]*\[audio\]/)
            next
        }
        in_audio {
            line = $0
            sub(/#.*/, "", line)
            if (line ~ "^[[:space:]]*" key "[[:space:]]*=") {
                sub(/^[^=]*=[[:space:]]*/, "", line)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                gsub(/^"|"$/, "", line)
                print line
                exit
            }
        }
    ' "$CONFIG_PATH"
}

_pick_from_spec() {
    local line="$1" preferred="$2"
    local is_range=0
    [[ "$line" == *"["* ]] && is_range=1
    local clean
    clean="$(tr -d '[]' <<< "$line")"
    local nums=() tok
    for tok in $clean; do
        [[ "$tok" =~ ^[0-9]+$ ]] && nums+=("$tok")
    done
    if (( is_range )) && (( ${#nums[@]} == 2 )); then
        local min="${nums[0]}" max="${nums[1]}"
        if (( preferred >= min && preferred <= max )); then
            echo "$preferred"
            return
        fi
        echo "$max"
        return
    fi
    local first=""
    for tok in "${nums[@]}"; do
        if [[ "$tok" == "$preferred" ]]; then
            echo "$preferred"
            return
        fi
        [[ -z "$first" ]] && first="$tok"
    done
    echo "$first"
}

detect_format() {
    local card="$1" direction="$2" params rate_line ch_line
    local rate="" channels=""
    if [[ "$direction" == "p" ]]; then
        params="$(aplay -D "hw:${card},0" --dump-hw-params /dev/null 2>&1 </dev/null)" || true
    else
        if command -v timeout >/dev/null 2>&1; then
            params="$(timeout 2 arecord -d 1 -D "hw:${card},0" --dump-hw-params /dev/null 2>&1 </dev/null)" || true
        else
            params="$(arecord -d 1 -D "hw:${card},0" --dump-hw-params /dev/null 2>&1 </dev/null)" || true
        fi
    fi
    rate_line="$(grep -m1 '^RATE:' <<< "$params" | sed 's/^RATE:[[:space:]]*//')"
    ch_line="$(grep -m1 '^CHANNELS:' <<< "$params" | sed 's/^CHANNELS:[[:space:]]*//')"

    rate="$(_pick_from_spec "$rate_line" 48000)"
    channels="$(_pick_from_spec "$ch_line" 2)"

    echo "${rate:-48000} ${channels:-2}"
}

cap_setting="$(read_device_setting capture_device || true)"
play_setting="$(read_device_setting playback_device || true)"

cap_card=""
play_card=""

case "$cap_setting" in
    none | disabled) cap_card="none" ;;
    "" | auto | default) ;;
    *)
        cap_card="$(resolve_card "$cap_setting" || true)"
        if [[ -z "$cap_card" ]]; then
            warn "Explicit capture device '${cap_setting}' is unavailable."
            cap_card="none"
        fi
        ;;
esac

case "$play_setting" in
    none | disabled) play_card="none" ;;
    "" | auto | default) ;;
    *)
        play_card="$(resolve_card "$play_setting" || true)"
        if [[ -z "$play_card" ]]; then
            warn "Explicit playback device '${play_setting}' is unavailable."
            play_card="none"
        fi
        ;;
esac

if [[ -z "$cap_card" && -z "$play_card" ]]; then
    both="$(detect_card b || true)"
    if [[ -n "$both" ]]; then
        cap_card="$both"
        play_card="$both"
    fi
fi

if [[ -z "$cap_card" ]]; then
    if [[ -n "$play_card" && "$play_card" != "none" ]] && card_has "$play_card" c; then
        cap_card="$play_card"
    else
        cap_card="$(detect_card c || true)"
    fi
fi

if [[ -z "$play_card" ]]; then
    if [[ -n "$cap_card" && "$cap_card" != "none" ]] && card_has "$cap_card" p; then
        play_card="$cap_card"
    else
        play_card="$(detect_card p || true)"
    fi
fi

[[ "$cap_card" == "none" ]] && cap_card=""
[[ "$play_card" == "none" ]] && play_card=""

if [[ -z "$cap_card" && -z "$play_card" ]]; then
    if [[ "$HOTPLUG" -eq 1 && -f "$CONF_PATH" ]] &&
        grep -q "Generated by victoria-audio-setup" "$CONF_PATH"; then
        rm -f "$CONF_PATH"
        log "No audio card found; removed the generated profile."
    else
        warn "No audio card found; keeping the existing audio profile."
    fi
    exit 0
fi

play_rate=48000
play_channels=2
cap_rate=48000
cap_channels=2

if [[ -n "$play_card" ]]; then
    read -r play_rate play_channels <<< "$(detect_format "$play_card" p)"
fi
if [[ -n "$cap_card" ]]; then
    read -r cap_rate cap_channels <<< "$(detect_format "$cap_card" c)"
fi

tmp_conf="$(mktemp "${TMPDIR:-/tmp}/victoria-asound.XXXXXX")"
{
    echo "# Generated by victoria-audio-setup."
    echo "# Do not edit by hand: the service rewrites this file on boot."
    [[ -n "$play_card" ]] && echo "# playback card ${play_card}"
    [[ -n "$cap_card" ]] && echo "# capture card ${cap_card}"
} > "$tmp_conf"

if [[ -n "$play_card" ]]; then
    bindings="        0 0"
    [[ "$play_channels" -ge 2 ]] && bindings+=$'\n'"        1 1"
    cat >> "$tmp_conf" << EOF

pcm.victoria_playback {
    type plug
    slave.pcm "victoria_dmix"
}

pcm.victoria_dmix {
    type dmix
    ipc_key 1024
    ipc_perm 0666
    slave {
        pcm "hw:${play_card},0"
        rate ${play_rate}
        channels ${play_channels}
        period_size 1024
        buffer_size 8192
    }
    bindings {
${bindings}
    }
}
EOF
fi

if [[ -n "$cap_card" ]]; then
    bindings="        0 0"
    [[ "$cap_channels" -ge 2 ]] && bindings+=$'\n'"        1 1"
    cat >> "$tmp_conf" << EOF

pcm.victoria_capture {
    type plug
    slave.pcm "victoria_dsnoop"
}

pcm.victoria_dsnoop {
    type dsnoop
    ipc_key 2048
    ipc_perm 0666
    slave {
        pcm "hw:${cap_card},0"
        rate ${cap_rate}
        channels ${cap_channels}
        period_size 512
        buffer_size 4096
    }
    bindings {
${bindings}
    }
}
EOF
fi

{
    echo ""
    echo "pcm.!default {"
    echo "    type asym"
    [[ -n "$play_card" ]] && echo "    playback.pcm \"victoria_playback\""
    [[ -n "$cap_card" ]] && echo "    capture.pcm \"victoria_capture\""
    echo "}"
    echo ""
    echo "ctl.!default {"
    echo "    type hw"
    echo "    card ${play_card:-$cap_card}"
    echo "}"
} >> "$tmp_conf"

install -m 644 "$tmp_conf" "$CONF_PATH"
rm -f "$tmp_conf"
if [[ -n "$cap_card" ]] && command -v amixer >/dev/null 2>&1; then
    # Keep USB conference mic capture gain at 75% (clean headroom without 100% clipping).
    amixer -c "$cap_card" sset Mic 75% >/dev/null 2>&1 || true
fi
log "Audio profile written: playback card ${play_card:-none}, capture card ${cap_card:-none}."
