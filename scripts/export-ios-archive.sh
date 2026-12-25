#!/bin/bash
# Signs an iPhone archive for the App Store (Apple Distribution, production
# entitlements) and either writes the .ipa here or sends it to App Store
# Connect, where it appears under TestFlight. Used by `make ios-ipa` and
# `make testflight`.
#
#   export-ios-archive.sh export|upload <archive> <team id> <output dir>
#
# Xcode's own sign-in (Settings > Accounts) is used for both. A shell that
# cannot reach it (ssh, a background session) uses an App Store Connect API
# key instead, role App Manager or higher, all three:
#   ASC_KEY_PATH=/path/AuthKey_XXXX.p8  ASC_KEY_ID=XXXX  ASC_ISSUER_ID=uuid
# With a key, the app is signed with the Apple Distribution certificate in
# this Mac's keychain (scripts/app-store-profiles.py).
set -euo pipefail

usage() { echo "usage: export-ios-archive.sh export|upload <archive> <team id> <output dir>" >&2; exit 2; }
[ $# -eq 4 ] || usage
destination="$1"; archive="$2"; team="$3"; out="$4"
case "$destination" in export|upload) ;; *) usage ;; esac
[ -d "$archive" ] || { echo "error: there is no archive at $archive (make ios-archive)" >&2; exit 1; }
[ -n "$team" ] || { echo "error: no signing team (make ios-project TEAM=<your team id>)" >&2; exit 1; }

auth=()
if [ -n "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ]; then
    if [ -z "${ASC_KEY_PATH:-}" ] || [ -z "${ASC_KEY_ID:-}" ] || [ -z "${ASC_ISSUER_ID:-}" ]; then
        echo "error: ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID go together" >&2; exit 1
    fi
    [ -f "$ASC_KEY_PATH" ] || { echo "error: there is no key at $ASC_KEY_PATH" >&2; exit 1; }
    # xcodebuild wants an absolute path.
    key="$(cd "$(dirname "$ASC_KEY_PATH")" && pwd)/$(basename "$ASC_KEY_PATH")"
    auth=(-authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

mkdir -p "$out"
options="$out/RequestedExportOptions.plist"
# manageAppVersionAndBuildNumber is off so the build number in TestFlight is
# the one About Aegis shows (the commit count); Xcode would otherwise raise
# it on its own when that number was used before.
cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>$destination</string>
	<key>teamID</key><string>$team</string>
	<key>signingStyle</key><string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST

if [ ${#auth[@]} -gt 0 ]; then
    ASC_KEY_PATH="$key" /usr/bin/python3 "$(dirname "$0")/app-store-profiles.py" "$archive" "$team" "$options"
fi

# ${auth[@]+...}: macOS's bash 3.2 calls an empty array unset under set -u.
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out" \
    -exportOptionsPlist "$options" -allowProvisioningUpdates \
    ${auth[@]+"${auth[@]}"}
