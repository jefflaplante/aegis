#!/usr/bin/env bash
# Answers three questions about code signing on this Mac, for the Makefile:
#
#   signing.sh identity [local-name]   who signs the Mac app (a name, or nothing)
#   signing.sh team                    the Apple developer team id (or nothing)
#   signing.sh hash <name>             that certificate's SHA-1 hash (or nothing)
#   signing.sh status [local-name] [notary-profile]
#                                      what is in the keychain and what will be used
#
# The Mac app is signed by the first of these that exists:
#   1. a Developer ID Application certificate (a paid Apple Developer
#      membership): other Macs trust it, it can be notarized, and macOS
#      treats every build as the same app for as long as you keep the team;
#   2. an Apple Development certificate (any Apple ID in Xcode): this Mac
#      only, and the certificate is replaced every year;
#   3. the local certificate `make signing-identity` creates;
#   4. nothing: "sign to run locally", a new identity for every build.
#
# The team is the Developer ID certificate's when there is one. That matters
# when an older Apple Development certificate from a free "Personal Team" is
# still in the keychain: its team is a different one, and the iPhone app
# must be signed for the paid team.
set -euo pipefail

OPENSSL="${OPENSSL:-/usr/bin/openssl}"

# Signing identities as "HASH NAME" lines. The hash (the certificate's
# SHA-1) is what tells two certificates with the same name apart.
rows() { # extra flags for find-identity
  # shellcheck disable=SC2086
  security find-identity $1 -p codesigning 2>/dev/null \
    | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "\(.*\)".*$/\1 \2/p'
}

# Valid signing identities, one name per line.
valid_identities() {
  rows -v | cut -d' ' -f2-
}

# Every signing identity, trusted or not (the local certificate is not).
all_identities() {
  rows "" | cut -d' ' -f2-
}

first_matching() { # prefix
  valid_identities | grep -m 1 "^$1" || true
}

# "Developer ID Application: Name (TEAMID)": the id in brackets is the team.
team_of_developer_id() { # identity name
  printf '%s\n' "$1" | sed -n 's/^.*(\([A-Z0-9]\{10\}\))$/\1/p'
}

# An Apple Development certificate's brackets hold a personal id, not the
# team. The team is the certificate's organizational unit. Two certificates
# can share a name (one per team), so the one with this identity's hash is
# read when it can be found, else the first with the name.
team_of_certificate() { # identity name
  local hash pem
  hash="$(rows -v | grep -m 1 -F " $1" | cut -d' ' -f1 || true)"
  pem=""
  if [ -n "$hash" ]; then
    pem="$(security find-certificate -a -c "$1" -Z -p 2>/dev/null \
      | awk -v want="$hash" '
          /^SHA-1 hash: / { keep = ($3 == want) }
          keep && /-----BEGIN CERTIFICATE-----/ { on = 1 }
          on { print }
          on && /-----END CERTIFICATE-----/ { exit }' || true)"
  fi
  if [ -z "$pem" ]; then
    pem="$(security find-certificate -c "$1" -p 2>/dev/null || true)"
  fi
  printf '%s\n' "$pem" | "$OPENSSL" x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -n 1 || true
}

# The SHA-1 hash of the first valid certificate with this name. A hash
# given instead of a name is passed through.
hash_of() { # identity name or hash
  if printf '%s' "$1" | grep -q -x '[0-9A-Fa-f]\{40\}'; then
    printf '%s\n' "$1"
    return
  fi
  rows -v | while IFS= read -r row; do
    if [ "${row#* }" = "$1" ]; then printf '%s\n' "${row%% *}"; break; fi
  done
}

identity() { # local name
  local found
  found="$(first_matching 'Developer ID Application: ')"
  if [ -z "$found" ]; then found="$(first_matching 'Apple Development: ')"; fi
  if [ -z "$found" ] && [ -n "${1:-}" ]; then
    found="$(all_identities | grep -m 1 -x -F "$1" || true)"
  fi
  printf '%s\n' "$found"
}

team() {
  local dev_id found
  dev_id="$(first_matching 'Developer ID Application: ')"
  if [ -n "$dev_id" ]; then
    found="$(team_of_developer_id "$dev_id")"
    if [ -n "$found" ]; then printf '%s\n' "$found"; return; fi
  fi
  found="$(first_matching 'Apple Development: ')"
  if [ -n "$found" ]; then team_of_certificate "$found"; fi
}

status() { # local name, notary profile
  local local_name="${1:-Aegis Local Signing}" profile="${2:-aegis-notary}"
  local names name teams="" t mac ios_team count twice
  names="$(valid_identities)"
  echo "Signing certificates in your keychain:"
  if [ -z "$names" ]; then
    echo "  none that macOS trusts"
  else
    while IFS= read -r name; do
      case "$name" in
        "Developer ID Application: "*) t="$(team_of_developer_id "$name")" ;;
        "Apple Development: "*|"Apple Distribution: "*) t="$(team_of_certificate "$name")" ;;
        *) t="" ;;
      esac
      if [ -n "$t" ]; then
        echo "  $name   team $t"
        case " $teams " in *" $t "*) ;; *) teams="$teams $t" ;; esac
      else
        echo "  $name"
      fi
    done <<LIST
$names
LIST
  fi
  if all_identities | grep -q -x -F "$local_name"; then
    echo "  $local_name   (local, this Mac only)"
  fi
  echo
  mac="$(identity "$local_name")"
  ios_team="$(team)"
  case "$mac" in
    "Developer ID Application: "*)
      echo "Mac app: signed as \"$mac\"."
      echo "  Other Macs trust it. 'make dist' also notarizes it for download." ;;
    "Apple Development: "*)
      echo "Mac app: signed as \"$mac\"."
      echo "  Good for this Mac. For a build other Macs open without a warning,"
      echo "  create a Developer ID Application certificate (Xcode > Settings >"
      echo "  Accounts > Manage Certificates > +), which needs a paid membership." ;;
    "")
      echo "Mac app: signed to run locally (a new identity for every build)."
      echo "  'make signing-identity' creates a stable local one." ;;
    *)
      echo "Mac app: signed as \"$mac\" (local, this Mac only)." ;;
  esac
  if [ -n "$ios_team" ]; then
    echo "iPhone and watch apps: team $ios_team (TEAM=... picks another)."
  else
    echo "iPhone and watch apps: no team found. Add your Apple ID in Xcode >"
    echo "  Settings > Accounts, or pass TEAM=<your team id>."
  fi
  twice="$(printf '%s\n' "$names" | sort | uniq -d | head -n 1)"
  if [ -n "$twice" ]; then
    echo
    echo "Note: two certificates are named \"$twice\"."
    echo "  That is normal after renewing one. The first listed is used; remove"
    echo "  the older one in Keychain Access (My Certificates) to tidy up."
  fi
  count=0
  for t in $teams; do count=$((count + 1)); done
  if [ "$count" -gt 1 ]; then
    echo
    echo "Note: certificates from $count teams:$teams."
    echo "  A free Personal Team and a paid team have different ids. To keep"
    echo "  one for the phone: make ios-project TEAM=<id>"
  fi
  echo
  if xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
    echo "Notarization: credentials saved as \"$profile\"."
  else
    echo "Notarization: no saved credentials (\"$profile\"). 'make notary-login' saves them."
  fi
}

case "${1:-}" in
  identity) identity "${2:-}" ;;
  team) team ;;
  hash) hash_of "${2:-}" ;;
  status) status "${2:-}" "${3:-}" ;;
  *) echo "usage: signing.sh identity [local-name] | team | hash <name> | status [local-name] [notary-profile]" >&2; exit 2 ;;
esac
