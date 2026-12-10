#!/usr/bin/env bash
# Checks scripts/signing.sh and scripts/sign-mac-app.sh against stand-ins
# for `security`, `openssl`, `codesign` and PlistBuddy, so the choices they
# make (which certificate, which team, what gets signed in what order) are
# tested without any real certificate. Runs anywhere with bash.
#
#   ./scripts/test-signing.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
bin="$work/bin"
mkdir -p "$bin"
fails=0

check() { # name, expected, actual
  if [ "$2" = "$3" ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1"
    echo "      expected: $2"
    echo "      actual:   $3"
    fails=$((fails + 1))
  fi
}

# --- stand-ins ---------------------------------------------------------

# `security find-identity [-v] -p codesigning` prints $FAKE_VALID (and, without
# -v, $FAKE_UNTRUSTED too). `security find-certificate -c NAME -p` prints NAME
# for the openssl stand-in to look up.
cat > "$bin/security" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  find-identity)
    valid_only=0
    for a in "$@"; do [ "$a" = "-v" ] && valid_only=1; done
    n=0
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      n=$((n + 1)); printf '  %d) %040d "%s"\n' "$n" "$n" "$name"
    done <<LIST
${FAKE_VALID:-}
LIST
    if [ "$valid_only" = 0 ]; then
      while IFS= read -r name; do
        [ -n "$name" ] || continue
        n=$((n + 1)); printf '  %d) %040d "%s" (CSSMERR_TP_NOT_TRUSTED)\n' "$n" "$n" "$name"
      done <<LIST
${FAKE_UNTRUSTED:-}
LIST
    fi
    echo "     $n identities found" ;;
  find-certificate)
    # -c NAME -p prints the first certificate with the name; -a ... -Z
    # prints every one, each after its "SHA-1 hash:" line.
    all=0; name=""; prev=""
    for a in "$@"; do
      [ "$a" = "-a" ] && all=1
      [ "$prev" = "-c" ] && name="$a"
      prev="$a"
    done
    n=0
    while IFS= read -r candidate; do
      [ -n "$candidate" ] || continue
      n=$((n + 1))
      [ "$candidate" = "$name" ] || continue
      hash="$(printf '%040d' "$n")"
      if [ "$all" = 1 ]; then echo "SHA-1 hash: $hash"; fi
      echo "-----BEGIN CERTIFICATE-----"
      echo "$candidate@$hash"
      echo "-----END CERTIFICATE-----"
      [ "$all" = 1 ] || break
    done <<LIST
${FAKE_VALID:-}
LIST
    ;;
esac
STUB

# Turns the certificate from the stand-in above into a subject line. The
# team comes from $FAKE_TEAMS: lines of "name@hash=TEAMID" or "name=TEAMID".
cat > "$bin/openssl" <<'STUB'
#!/usr/bin/env bash
entry="$(grep -v '^-----' | head -n 1)"
name="${entry%@*}"
team="$(printf '%s\n' "${FAKE_TEAMS:-}" | grep -F -m 1 "$entry=" | sed 's/^.*=//')"
if [ -z "$team" ]; then
  team="$(printf '%s\n' "${FAKE_TEAMS:-}" | grep -m 1 "^$name=" | sed 's/^.*=//')"
fi
echo "subject= /UID=ABCDEFGHIJ/CN=$name/OU=$team/O=Example Person/C=US"
STUB

# Records every call, one line each, and prints entitlements on request.
cat > "$bin/codesign" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = "-d" ]; then
  cat "$FAKE_ENTITLEMENTS"
  exit 0
fi
printf '%s\n' "$*" >> "$FAKE_LOG"
STUB

# Delete removes the line holding the key; Print gives the executable name.
cat > "$bin/plistbuddy" <<'STUB'
#!/usr/bin/env bash
command="$2"; file="$3"
case "$command" in
  "Delete :"*)
    key="${command#Delete :}"
    grep -q -F "$key" "$file" || exit 1
    grep -v -F "$key" "$file" > "$file.next"; mv "$file.next" "$file" ;;
  "Print :CFBundleExecutable") echo "Aegis" ;;
