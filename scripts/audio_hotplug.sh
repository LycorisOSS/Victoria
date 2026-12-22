#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Rebuilds the ALSA profile after a sound card appears or disappears and
# reopens the processes that hold the old device.
#

set -u

if ! /usr/local/bin/victoria-audio-setup --hotplug; then
    echo "[WARN] Audio profile update failed; leaving audio services untouched." >&2
    exit 0
fi

systemctl try-restart victoria-pulse.service victoria-daemon.service soloist.service
