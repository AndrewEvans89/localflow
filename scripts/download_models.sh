#!/bin/bash
# Downloads the STT and cleanup models (~3 GB total) into
# ~/Library/Application Support/LocalFlow/models/.
# This is the only step that needs the network; everything at runtime is offline.
set -euo pipefail

MODELS_DIR="$HOME/Library/Application Support/LocalFlow/models"
mkdir -p "$MODELS_DIR"

WHISPER_MODEL="ggml-large-v3-turbo-q8_0.bin"
WHISPER_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$WHISPER_MODEL"

LLM_MODEL="qwen2.5-3b-instruct-q4_k_m.gguf"
LLM_URL="https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/$LLM_MODEL"

download() {
    local url="$1" dest="$2"
    if [ -s "$dest" ]; then
        echo "Already present: $dest"
    else
        echo "Downloading $(basename "$dest") ..."
        curl -L --fail --progress-bar -o "$dest.partial" "$url"
        mv "$dest.partial" "$dest"
    fi
}

download "$WHISPER_URL" "$MODELS_DIR/$WHISPER_MODEL"
download "$LLM_URL" "$MODELS_DIR/$LLM_MODEL"

echo "== Models =="
ls -la "$MODELS_DIR"