esac
STUB
chmod +x "$bin"/*

export PATH="$bin:$PATH"
export OPENSSL="$bin/openssl"
export PLISTBUDDY="$bin/plistbuddy"

DEV_ID="Developer ID Application: Example Person (PAIDTEAM01)"
APPLE_DEV="Apple Development: Example Person (PERSONAL99)"
LOCAL="Aegis Local Signing"

# --- which identity signs the Mac app ----------------------------------

check "Developer ID wins over Apple Development" "$DEV_ID" \
  "$(FAKE_VALID="$APPLE_DEV
$DEV_ID" "$here/signing.sh" identity "$LOCAL")"

check "Apple Development when there is no Developer ID" "$APPLE_DEV" \
  "$(FAKE_VALID="$APPLE_DEV" FAKE_UNTRUSTED="$LOCAL" "$here/signing.sh" identity "$LOCAL")"

check "the local certificate when there is no Apple one" "$LOCAL" \
  "$(FAKE_VALID="" FAKE_UNTRUSTED="$LOCAL" "$here/signing.sh" identity "$LOCAL")"

check "nothing when the keychain has none" "" \
  "$(FAKE_VALID="" FAKE_UNTRUSTED="" "$here/signing.sh" identity "$LOCAL")"

check "another local name is not picked up" "" \
  "$(FAKE_VALID="" FAKE_UNTRUSTED="Some Other Cert" "$here/signing.sh" identity "$LOCAL")"

# --- which team --------------------------------------------------------

check "the team is the Developer ID's, not the free team's" "PAIDTEAM01" \
  "$(FAKE_VALID="$APPLE_DEV
$DEV_ID" FAKE_TEAMS="$APPLE_DEV=FREETEAM77" "$here/signing.sh" team)"

check "without a Developer ID, the Apple Development certificate's unit" "FREETEAM77" \
  "$(FAKE_VALID="$APPLE_DEV" FAKE_TEAMS="$APPLE_DEV=FREETEAM77" "$here/signing.sh" team)"

check "no team without a certificate" "" \
  "$(FAKE_VALID="" "$here/signing.sh" team)"

ONE="$(printf '%040d' 1)"
TWO="$(printf '%040d' 2)"
check "a name gives its certificate's hash" "$TWO" \
  "$(FAKE_VALID="$APPLE_DEV
$DEV_ID" "$here/signing.sh" hash "$DEV_ID")"
check "of two with one name, the first" "$ONE" \
  "$(FAKE_VALID="$DEV_ID
$DEV_ID" "$here/signing.sh" hash "$DEV_ID")"
check "a hash is passed through" "$TWO" "$("$here/signing.sh" hash "$TWO")"
check "an unknown name gives nothing" "" \
  "$(FAKE_VALID="$APPLE_DEV" "$here/signing.sh" hash "$DEV_ID")"
check "two certificates with one name: the first one's own team" "PAIDTEAM01" \
  "$(FAKE_VALID="$APPLE_DEV
$APPLE_DEV" FAKE_TEAMS="$APPLE_DEV@$ONE=PAIDTEAM01
$APPLE_DEV@$TWO=FREETEAM77" "$here/signing.sh" team)"

twice="$(FAKE_VALID="$DEV_ID
$DEV_ID" "$here/signing.sh" status "$LOCAL" none 2>&1 || true)"
check "status says when two certificates share a name" "yes" \
  "$(printf '%s\n' "$twice" | grep -q 'two certificates are named' && echo yes || echo no)"

status="$(FAKE_VALID="$APPLE_DEV
$DEV_ID" FAKE_TEAMS="$APPLE_DEV=FREETEAM77" "$here/signing.sh" status "$LOCAL" none 2>&1 || true)"
check "status warns about two teams" "yes" \
  "$(printf '%s\n' "$status" | grep -q 'certificates from 2 teams' && echo yes || echo no)"
check "status names the team used for the phone" "yes" \
  "$(printf '%s\n' "$status" | grep -q 'team PAIDTEAM01 (TEAM=' && echo yes || echo no)"

# --- what gets signed, and how -----------------------------------------

make_app() {
  app="$work/Aegis.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/AegisKit_AegisKit.bundle" \
    "$app/Contents/Frameworks/TailscaleKit.framework/Versions/A" \
    "$app/Contents/Frameworks/Other.framework/Frameworks"
  : > "$app/Contents/Info.plist"
  : > "$app/Contents/MacOS/Aegis"
  : > "$app/Contents/MacOS/helper"
  : > "$app/Contents/Frameworks/Other.framework/Frameworks/libinner.dylib"
  export FAKE_LOG="$work/codesign.log"
  export FAKE_ENTITLEMENTS="$work/built.entitlements"
  : > "$FAKE_LOG"
  cat > "$FAKE_ENTITLEMENTS" <<'ENT'
<dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.cs.disable-library-validation</key><true/>
<key>com.apple.security.get-task-allow</key><true/>
</dict>
ENT
}

# The entitlements the app was signed with: the stand-in copies them aside.
cat > "$bin/codesign" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = "-d" ]; then
  cat "$FAKE_ENTITLEMENTS"
  exit 0
fi
printf '%s\n' "$*" >> "$FAKE_LOG"
if [ "$1" = "--verify" ] && [ "${FAKE_VERIFY_FAILS:-0}" = 1 ]; then exit 1; fi
prev=""
for a in "$@"; do
  [ "$prev" = "--entitlements" ] && cp "$a" "$FAKE_LOG.entitlements"
  prev="$a"
done
exit 0
STUB
chmod +x "$bin/codesign"

make_app
"$here/sign-mac-app.sh" "$app" "$DEV_ID" > /dev/null
signed="$(grep -- '--sign' "$FAKE_LOG" | sed -e "s|.* $work/Aegis.app\$|APP|" -e "s|.* $work/Aegis.app/|/|")"
line_of() { printf '%s\n' "$signed" | grep -n -x -- "$1" | cut -d: -f1; }
check "five things are signed" "5" "$(printf '%s\n' "$signed" | wc -l | tr -d ' ')"
check "a library is signed before the framework that holds it" "yes" \
  "$([ "$(line_of /Contents/Frameworks/Other.framework/Frameworks/libinner.dylib)" -lt "$(line_of /Contents/Frameworks/Other.framework)" ] && echo yes || echo no)"
check "the tailnet framework is signed" "1" "$(printf '%s\n' "$signed" | grep -c -x '/Contents/Frameworks/TailscaleKit.framework')"
check "the helper is signed" "1" "$(printf '%s\n' "$signed" | grep -c -x '/Contents/MacOS/helper')"
check "the app is signed last" "APP" "$(printf '%s\n' "$signed" | tail -n 1)"
check "the resource bundle is not signed by itself" "0" "$(grep -c 'AegisKit_AegisKit.bundle' "$FAKE_LOG" || true)"
check "the main executable is not signed apart from the app" "0" "$(grep -c 'Contents/MacOS/Aegis$' "$FAKE_LOG" || true)"
check "every signature has the hardened runtime" "$(grep -c -- '--sign' "$FAKE_LOG")" "$(grep -c -- '--options runtime' "$FAKE_LOG")"
check "no timestamp by default" "0" "$(grep -c -- '--timestamp ' "$FAKE_LOG" || true)"
check "a team certificate turns library validation back on" "0" \
  "$(grep -c 'disable-library-validation' "$FAKE_LOG.entitlements" || true)"
check "a team certificate drops get-task-allow" "0" \
  "$(grep -c 'get-task-allow' "$FAKE_LOG.entitlements" || true)"
check "the sandbox entitlement is kept" "1" "$(grep -c 'app-sandbox' "$FAKE_LOG.entitlements" || true)"
check "the app is verified afterwards" "1" "$(grep -c -- '--verify --deep --strict' "$FAKE_LOG" || true)"

make_app
"$here/sign-mac-app.sh" "$app" "$DEV_ID" --timestamp > /dev/null
check "--timestamp reaches every signature" "$(grep -c -- '--sign' "$FAKE_LOG")" "$(grep -c -- '--timestamp ' "$FAKE_LOG")"
check "and none is left without one" "0" "$(grep -c -- '--timestamp=none' "$FAKE_LOG" || true)"

make_app
"$here/sign-mac-app.sh" "$app" "$LOCAL" > /dev/null
check "a local certificate keeps library validation off" "1" \
  "$(grep -c 'disable-library-validation' "$FAKE_LOG.entitlements" || true)"

make_app
"$here/sign-mac-app.sh" "$app" - > /dev/null
check "ad hoc keeps library validation off" "1" \
  "$(grep -c 'disable-library-validation' "$FAKE_LOG.entitlements" || true)"

make_app
KEEP_LIBRARY_VALIDATION_OFF=1 "$here/sign-mac-app.sh" "$app" "$DEV_ID" > /dev/null
check "KEEP_LIBRARY_VALIDATION_OFF=1 keeps it off with a team certificate" "1" \
  "$(grep -c 'disable-library-validation' "$FAKE_LOG.entitlements" || true)"

make_app
FAKE_VALID="$DEV_ID
$DEV_ID" "$here/sign-mac-app.sh" "$app" "$DEV_ID" > /dev/null
check "two certificates with one name: codesign gets the first one's hash" "$(grep -c -- '--sign' "$FAKE_LOG")" \
  "$(grep -c -- "--sign $ONE " "$FAKE_LOG")"
check "and the name still marks it a team certificate" "0" \
  "$(grep -c 'disable-library-validation' "$FAKE_LOG.entitlements" || true)"

make_app
FAKE_VALID="$APPLE_DEV
$DEV_ID" "$here/sign-mac-app.sh" "$app" "$TWO" > /dev/null
check "a hash given directly is used as it is" "$(grep -c -- '--sign' "$FAKE_LOG")" \
  "$(grep -c -- "--sign $TWO " "$FAKE_LOG")"
check "and is known to be a team certificate" "0" \
  "$(grep -c 'disable-library-validation' "$FAKE_LOG.entitlements" || true)"

make_app
check "a team-signed app that does not verify is an error" "1" \
  "$(FAKE_VERIFY_FAILS=1 "$here/sign-mac-app.sh" "$app" "$DEV_ID" > /dev/null 2>&1; echo $?)"
make_app
check "a locally signed app that does not verify is only a warning" "0" \
  "$(FAKE_VERIFY_FAILS=1 "$here/sign-mac-app.sh" "$app" "$LOCAL" > /dev/null 2>&1; echo $?)"

echo
if [ "$fails" -gt 0 ]; then
  echo "$fails failed"
  exit 1
fi
echo "all passed"
