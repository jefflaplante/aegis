#!/usr/bin/env bash
# Creates a code-signing identity for local builds of Aegis: a self-signed
# certificate and its key in your login keychain, named below.
#
# Why: an app signed "to run locally" is identified by its exact binary, so
# every rebuild looks like a new app to macOS and it asks again for the
# microphone (and can show the prompt repeatedly while an older copy is
# also around). Signed with one certificate, every build is the same app.
#
# What it is not: a developer identity. Nobody else's Mac trusts it and it
# has no Team ID. The key never leaves this Mac's keychain.
#
# Run once. To remove it later: Keychain Access > login > My Certificates >
# delete "Aegis Local Signing".
set -euo pipefail

NAME="${AEGIS_SIGN_NAME:-Aegis Local Signing}"
KEYCHAIN="${AEGIS_SIGN_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
# The system's LibreSSL: its PKCS#12 files are the kind `security` imports.
OPENSSL=/usr/bin/openssl

if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "\"$NAME\""; then
  echo "\"$NAME\" is already in your keychain."
  exit 0
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/cert.conf" <<CONF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$work/key.pem" -out "$work/cert.pem" -config "$work/cert.conf" >/dev/null 2>&1
# A throwaway password: the file exists for a moment, in a private folder.
pass="$(uuidgen)"
"$OPENSSL" pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
  -name "$NAME" -out "$work/identity.p12" -passout "pass:$pass" >/dev/null 2>&1

# -T: codesign may use the key. macOS still asks once, the first time it
# is used; choose "Always Allow".
security import "$work/identity.p12" -k "$KEYCHAIN" -P "$pass" -T /usr/bin/codesign >/dev/null

if security find-identity -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\""; then
  echo "Created \"$NAME\" in your login keychain."
  echo "The next 'make build' signs with it. macOS will ask to use the key once: choose Always Allow."
else
  echo "error: the certificate was imported but is not listed as a signing identity." >&2
  echo "       Check Keychain Access > login > My Certificates." >&2
  exit 1
fi
