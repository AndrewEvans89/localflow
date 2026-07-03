# Sourced by build_app.sh and install_app.sh. Selects the code-signing
# identity: the stable self-signed "LocalFlow Local Signing" cert if it exists
# (created by scripts/setup_signing.sh), otherwise ad-hoc. When the stable
# identity is used, the app's designated requirement is pinned to the cert's
# Common Name + bundle id so it stays constant across rebuilds — which is what
# lets macOS keep your Accessibility/Microphone grants instead of re-prompting.

IDENTITY_CN="LocalFlow Local Signing"
BUNDLE_ID="com.localflow.LocalFlow"
SIGN_DIR="$HOME/Library/Application Support/LocalFlow/signing"
SIGN_KEYCHAIN="$SIGN_DIR/localflow-signing.keychain-db"
SIGN_PASS_FILE="$SIGN_DIR/keychain-password"

# Unlock the dedicated signing keychain (no-op if it doesn't exist yet).
if [ -f "$SIGN_KEYCHAIN" ] && [ -f "$SIGN_PASS_FILE" ]; then
    security unlock-keychain -p "$(cat "$SIGN_PASS_FILE")" "$SIGN_KEYCHAIN" 2>/dev/null || true
fi

# Note: no -v. A self-signed cert is usable for signing but not "trusted", so
# it only appears in the full (non-validated) identity list.
if security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY_CN"; then
    SIGN_IDENTITY="$IDENTITY_CN"
    STABLE_SIGNING="yes"
    SIGN_REQ="designated => identifier \"$BUNDLE_ID\" and certificate leaf[subject.CN] = \"$IDENTITY_CN\""
else
    SIGN_IDENTITY="-"   # ad-hoc fallback
    STABLE_SIGNING="no"
    SIGN_REQ=""
fi
