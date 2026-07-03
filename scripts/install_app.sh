#!/bin/bash
# Installs build/LocalFlow.app to /Applications as the single canonical bundle,
# stops any running instance, and clears stale permission grants so macOS
# re-prompts cleanly for the new location. Because the app is ad-hoc signed,
# its Accessibility/Microphone grants must be re-approved after this — that's
# expected and only needs doing once (until the next rebuild).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/signing_env.sh

SRC="build/LocalFlow.app"
DST="/Applications/LocalFlow.app"

[ -d "$SRC" ] || { echo "$SRC not found — run 'make app' first"; exit 1; }

echo "== Stopping any running instance =="
pkill -x LocalFlow 2>/dev/null || true
pkill -f "LocalFlow.app/Contents/MacOS/whisper-server" 2>/dev/null || true
pkill -f "LocalFlow.app/Contents/MacOS/llama-server" 2>/dev/null || true
sleep 1

echo "== Installing to $DST =="
rm -rf "$DST"
cp -R "$SRC" "$DST"
# Remove the staging copy so LaunchServices has one bundle for this bundle id.
rm -rf "$SRC"

echo "== Verifying signature =="
codesign -v --deep --strict "$DST" && echo "signature OK"

if [ "$STABLE_SIGNING" = "yes" ]; then
    echo "== Stable signing in use — existing Accessibility/Microphone grants carry over =="
else
    echo "== Ad-hoc signing — clearing stale grants (re-approval needed once) =="
    tccutil reset Accessibility "$BUNDLE_ID" 2>/dev/null || true
    tccutil reset Microphone "$BUNDLE_ID" 2>/dev/null || true
fi

echo "== Done. Launch with: open $DST =="
