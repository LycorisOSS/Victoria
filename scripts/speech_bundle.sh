#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Downloads the offline speech stack for the Raspberry Pi appliance image:
# Python wheels for aarch64/cp313, the faster-whisper tiny and base models,
# Piper voices, and the Spotify Soloist Connect receiver. Every artifact is
# pinned by SHA-256 so the image build can be reproduced and verified offline.
#
# Usage: scripts/speech_bundle.sh <cache-dir> [language]
#

set -euo pipefail

CACHE_DIR="${1:?usage: speech_bundle.sh <cache-dir> [language]}"
LANGUAGE="${2:-vi}"

WHEEL_DIR="${CACHE_DIR}/wheels-aarch64"
MODEL_DIR="${CACHE_DIR}/models"
BIN_DIR="${CACHE_DIR}/bin"

HF="https://huggingface.co"
PIPER="${HF}/rhasspy/piper-voices/resolve/main"
WHISPER="${HF}/Systran/faster-whisper-tiny/resolve/main"
WHISPER_BASE="${HF}/Systran/faster-whisper-base/resolve/main"
WHISPER_SMALL="${HF}/Systran/faster-whisper-small/resolve/main"
SOLOIST_ARM64_URL="https://soloist-builds.spotifycdn.com/soloist_release_arm64.tar.gz"

mkdir -p "$WHEEL_DIR" "$MODEL_DIR/piper" "$MODEL_DIR/faster-whisper-tiny" "$MODEL_DIR/faster-whisper-base" "$MODEL_DIR/faster-whisper-small" "$BIN_DIR"

fetch() {
    local url="$1" dest="$2" sha="$3"
    mkdir -p "$(dirname "$dest")"
    if [[ -f "$dest" ]] && echo "${sha}  ${dest}" | sha256sum -c --status -; then
        return 0
    fi
    echo "[INFO] Fetching ${dest##*/}"
    rm -f "$dest"
    if ! curl -fL --retry 3 --retry-delay 2 -sS "$url" -o "$dest"; then
        echo "[ERROR] Failed to download ${url}" >&2
        rm -f "$dest"
        return 1
    fi
    if ! echo "${sha}  ${dest}" | sha256sum -c --status -; then
        echo "[ERROR] Checksum mismatch for ${dest}; removing." >&2
        rm -f "$dest"
        return 1
    fi
}

