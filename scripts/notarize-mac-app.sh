#!/usr/bin/env bash
# Sends a Developer ID signed Aegis.app to Apple's notary service, staples
# the ticket to the app and writes the zip to hand out.
#
#   notarize-mac-app.sh <Aegis.app> <version> <output-dir>
#
# A notarized app opens on any Mac without the "Apple could not verify"
# warning and without clearing the download flag by hand.
#
# Credentials, one of:
#   NOTARY_PROFILE=name   saved in the keychain by `make notary-login`
#                         (the default, "aegis-notary")
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                         an App Store Connect API key, for CI
#
# The app must already be signed with a Developer ID Application
# certificate, the hardened runtime and a secure timestamp
# (sign-mac-app.sh ... --timestamp).
set -euo pipefail

app="${1:-}"
version="${2:-}"
out="${3:-}"
if [ -z "$app" ] || [ -z "$version" ] || [ -z "$out" ]; then
  echo "usage: notarize-mac-app.sh <Aegis.app> <version> <output-dir>" >&2
  exit 2
fi
if [ ! -d "$app/Contents" ]; then
  echo "error: no app at $app" >&2
  exit 1
fi

if [ -n "${NOTARY_KEY_PATH:-}" ]; then
  if [ -z "${NOTARY_KEY_ID:-}" ] || [ -z "${NOTARY_ISSUER_ID:-}" ]; then
    echo "error: NOTARY_KEY_PATH needs NOTARY_KEY_ID and NOTARY_ISSUER_ID" >&2
    exit 1
  fi
  auth=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
else
  auth=(--keychain-profile "${NOTARY_PROFILE:-aegis-notary}")
fi

details="$(codesign -d --verbose=2 "$app" 2>&1 || true)"
if ! printf '%s\n' "$details" | grep -q '^Authority=Developer ID Application: '; then
  echo "error: the app is not signed with a Developer ID Application certificate." >&2
  echo "       'make signing-status' shows what this Mac signs with." >&2
  exit 1
fi
if ! printf '%s\n' "$details" | grep -q '^Timestamp='; then
  echo "error: the signature has no secure timestamp (sign with --timestamp)." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
upload="$work/Aegis.zip"
result="$work/result.json"

ditto -c -k --sequesterRsrc --keepParent "$app" "$upload"

echo "Sending to Apple's notary service (usually a few minutes)..."
# The answer is read from the JSON, whatever the exit status: a rejected
# app is the case where Apple's log matters most.
xcrun notarytool submit "$upload" "${auth[@]}" --wait --output-format json > "$result" || true

id="$(plutil -extract id raw -o - "$result" 2>/dev/null || true)"
state="$(plutil -extract status raw -o - "$result" 2>/dev/null || true)"
if [ -z "$id" ]; then
  cat "$result" 2>/dev/null || true
  echo >&2
  echo "error: the upload did not go through (see above)." >&2
  echo "       For a saved profile, 'make notary-login' sets up the credentials." >&2
  exit 1
fi
if [ "$state" != "Accepted" ]; then
  # Ask again: the first answer may have been cut short.
  xcrun notarytool info "$id" "${auth[@]}" --output-format json > "$result" 2>/dev/null || true
  again="$(plutil -extract status raw -o - "$result" 2>/dev/null || true)"
  if [ -n "$again" ]; then state="$again"; fi
fi
if [ "$state" != "Accepted" ]; then
  echo "error: Apple did not accept the app (status: ${state:-unknown}, submission $id)." >&2
  echo "Apple's log:" >&2
  xcrun notarytool log "$id" "${auth[@]}" >&2 || true
  exit 1
fi
echo "Accepted (submission $id)"

# The ticket goes into the app, so it opens offline too.
xcrun stapler staple "$app"
xcrun stapler validate "$app"

# What Gatekeeper will say on another Mac. A warning only: the check itself
# can be switched off on a managed Mac.
if ! spctl --assess --type execute --verbose=2 "$app"; then
  echo "warning: Gatekeeper did not accept the app on this Mac (see above)." >&2
fi

mkdir -p "$out"
zip="$out/Aegis-${version}-macos.zip"
rm -f "$zip" "$zip.sha256"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
( cd "$out" && shasum -a 256 "$(basename "$zip")" > "$(basename "$zip").sha256" )
echo "Notarized: $zip"
