#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: LycorisOSS
# SPDX-License-Identifier: Apache-2.0
#
# Builds the offline LLM bundle for the Raspberry Pi appliance image: an
# aarch64 llama.cpp server and the Qwen2.5 1.5B Q4_K_M model. The model
# checksum is read from the Hugging Face API and cached beside the download.
#
# Usage: scripts/llm_bundle.sh <cache-dir> [--server <path>] [--model-url <url>]
#                                  [--refresh]
#
# The server is compiled from the latest llama.cpp release tag unless --server
# points at an existing aarch64 binary. Set LLAMA_CPP_REF to pin a tag and
# --refresh to rebuild. A cross toolchain is required:
#   sudo apt install cmake g++-aarch64-linux-gnu
#

set -euo pipefail

CACHE_DIR="${1:?usage: llm_bundle.sh <cache-dir> [--server <path>] [--model-url <url>] [--refresh]}"
shift || true

MODEL_REPO="Qwen/Qwen2.5-1.5B-Instruct-GGUF"
MODEL_NAME="qwen2.5-1.5b-instruct-q4_k_m.gguf"
DEFAULT_MODEL_URL="https://huggingface.co/${MODEL_REPO}/resolve/main/${MODEL_NAME}"
MODEL_URL="$DEFAULT_MODEL_URL"
MODEL_SHA=""
SERVER_BIN=""
REFRESH=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --server)
            SERVER_BIN="$2"
            shift 2
            ;;
        --model-url)
            MODEL_URL="$2"
            shift 2
            ;;
        --refresh)
            REFRESH=1
            shift
            ;;
        -h|--help)
            echo "Usage: $0 <cache-dir> [--server <path>] [--model-url <url>] [--refresh]"
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

BIN_DIR="${CACHE_DIR}/bin"
LIB_DIR="${CACHE_DIR}/lib"
MODEL_DIR="${CACHE_DIR}/models"
LICENSE_DIR="${CACHE_DIR}/licenses"
mkdir -p "$BIN_DIR" "$LIB_DIR" "$MODEL_DIR" "$LICENSE_DIR"

if ! command -v python3 >/dev/null 2>&1; then
    echo "[ERROR] python3 is required to read the model checksum" >&2
    exit 1
fi

fetch() {
    local url="$1" dest="$2" sha="${3:-}"
    mkdir -p "$(dirname "$dest")"
    if [[ -n "$sha" && -f "$dest" ]] &&
        echo "${sha}  ${dest}" | sha256sum -c --status -; then
        return 0
    fi
    if [[ -z "$sha" && -f "$dest" ]]; then
        return 0
    fi
    echo "[INFO] Fetching ${dest##*/}"
    rm -f "$dest"
    if ! curl -fL --retry 3 --retry-delay 2 -sS "$url" -o "$dest"; then
        echo "[ERROR] Failed to download ${url}" >&2
        rm -f "$dest"
        return 1
    fi
    if [[ -n "$sha" ]]; then
        if ! echo "${sha}  ${dest}" | sha256sum -c --status -; then
            echo "[ERROR] Checksum mismatch for ${dest}; removing." >&2
            rm -f "$dest"
            return 1
        fi
    else
        echo "[WARN] No checksum available for ${dest##*/}" >&2
    fi
}

hf_lfs_sha() {
    local repo="$1" file="$2"
    curl -fsSL --retry 3 "https://huggingface.co/api/models/${repo}/tree/main" |
        python3 -c '
import json
import sys

target = sys.argv[1]
for entry in json.load(sys.stdin):
    if entry.get("path") == target and entry.get("lfs"):
        print(entry["lfs"]["oid"])
        break
' "$file"
}

install_server() {
    local src="$1"
    if [[ ! -f "$src" ]]; then
        echo "[ERROR] llama-server not found: ${src}" >&2
        exit 1
    fi
    if command -v file >/dev/null 2>&1; then
        if ! file "$src" | grep -q 'aarch64'; then
            echo "[ERROR] ${src} is not an aarch64 binary" >&2
            exit 1
        fi
    fi
    cp "$src" "${BIN_DIR}/llama-server"
    chmod 755 "${BIN_DIR}/llama-server"
}

