#!/bin/bash
# Builds LocalFlow.app: release-builds the Swift package, assembles the bundle
# with the two inference servers inside, and ad-hoc signs it.
set -euo pipefail
cd "$(dirname "$0")/.."

WHISPER_BIN="vendor/whisper.cpp/build/bin/whisper-server"
LLAMA_BIN="vendor/llama.cpp/build/bin/llama-server"
for f in "$WHISPER_BIN" "$LLAMA_BIN"; do
    [ -x "$f" ] || { echo "$f missing — run scripts/build_vendor.sh first"; exit 1; }
done

echo "== Building LocalFlow (release) =="
swift build --package-path LocalFlow -c release

APP="build/LocalFlow.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp LocalFlow/.build/release/LocalFlow "$APP/Contents/MacOS/LocalFlow"
cp "$WHISPER_BIN" "$APP/Contents/MacOS/whisper-server"
cp "$LLAMA_BIN" "$APP/Contents/MacOS/llama-server"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>LocalFlow</string>
    <key>CFBundleIdentifier</key>
    <string>com.localflow.LocalFlow</string>
    <key>CFBundleName</key>
    <string>LocalFlow</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>LocalFlow records your voice while the dictation hotkey is held, transcribes it entirely on this Mac, and types the result at your cursor. Audio never leaves the machine.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

source scripts/signing_env.sh
if [ "$STABLE_SIGNING" = "yes" ]; then
    echo "== Signing with stable identity: $IDENTITY_CN =="
else
    echo "== Signing (ad-hoc — run scripts/setup_signing.sh for stable grants) =="
fi
codesign --force -s "$SIGN_IDENTITY" "$APP/Contents/MacOS/whisper-server"
codesign --force -s "$SIGN_IDENTITY" "$APP/Contents/MacOS/llama-server"
if [ -n "$SIGN_REQ" ]; then
    codesign --force -s "$SIGN_IDENTITY" --requirements <(echo "$SIGN_REQ") "$APP"
else
    codesign --force -s "$SIGN_IDENTITY" "$APP"
fi

echo "== Done: $APP =="
# (avoid `| head` here: with pipefail, head's early close SIGPIPEs codesign
# and fails the whole script)
codesign -dv "$APP" 2>&1 | grep -E '^(Executable|Identifier|Format)=' || true
echo "-- designated requirement --"
codesign -d -r- "$APP" 2>&1 | grep -i 'designated' || true
