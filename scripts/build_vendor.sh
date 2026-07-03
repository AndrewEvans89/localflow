#!/bin/bash
# Clones and builds whisper.cpp and llama.cpp as static, Metal-enabled binaries.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p vendor

if [ ! -d vendor/whisper.cpp ]; then
    git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git vendor/whisper.cpp
fi
if [ ! -d vendor/llama.cpp ]; then
    git clone --depth 1 https://github.com/ggml-org/llama.cpp.git vendor/llama.cpp
fi

echo "== Building whisper.cpp (static) =="
cmake -S vendor/whisper.cpp -B vendor/whisper.cpp/build \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF
cmake --build vendor/whisper.cpp/build --config Release -j -t whisper-server -t whisper-cli

echo "== Building llama.cpp (static) =="
cmake -S vendor/llama.cpp -B vendor/llama.cpp/build \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DLLAMA_BUILD_TESTS=OFF
cmake --build vendor/llama.cpp/build --config Release -j -t llama-server

echo "== Done =="
ls -la vendor/whisper.cpp/build/bin/whisper-server vendor/llama.cpp/build/bin/llama-server
