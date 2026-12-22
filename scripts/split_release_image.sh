#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Splits a compressed appliance image into numbered parts that fit GitHub's
# 2 GiB release asset limit. The original file is removed and a README with
# the join and flash commands is written beside the parts.
#
# Usage: split_release_image.sh <image> [max-bytes]
#

set -euo pipefail

IMAGE="${1:?usage: split_release_image.sh <image> [max-bytes]}"
MAX_BYTES="${2:-2000000000}"
PART_SIZE="${VICTORIA_SPLIT_PART_SIZE:-1500M}"

if [[ ! -f "$IMAGE" ]]; then
    echo "[ERROR] Image not found: $IMAGE" >&2
    exit 1
fi

SIZE="$(wc -c < "$IMAGE" | tr -d '[:space:]')"
if ((SIZE <= MAX_BYTES)); then
    echo "[INFO] ${IMAGE##*/} is ${SIZE} bytes; no split needed"
    exit 0
fi

echo "[INFO] Splitting ${IMAGE##*/} (${SIZE} bytes) into ${PART_SIZE} parts"
split -b "$PART_SIZE" -d -a 3 --numeric-suffixes=1 "$IMAGE" "$IMAGE."
rm -f "$IMAGE"

cat > "${IMAGE}.README" << EOF
The appliance image is split into numbered parts because GitHub caps each
release asset at 2 GiB. Join the parts before flashing:

    cat ${IMAGE##*/}.[0-9][0-9][0-9] > ${IMAGE##*/}
    sha256sum -c ${IMAGE##*/}.sha256
    xz -dc ${IMAGE##*/} | sudo dd of=/dev/sdX bs=4M status=progress

The checksum covers the joined image, not the individual parts.
EOF

PARTS="$(find "$(dirname "$IMAGE")" -maxdepth 1 -name "$(basename "$IMAGE").[0-9][0-9][0-9]" | wc -l)"
echo "[INFO] Wrote ${PARTS} image parts and ${IMAGE##*/}.README"
