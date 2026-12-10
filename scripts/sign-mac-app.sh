#!/usr/bin/env bash
# Signs a built Aegis.app again with one identity: the code inside it first
# (frameworks, libraries, helpers), then the app with its entitlements and
# the hardened runtime.
#
#   sign-mac-app.sh <Aegis.app> <identity> [--timestamp]
#
# <identity> is a certificate name from `security find-identity`, or "-"
# for an ad hoc signature.
#
# --timestamp asks Apple's server for a secure timestamp. Notarization
# needs one; everyday local builds skip it so they work offline.
#
# Xcode builds the app "to run locally", with no team, so the app and the
# embedded TailscaleKit framework share no Team ID. The project therefore
# switches library validation off, or the hardened runtime would refuse to
# load the framework. Signed here with a team certificate (Developer ID,
# Apple Development or Apple Distribution) both carry the same team, so
# that exception is removed again: the app then loads only Apple's code and
# code signed by your team. KEEP_LIBRARY_VALIDATION_OFF=1 leaves it in.
set -euo pipefail

PLISTBUDDY="${PLISTBUDDY:-/usr/libexec/PlistBuddy}"

app="${1:-}"
identity="${2:-}"
timestamp="--timestamp=none"
if [ "${3:-}" = "--timestamp" ]; then timestamp="--timestamp"; fi

if [ -z "$app" ] || [ -z "$identity" ]; then
  echo "usage: sign-mac-app.sh <Aegis.app> <identity|-> [--timestamp]" >&2
  exit 2
fi
if [ ! -d "$app/Contents" ]; then
  echo "error: no app at $app" >&2
  exit 1
fi

# codesign is given the certificate's SHA-1 hash, not its name: two valid
# certificates can share a name (a renewed Developer ID, say) and codesign
# refuses an ambiguous one. The name still decides what kind it is.
sign_with="$identity"
name="$identity"
if [ "$identity" != "-" ]; then
  rows="$(security find-identity -p codesigning 2>/dev/null \
    | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "\(.*\)".*$/\1 \2/p' || true)"
  if printf '%s' "$identity" | grep -q -x '[0-9A-Fa-f]\{40\}'; then
    found="$(printf '%s\n' "$rows" | grep -i -m 1 "^$identity " | cut -d' ' -f2- || true)"
    if [ -n "$found" ]; then name="$found"; fi
  else
    found="$(printf '%s\n' "$rows" | grep -m 1 -F " $identity" | cut -d' ' -f1 || true)"
    if [ -n "$found" ]; then sign_with="$found"; fi
  fi
fi

team_signed=0
case "$name" in
  "Developer ID Application: "*|"Apple Development: "*|"Apple Distribution: "*) team_signed=1 ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ent="$work/app.entitlements"

codesign -d --entitlements - --xml "$app" > "$ent" 2>/dev/null || true
if [ ! -s "$ent" ]; then
  echo "error: could not read the app's entitlements" >&2
  exit 1
fi

if [ "$team_signed" = 1 ]; then
  if [ "${KEEP_LIBRARY_VALIDATION_OFF:-0}" != 1 ]; then
    "$PLISTBUDDY" -c "Delete :com.apple.security.cs.disable-library-validation" "$ent" >/dev/null 2>&1 || true
  fi
  # Lets a debugger attach. Apple's notary service rejects it, and a
  # Release build should not carry it.
  "$PLISTBUDDY" -c "Delete :com.apple.security.get-task-allow" "$ent" >/dev/null 2>&1 || true
fi

# Code inside the app, deepest first: a bundle must be signed after what it
# contains. SwiftPM's resource bundles (*.bundle) hold no code and are
# sealed by the app's own signature.
find "$app/Contents" -depth \
  \( -name '*.dylib' -o -name '*.framework' -o -name '*.xpc' -o -name '*.appex' \) -print0 \
  | while IFS= read -r -d '' item; do
      codesign --force --options runtime "$timestamp" --sign "$sign_with" "$item"
    done

# Helper executables beside the main one.
main="$("$PLISTBUDDY" -c "Print :CFBundleExecutable" "$app/Contents/Info.plist" 2>/dev/null || true)"
if [ -d "$app/Contents/MacOS" ]; then
  for helper in "$app/Contents/MacOS"/*; do
    [ -f "$helper" ] || continue
    [ "$(basename "$helper")" = "$main" ] && continue
    codesign --force --options runtime "$timestamp" --sign "$sign_with" "$helper"
  done
fi

codesign --force --options runtime "$timestamp" --entitlements "$ent" --sign "$sign_with" "$app"

# A certificate macOS trusts must verify. A local, self-made one is not a
# trusted one, so there a failure is only reported.
if ! codesign --verify --deep --strict "$app"; then
  if [ "$team_signed" = 1 ] || [ "$identity" = "-" ]; then
    echo "error: the signed app does not verify" >&2
    exit 1
  fi
  echo "warning: codesign could not verify the app; it may still run (a local identity is not a trusted one)" >&2
fi

if [ "$identity" = "-" ]; then
  echo "Signed ad hoc"
else
  echo "Signed as $name"
fi