# name==version and SHA-256 of the aarch64/cp313 wheel.
WHEELS=(
    "anyio==4.16.0 c66ae634e0b8228396b801741beb3294326d4b6102f7bba4041c0dfb58c29026"
    "av==15.1.0 37839d4fa1407f047af82560dfc0f94d8d6266071eff49e1cbe16c4483054621"
    "certifi==2026.10.23 e9b54de76e530bb6cf0ccd036787103acb58fd42ba930ea8bf948ddbaa2f61d1"
    "charset-normalizer==3.5.2 849df64e889b2e17230d58410a03dba311a65b163508fd33679b2b737d4b7858"
    "click==8.5.1 8bb5376d2006950386f8c6427613334a2acadc5f559cb80e638d00b4df957e37"
    "cloudpickle==3.1.2 9acb47f6afd73f60dc1df93bb801b472f05ff42fa6c84167d25cb206be1fbf4a"
    "ctranslate2==4.9.0 0f8bb74a0268f08adfaf01ed74209949a344f01f86713421f12810b99e7d46c9"
    "faster-whisper==1.2.1 79a66ad50688c0b794dd501dc340a736992a6342f7f95e5811be60b5224a26a7"
    "filelock==4.2.10 9479aaeb4db20b5a53e3da28493edd24720b66b8a0b84030aa56ccdf243d6857"
    "flatbuffers==25.12.19 7634f50c427838bb021c2d66a3d1168e9d199b0607e6329399f04846d42e20b4"
    "fsspec==2026.9.0 8dd6e646e99ea382bd85f97a45e6b526a442d79423a7dc673f1e2756d05fcb5f"
    "h11==0.16.0 63cf8bbe7522de3bf65932fda1d9c2772064ffb3dae62d55932da54b31cb6c86"
    "hf-xet==1.8.0 8800e3444770f2c630b361bc6d5c6ebb770b7830646cf632fbb79d0e5bbc9e7f"
    "httpcore2==2.16.0 5c4358319f2602d984ad93182c9fee5160f22e9da7babdda870a5e7c4e2dc34f"
    "httpx2==2.16.0 fd2c5d7909e8d86fe92d53020c310ca0e4e431b838c207c5754b9bbf0308d49a"
    "huggingface_hub==2.4.0 42ecfd93ede47bdd333daebbf66a32d7bfe2e18752754fe4d2d4f98a0179d801"
    "idna==3.20 ab7ae7122974553370f0bdb919e1a960b2cd1bc1ef0276416d896db81c14582c"
    "joblib==1.6.0 3dbbf9f6e4b592a2357b854608e980fe6390d131d7a82f011a377ef2ebef7aba"
    "narwhals==2.28.0 1f69d6385ec30e2fa6e1fdeb37c562ecabd0f713f6f3e3b58a668c5c9df9567f"
    "numpy==2.5.4 1c2e71b04c6cad90026e544501bbe0ab9290fa8a4d845e7e8c0d124fb429c988"
    "onnxruntime==1.31.1 dcaedc50333876f3829ab966b242147f0e548229e29c36fe44622ecf748c25ee"
    "openwakeword==0.4.0 2c353f49a35d384507403efde3db439353d8281a52d08a0e42a5b493e5145075"
    "packaging==26.3 d7193f7c8e4e93f444fde0262bf90af30e16fa0ad0ad44cb553c87339b23cd1c"
    "pathvalidate==3.3.1 5263baab691f8e1af96092fa5137ee17df5bdfbd6cff1fcac4d6ef4bc2e1735f"
    "piper-tts==1.8.0 3f60c1917de6d8e8033f395878ad3f88f6dfee88a8b05f98971a275f76a38484"
    "protobuf==7.36.2 e11e1f0180583a2af89db6a2ecd9e8dc40aa6d2988ca175bfd0e6d12ea72d74e"
    "PyYAML==6.0.3 ee2922902c45ae8ccada2c5b501ab86c36525b883eff4255313a253a3160861c"
    "requests==2.34.2 2a0d60c172f83ac6ab31e4554906c0f3b3588d37b5cb939b1c061f4907e278e0"
    "scikit-learn==1.9.1 5990f9c69e431bfaddcde1a6d7c5355243e026bc9b9e560c13893b90dab53fb4"
    "scipy==1.18.1 d416b16cccfd70fbf62400e84d0bb2f4e6af519a45557f1692c749b37f14b315"
    "setuptools==84.2.1 ca140b45d5325a9478f880e351484f62fef15f336462e449ca0c03c873d589c2"
    "threadpoolctl==3.8.0 f1b49c82704d50f13ffae019c727b0fa4f6791a58f48f06a09c45face1be66da"
    "tokenizers==0.23.3 ec82e80e65a862275b97c3d90b7a523df8d9519ee48aeb4e9625b2cc909274e0"
    "tqdm==4.70.1 c293e525e6fef9c20e8728fd4612df02a0aa31bb5fe91ecd93e123b1b7bffa73"
    "truststore==0.10.5 9aaaedaefaf06d8b206278cf8b5012bc897f485a874503501e12d776df78951c"
    "typing_extensions==4.16.0 481caa481374e813c1b176ada14e97f1f67a4539ce9cfeb3f350d78d6370c2e8"
    "urllib3==2.8.0 0cf3cae568d36aa9576b28dfb35f11328f1cb974ca7647d9475ebb86c75ac6e3"
    "websockets==17.4 c74954409ea5789f7a60daa5f94580c00ad0b60b20751c47b35c4784877b5057"
)

wheels_ready() {
    local entry sha
    local present
    present="$(sha256sum "${WHEEL_DIR}"/*.whl 2>/dev/null | cut -d' ' -f1)" || true
    for entry in "${WHEELS[@]}"; do
        sha="${entry##* }"
        if ! grep -qx "$sha" <<< "$present"; then
            return 1
        fi
    done
    return 0
}

if wheels_ready; then
    echo "[INFO] Speech wheels already cached"
else
    echo "[INFO] Downloading aarch64 speech wheels"
    REQUIREMENTS=()
    for entry in "${WHEELS[@]}"; do
        REQUIREMENTS+=("${entry% *}")
    done
    python3 -m pip download -q --dest "$WHEEL_DIR" \
        --only-binary=:all: \
        --platform manylinux_2_28_aarch64 \
        --platform manylinux2014_aarch64 \
        --python-version 3.13 --implementation cp \
        --abi cp313 --abi abi3 --abi none \
        "${REQUIREMENTS[@]}"
    if ! wheels_ready; then
        echo "[ERROR] Downloaded wheels do not match the pinned checksums" >&2
        exit 1
    fi
fi

# faster-whisper tiny (CTranslate2) model, ~78 MB total.
while read -r file sha; do
    fetch "${WHISPER}/${file}" "${MODEL_DIR}/faster-whisper-tiny/${file}" "$sha" || exit 1
done << 'EOF'
model.bin dcb76c6586fc06cbdac6dd21f14cfd129cc4cdd9dce19bf4ffa62e59cbe6e6d1
config.json a73a28cdfe1c43ccc7202fa333d1f89c202477271407ae9a7f19afa52039cac8
tokenizer.json fb7b63191e9bb045082c79fd742a3106a12c99513ab30df4a0d47fa6cb6fd0ab
vocabulary.txt 34ce3fe1c5041027b3f8d42912270993f986dbc4bb34cf27f951e34a1e453913
EOF

# faster-whisper base (CTranslate2) model, ~140 MB total.
while read -r file sha; do
    fetch "${WHISPER_BASE}/${file}" "${MODEL_DIR}/faster-whisper-base/${file}" "$sha" || exit 1
