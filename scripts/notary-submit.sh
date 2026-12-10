#!/usr/bin/env bash
# Sends one file (a zip of the app, or a disk image) to Apple's notary
# service and waits for the answer. Succeeds only when Apple accepts it;
# otherwise prints Apple's log, which names what it objected to.
#
#   notary-submit.sh <file>
#
# Credentials, one of:
#   NOTARY_PROFILE=name   saved in the keychain by `make notary-login`
#                         (the default, "aegis-notary")
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#                         an App Store Connect API key, for CI
set -euo pipefail

file="${1:-}"
if [ -z "$file" ] || [ ! -f "$file" ]; then
  echo "usage: notary-submit.sh <file>" >&2
  exit 2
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

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
result="$work/result.json"

echo "Sending $(basename "$file") to Apple's notary service (usually a few minutes)..."
# The answer is read from the JSON, whatever the exit status: a rejected
# file is the case where Apple's log matters most.
xcrun notarytool submit "$file" "${auth[@]}" --wait --output-format json > "$result" || true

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
  echo "error: Apple did not accept it (status: ${state:-unknown}, submission $id)." >&2
  echo "Apple's log:" >&2
  xcrun notarytool log "$id" "${auth[@]}" >&2 || true
  exit 1
fi
echo "Accepted (submission $id)"
