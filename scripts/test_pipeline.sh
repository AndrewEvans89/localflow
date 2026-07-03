#!/bin/bash
# End-to-end proof of the audio → transcript → cleanup pipeline, with no GUI,
# microphone, or macOS permissions involved. Starts both inference servers on
# test ports, then runs `LocalFlow pipeline` — the EXACT code path the app
# uses (same clients, prompt, and validation guards) — on sample WAVs and
# asserts on the output.
set -euo pipefail
cd "$(dirname "$0")/.."

MODELS_DIR="$HOME/Library/Application Support/LocalFlow/models"
WHISPER_BIN="vendor/whisper.cpp/build/bin/whisper-server"
LLAMA_BIN="vendor/llama.cpp/build/bin/llama-server"
WHISPER_PORT=18752
LLAMA_PORT=18753

for f in "$WHISPER_BIN" "$LLAMA_BIN"; do
    [ -x "$f" ] || { echo "FAIL: $f missing — run scripts/build_vendor.sh"; exit 1; }
done
for f in "$MODELS_DIR/ggml-large-v3-turbo-q8_0.bin" "$MODELS_DIR/qwen2.5-3b-instruct-q4_k_m.gguf"; do
    [ -s "$f" ] || { echo "FAIL: $f missing — run scripts/download_models.sh"; exit 1; }
done

echo "== Building LocalFlow =="
swift build --package-path LocalFlow -c debug > /dev/null
CLI="LocalFlow/.build/debug/LocalFlow"

echo "== Starting servers =="
"$WHISPER_BIN" -m "$MODELS_DIR/ggml-large-v3-turbo-q8_0.bin" \
    --host 127.0.0.1 --port $WHISPER_PORT -l en > /tmp/localflow_test_whisper.log 2>&1 &
WHISPER_PID=$!
"$LLAMA_BIN" -m "$MODELS_DIR/qwen2.5-3b-instruct-q4_k_m.gguf" \
    --host 127.0.0.1 --port $LLAMA_PORT -c 4096 -ngl 99 --no-webui > /tmp/localflow_test_llama.log 2>&1 &
LLAMA_PID=$!
trap 'kill $WHISPER_PID $LLAMA_PID 2>/dev/null || true' EXIT

wait_healthy() {
    local url="$1" name="$2" require200="$3"
    for _ in $(seq 1 120); do
        code=$(curl -s -o /dev/null -w '%{http_code}' -m 2 "$url" || true)
        if [ "$require200" = "yes" ] && [ "$code" = "200" ]; then return 0; fi
        if [ "$require200" = "no" ] && [ "$code" != "000" ]; then return 0; fi
        sleep 0.5
    done
    echo "FAIL: $name did not become healthy"; tail -5 "/tmp/localflow_test_${name}.log"; exit 1
}
wait_healthy "http://127.0.0.1:$WHISPER_PORT/" whisper no
wait_healthy "http://127.0.0.1:$LLAMA_PORT/health" llama yes
echo "Both servers healthy."

run_case() {
    local wav="$1"
    echo "== Pipeline: $wav ==" >&2
    "$CLI" pipeline --wav "$wav" --whisper-port $WHISPER_PORT --llama-port $LLAMA_PORT
}

OUT_FILLERS=$(run_case assets/sample/fillers.wav)
echo "$OUT_FILLERS"
OUT_CLEAN=$(run_case assets/sample/clean.wav)
echo "$OUT_CLEAN"

echo "== Assertions =="
python3 - "$OUT_FILLERS" "$OUT_CLEAN" <<'EOF'
import json, re, sys

fillers = json.loads(sys.argv[1])
clean = json.loads(sys.argv[2])
failures = []

def check(cond, msg):
    if cond:
        print(f"PASS: {msg}")
    else:
        failures.append(msg)
        print(f"FAIL: {msg}")

# --- fillers.wav: spoken with "um", "uh", "you know" ---
raw, final = fillers["raw"], fillers["final"]
low_final = " " + final.lower() + " "
check("meeting" in raw.lower() and "friday" in raw.lower(),
      "raw transcript captured the content (meeting/Friday)")
check(not fillers["usedFallback"], "cleanup pass ran (no fallback)")
check("you know" not in low_final and not re.search(r"\b(um|uh)\b", low_final),
      "fillers removed from final text")
for word in ("meeting", "friday", "report"):
    check(word in final.lower(), f"final text kept content word: {word}")
check(final[:1].isupper() and final.rstrip()[-1] in ".!?",
      "final text is capitalized and punctuated")

# --- clean.wav: dictated question-free simple text ---
# Compare on words only: Whisper's punctuation ("Hello, world.") isn't ours to
# control, so normalize it away before the content check.
def words(s):
    return " ".join(re.sub(r"[^a-z0-9 ]", " ", s.lower()).split())
check("hello world" in words(clean["raw"]), "clean sample transcribed")
check("hello world" in words(clean["final"]), "clean sample content preserved after cleanup")

if failures:
    print(f"\n{len(failures)} assertion(s) FAILED")
    sys.exit(1)
print("\nAll pipeline assertions passed.")
EOF
