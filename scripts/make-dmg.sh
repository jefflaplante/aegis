#!/usr/bin/env bash
# Puts a notarized Aegis.app in a disk image with a shortcut to
# Applications and a Read Me, signs the image, has Apple notarize it and
# staples the ticket to it. The result opens on another Mac without a
# warning, offline too.
#
#   make-dmg.sh <Aegis.app> <version> <identity> <output-dir>
#
# <identity> is the Developer ID Application certificate, by name or by
# its SHA-1 hash. The app itself must already be notarized and stapled
# (notarize-mac-app.sh): the image's ticket covers the image, the app's own
# ticket is what lets the copy in Applications open offline.
#
# With "-" as the identity the image is built and nothing else: not signed,
# not notarized. That is for checking what is in it (CI does), not for
# handing out: macOS would warn about it.
#
# Notary credentials are the ones notary-submit.sh reads.
set -euo pipefail

app="${1:-}"
version="${2:-}"
identity="${3:-}"
out="${4:-}"
here="$(cd "$(dirname "$0")" && pwd)"
if [ -z "$app" ] || [ -z "$version" ] || [ -z "$identity" ] || [ -z "$out" ]; then
  echo "usage: make-dmg.sh <Aegis.app> <version> <identity> <output-dir>" >&2
  exit 2
fi
if [ ! -d "$app/Contents" ]; then
  echo "error: no app at $app" >&2
  exit 1
fi
if [ "$identity" != "-" ]; then
  if ! xcrun stapler validate "$app" >/dev/null 2>&1; then
    echo "error: the app has no notarization ticket stapled to it. Run 'make dist' first." >&2
    exit 1
  fi
  # The hash, when the name can be looked up: two certificates can share a
  # name and codesign refuses an ambiguous one.
  sign_with="$("$here/signing.sh" hash "$identity")"
  if [ -z "$sign_with" ]; then sign_with="$identity"; fi
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
stage="$work/Aegis"
mkdir -p "$stage"

# ditto keeps the signature and the stapled ticket intact.
ditto "$app" "$stage/Aegis.app"
ln -s /Applications "$stage/Applications"
sed "s/@VERSION@/$version/g" "$here/dmg-readme.txt" > "$stage/Read Me.txt"

mkdir -p "$out"
dmg="$out/Aegis-${version}-macos.dmg"
rm -f "$dmg" "$dmg.sha256"

# Compressed and read-only. HFS+ opens on every macOS the app runs on.
hdiutil create -volname "Aegis ${version}" -srcfolder "$stage" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 -ov -quiet "$dmg"

if [ "$identity" = "-" ]; then
  echo "Disk image (not signed, not notarized): $dmg"
  exit 0
fi

# A disk image is signed as a file: no entitlements, no hardened runtime.
codesign --force --timestamp --sign "$sign_with" "$dmg"

"$here/notary-submit.sh" "$dmg"

xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"

# What Gatekeeper will say when it is opened on another Mac. A warning
# only: the check itself can be switched off on a managed Mac.
if ! spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"; then
  echo "warning: Gatekeeper did not accept the disk image on this Mac (see above)." >&2
fi

( cd "$out" && shasum -a 256 "$(basename "$dmg")" > "$(basename "$dmg").sha256" )
echo "Disk image: $dmg"
