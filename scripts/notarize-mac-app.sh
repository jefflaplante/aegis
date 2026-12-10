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

ditto -c -k --sequesterRsrc --keepParent "$app" "$upload"
"$(dirname "$0")/notary-submit.sh" "$upload"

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
