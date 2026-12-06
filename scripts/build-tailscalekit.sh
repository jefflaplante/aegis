#!/usr/bin/env bash
# Builds TailscaleKit (Tailscale's embedded-node Swift framework) from source
# for macOS, iOS and the iOS simulator and packs the three into one
# xcframework where the AegisKit package looks for it.
#
# Requires: Xcode 16.1+, Go (version per libtailscale's go.mod), git.
# The source is pinned to a commit so the binary you link is reproducible;
# bump LIBTAILSCALE_REF deliberately.
set -euo pipefail

LIBTAILSCALE_REPO="https://github.com/tailscale/libtailscale.git"
LIBTAILSCALE_REF="${LIBTAILSCALE_REF:-da5e102031f151a30e3534766ac23a903cc6f79d}"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$root/.build/libtailscale"
out="$root/Packages/AegisKit/Vendor/TailscaleKit.xcframework"

command -v go >/dev/null || { echo "error: Go is required (brew install go)" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "error: Xcode command line tools are required" >&2; exit 1; }

if [ ! -d "$work/.git" ]; then
  mkdir -p "$(dirname "$work")"
  git clone "$LIBTAILSCALE_REPO" "$work"
fi
git -C "$work" fetch --quiet origin
git -C "$work" checkout --quiet "$LIBTAILSCALE_REF"
echo "libtailscale at $(git -C "$work" rev-parse --short HEAD)"

make -C "$work/swift" macos
make -C "$work/swift" ios
make -C "$work/swift" ios-sim

products="$work/swift/build/Build/Products"
rm -rf "$out"
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework \
  -framework "$products/Release/TailscaleKit.framework" \
  -framework "$products/Release-iphoneos/TailscaleKit.framework" \
  -framework "$products/Release-iphonesimulator/TailscaleKit.framework" \
  -output "$out"

echo "Wrote $out"
echo "Now run: xcodegen generate   (and reopen the project so the package re-resolves)"