build_server() {
    if ! command -v cmake >/dev/null 2>&1; then
        echo "[ERROR] cmake is required to build llama-server" >&2
        exit 1
    fi
    if ! command -v git >/dev/null 2>&1; then
        echo "[ERROR] git is required to fetch llama.cpp" >&2
        exit 1
    fi

    local cross=0
    case "$(uname -m)" in
        aarch64 | arm64) ;;
        *)
            if command -v aarch64-linux-gnu-g++ >/dev/null 2>&1 &&
                command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
                cross=1
            else
                echo "[ERROR] Install g++-aarch64-linux-gnu, or pass --server <aarch64 llama-server>" >&2
                exit 1
            fi
            ;;
    esac

    local ref="${LLAMA_CPP_REF:-}"
    if [[ -z "$ref" ]]; then
        ref="$(curl -fsSL --retry 3 \
            https://api.github.com/repos/ggml-org/llama.cpp/releases/latest |
            python3 -c 'import json, sys; print(json.load(sys.stdin).get("tag_name", ""))' ||
            true)"
    fi
    if [[ -z "$ref" ]]; then
        ref="master"
    fi

    local src="${CACHE_DIR}/llama.cpp-${ref}"
    if [[ ! -d "${src}/.git" ]]; then
        echo "[INFO] Fetching llama.cpp ${ref}"
        rm -rf "$src"
        if ! git clone --depth 1 --branch "$ref" \
            https://github.com/ggml-org/llama.cpp.git "$src"; then
            echo "[ERROR] Failed to fetch llama.cpp ${ref}" >&2
            exit 1
        fi
    fi

    local build="${CACHE_DIR}/llama-build-${ref}"
    local args=(
        -S "$src" -B "$build"
        -DCMAKE_BUILD_TYPE=Release
        -DGGML_NATIVE=OFF
        -DGGML_OPENMP=OFF
        -DGGML_BACKEND_DL=OFF
        -DLLAMA_CURL=OFF
        -DLLAMA_BUILD_SERVER=ON
        -DLLAMA_BUILD_TESTS=OFF
        -DLLAMA_BUILD_EXAMPLES=OFF
        -DBUILD_SHARED_LIBS=OFF
    )
    if [[ "$cross" -eq 1 ]]; then
        args+=(
            -DCMAKE_SYSTEM_NAME=Linux
            -DCMAKE_SYSTEM_PROCESSOR=aarch64
            -DCMAKE_C_COMPILER=aarch64-linux-gnu-gcc
            -DCMAKE_CXX_COMPILER=aarch64-linux-gnu-g++
        )
    fi

    local flags
    for flags in "-static" "-static-libstdc++ -static-libgcc" ""; do
        rm -rf "$build"
        echo "[INFO] Building llama-server (${ref})"
        if cmake "${args[@]}" "-DCMAKE_EXE_LINKER_FLAGS=${flags}" >/dev/null &&
            cmake --build "$build" --target llama-server -j"$(nproc)"; then
            local bin
            bin="$(find "$build" -type f -name llama-server -perm -u+x \
                | head -n 1)"
            if [[ -n "$bin" ]]; then
                find "$build" -type f -name '*.so*' -exec cp -a {} "$LIB_DIR/" \;
                if [[ -f "${src}/LICENSE" ]]; then
                    cp "${src}/LICENSE" "${LICENSE_DIR}/llama.cpp.LICENSE"
                fi
                install_server "$bin"
                rm -rf "$src" "$build"
                return 0
            fi
        fi
        echo "[WARN] llama.cpp build failed with linker flags '${flags:-default}'" >&2
    done

    echo "[ERROR] Unable to build llama-server" >&2
    exit 1
}

if [[ "$MODEL_URL" == "$DEFAULT_MODEL_URL" ]]; then
    MODEL_SHA_FILE="${MODEL_DIR}/${MODEL_NAME}.sha256"
    if [[ -f "$MODEL_SHA_FILE" ]]; then
        MODEL_SHA="$(tr -d '[:space:]' < "$MODEL_SHA_FILE")"
    fi
    if [[ -z "$MODEL_SHA" ]]; then
        MODEL_SHA="$(hf_lfs_sha "$MODEL_REPO" "$MODEL_NAME" || true)"
        if [[ -z "$MODEL_SHA" ]]; then
            echo "[ERROR] Could not read the model checksum from Hugging Face" >&2
            exit 1
        fi
        printf '%s\n' "$MODEL_SHA" > "$MODEL_SHA_FILE"
    fi
fi

if [[ -x "${BIN_DIR}/llama-server" && "$REFRESH" -eq 0 ]]; then
    echo "[INFO] llama-server already cached"
elif [[ -n "$SERVER_BIN" ]]; then
    install_server "$SERVER_BIN"
else
    build_server
fi

fetch "$MODEL_URL" "${MODEL_DIR}/${MODEL_NAME}" "$MODEL_SHA"

if [[ "$MODEL_URL" == "$DEFAULT_MODEL_URL" && ! -f "${LICENSE_DIR}/qwen2.5.LICENSE" ]]; then
    if ! curl -fL --retry 3 -sS \
        "https://huggingface.co/${MODEL_REPO}/resolve/main/LICENSE" \
        -o "${LICENSE_DIR}/qwen2.5.LICENSE"; then
        echo "[WARN] Could not download the Qwen2.5 license text" >&2
    fi
fi

echo "[INFO] LLM bundle ready in ${CACHE_DIR}"
du -h "${BIN_DIR}/llama-server" "${MODEL_DIR}/${MODEL_NAME}" 2>/dev/null || true
