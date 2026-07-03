#!/bin/bash
# Creates a stable, self-signed code-signing identity for LocalFlow, stored in
# a dedicated keychain this project controls. Signing the app with this identity
# (instead of ad-hoc) gives it a designated requirement that stays constant
# across rebuilds, so macOS keeps the Accessibility/Microphone grants you've
# already given rather than re-prompting after every build.
#
# Run ONCE. It is idempotent: if the identity already exists it exits cleanly.
# The key never leaves this Mac and is not trusted system-wide (it doesn't need
# to be — locally built apps run regardless, and TCC matches on the cert name).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/signing_env.sh

if [ "$STABLE_SIGNING" = "yes" ]; then
    echo "Signing identity '$IDENTITY_CN' already present — nothing to do."
    security find-identity -p codesigning | grep "$IDENTITY_CN"
    exit 0
fi

mkdir -p "$SIGN_DIR"
chmod 700 "$SIGN_DIR"

# Stable random passphrase for the dedicated keychain (stored locally, 0600).
if [ ! -f "$SIGN_PASS_FILE" ]; then
    (umask 077; openssl rand -base64 24 > "$SIGN_PASS_FILE")
fi
PASS="$(cat "$SIGN_PASS_FILE")"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "== Generating self-signed code-signing certificate =="
cat > "$TMP/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = $IDENTITY_CN
[v3]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
    -days 3650 -config "$TMP/openssl.cnf" 2>/dev/null
# -legacy: use SHA1/3DES so macOS's security(1) can read the PKCS#12
# (OpenSSL 3's modern defaults fail MAC verification on import).
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$IDENTITY_CN" -out "$TMP/identity.p12" -passout pass:localflow

echo "== Creating dedicated signing keychain =="
security delete-keychain "$SIGN_KEYCHAIN" 2>/dev/null || true
security create-keychain -p "$PASS" "$SIGN_KEYCHAIN"
security set-keychain-settings "$SIGN_KEYCHAIN"   # disable auto-lock timeout
security unlock-keychain -p "$PASS" "$SIGN_KEYCHAIN"

echo "== Importing identity =="
security import "$TMP/identity.p12" -k "$SIGN_KEYCHAIN" -P localflow \
    -T /usr/bin/codesign -T /usr/bin/security -A
# Open the key's partition list so codesign never shows a GUI auth prompt.
security set-key-partition-list -S apple-tool:,apple:,codesign: \
    -s -k "$PASS" "$SIGN_KEYCHAIN" >/dev/null 2>&1

echo "== Adding keychain to the search list =="
# Preserve existing keychains; just add ours.
EXISTING=$(security list-keychains -d user | sed -e 's/[",]//g' | xargs)
# shellcheck disable=SC2086
security list-keychains -d user -s "$SIGN_KEYCHAIN" $EXISTING

echo "== Result =="
security find-identity -p codesigning | grep "$IDENTITY_CN" \
    && echo "Signing identity ready." \
    || { echo "FAILED: identity not found after setup"; exit 1; }
