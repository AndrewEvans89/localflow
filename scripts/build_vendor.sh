#!/bin/bash
# Clones and builds whisper.cpp and llama.cpp as static, Metal-enabled binaries.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p vendor

# Pinned to the exact commits this project was built and verified against, so a
# fresh clone reproduces a known-good build instead of tracking upstream HEAD
# (which can break the server API or build flags without warning). To move to a
# newer upstream, bump these SHAs and re-run `make vendor`.
WHISPER_COMMIT="6fc7c33b4c3a2cec83e4b65abd5e96a890480375"
LLAMA_COMMIT="fdb1db877c526ec90f668eca1b858da5dba85560"

# Shallow-fetch a single pinned commit (GitHub allows fetching by full SHA).
clone_pinned() {
    local url="$1" dir="$2" sha="$3"
    [ -d "$dir" ] && return 0
    git init -q "$dir"
    git -C "$dir" remote add origin "$url"
    git -C "$dir" fetch -q --depth 1 origin "$sha"
    git -C "$dir" checkout -q FETCH_HEAD
}

clone_pinned https://github.com/ggml-org/whisper.cpp.git vendor/whisper.cpp "$WHISPER_COMMIT"
clone_pinned https://github.com/ggml-org/llama.cpp.git   vendor/llama.cpp   "$LLAMA_COMMIT"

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