done << 'EOF'
model.bin d01c3014881c9c6f3133c182f3d2887eb6ca1c789a7538c5c007196857a0a6a9
config.json 56a6d8110d311f19c8f0471e562832c7527f146b567275bfca59fcf7c184da9a
tokenizer.json fb7b63191e9bb045082c79fd742a3106a12c99513ab30df4a0d47fa6cb6fd0ab
vocabulary.txt 34ce3fe1c5041027b3f8d42912270993f986dbc4bb34cf27f951e34a1e453913
EOF

# faster-whisper small (CTranslate2) model, ~485 MB total. Optional: better
# Vietnamese accuracy at roughly 3x the transcription time of base.
while read -r file sha; do
    fetch "${WHISPER_SMALL}/${file}" "${MODEL_DIR}/faster-whisper-small/${file}" "$sha" || exit 1
done << 'EOF'
model.bin 3e305921506d8872816023e4c273e75d2419fb89b24da97b4fe7bce14170d671
config.json b55496ac7940a7ae47d2c01eab40edfd8701feec1229d9cce3b40014383fb828
tokenizer.json fb7b63191e9bb045082c79fd742a3106a12c99513ab30df4a0d47fa6cb6fd0ab
vocabulary.txt 34ce3fe1c5041027b3f8d42912270993f986dbc4bb34cf27f951e34a1e453913
EOF

# Piper voices: one per supported UI language, plus English for mixed replies.
fetch "${PIPER}/vi/vi_VN/vais1000/medium/vi_VN-vais1000-medium.onnx" \
    "${MODEL_DIR}/piper/vi_VN-vais1000-medium.onnx" \
    0567643f67b8329a46b3f0b549befc58e1e7e21ef558677768068d23a41d8471 || exit 1
fetch "${PIPER}/vi/vi_VN/vais1000/medium/vi_VN-vais1000-medium.onnx.json" \
    "${MODEL_DIR}/piper/vi_VN-vais1000-medium.onnx.json" \
    19240ab1eb13e5eb9c7dd00f9d1de5db08ff88d591c5008cbd24f1a25f51e13a || exit 1

fetch "${PIPER}/vi/vi_VN/25hours_single/low/vi_VN-25hours_single-low.onnx" \
    "${MODEL_DIR}/piper/vi_VN-25hours_single-low.onnx" \
    266945c4a80cb3301450c8ba6fcf6ba3542c56cf952a08a8ff3d2d4ff0ab5609 || exit 1
fetch "${PIPER}/vi/vi_VN/25hours_single/low/vi_VN-25hours_single-low.onnx.json" \
    "${MODEL_DIR}/piper/vi_VN-25hours_single-low.onnx.json" \
    344b5849f5bc585031a63b9cc75f96e2c469f3d98879d8d3acbc2fce6d470064 || exit 1

fetch "${PIPER}/en/en_US/amy/low/en_US-amy-low.onnx" \
    "${MODEL_DIR}/piper/en_US-amy-low.onnx" \
    a5a91abb7de0f104358a25aded480ddacf1ff0762886325886ec406a2e86aab3 || exit 1
fetch "${PIPER}/en/en_US/amy/low/en_US-amy-low.onnx.json" \
    "${MODEL_DIR}/piper/en_US-amy-low.onnx.json" \
    2250a9a605b8dc35a116717fadc5056695dd809e34a15d02f72a0f52d53d3ebb || exit 1

if [[ "$LANGUAGE" == "ja" ]]; then
    fetch "${PIPER}/ja/ja_JP/hi_fi_captain/medium/ja_JP-hi_fi_captain-medium.onnx" \
        "${MODEL_DIR}/piper/ja_JP-hi_fi_captain-medium.onnx" \
        03353b7ccece261223ad74de482eb7fcc7477214eae481e4202350529082258c || exit 1
    fetch "${PIPER}/ja/ja_JP/hi_fi_captain/medium/ja_JP-hi_fi_captain-medium.onnx.json" \
        "${MODEL_DIR}/piper/ja_JP-hi_fi_captain-medium.onnx.json" \
        e798dc33c968722517210bf9001330db7a0bf662dc55f68732663d1e46b3e3cb || exit 1
fi

# Spotify Soloist Connect receiver (ARM64 archive from Spotify CDN).
if [[ ! -x "${BIN_DIR}/soloist" ]]; then
    SOLOIST_TGZ="${CACHE_DIR}/soloist_release_arm64.tar.gz"
    echo "[INFO] Downloading Spotify Soloist (arm64)..."
    rm -f "$SOLOIST_TGZ"
    if ! curl -fL --retry 3 --retry-delay 2 -sS "$SOLOIST_ARM64_URL" -o "$SOLOIST_TGZ"; then
        echo "[ERROR] Failed to download ${SOLOIST_ARM64_URL}" >&2
        rm -f "$SOLOIST_TGZ"
        exit 1
    fi
    tar -xzf "$SOLOIST_TGZ" -C "$BIN_DIR" soloist
    chmod 755 "${BIN_DIR}/soloist"
fi

echo "[INFO] Speech bundle ready in ${CACHE_DIR}"
