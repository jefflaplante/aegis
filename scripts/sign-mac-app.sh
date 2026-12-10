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

team_signed=0
case "$identity" in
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
      codesign --force --options runtime "$timestamp" --sign "$identity" "$item"
    done

# Helper executables beside the main one.
main="$("$PLISTBUDDY" -c "Print :CFBundleExecutable" "$app/Contents/Info.plist" 2>/dev/null || true)"
if [ -d "$app/Contents/MacOS" ]; then
  for helper in "$app/Contents/MacOS"/*; do
    [ -f "$helper" ] || continue
    [ "$(basename "$helper")" = "$main" ] && continue
    codesign --force --options runtime "$timestamp" --sign "$identity" "$helper"
  done
fi

codesign --force --options runtime "$timestamp" --entitlements "$ent" --sign "$identity" "$app"

codesign --verify --deep --strict "$app"

if [ "$identity" = "-" ]; then
  echo "Signed ad hoc"
else
  echo "Signed as $identity"
fi
