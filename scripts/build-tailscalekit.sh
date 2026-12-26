#!/usr/bin/env bash
# Builds TailscaleKit (Tailscale's embedded-node Swift framework) from source
# for macOS, iOS and the iOS simulator and packs the three into one
# xcframework where the AegisKit package looks for it.
#
# Requires: Xcode 16.1+, Go (version per libtailscale's go.mod), git.
# The source is pinned to a commit so the binary you link is reproducible;
# bump LIBTAILSCALE_REF deliberately.
#
#   ./scripts/build-tailscalekit.sh                    # macOS, iOS, iOS simulator
#   PLATFORMS="macos" ./scripts/build-tailscalekit.sh  # only what you need (faster)
#
# What it produces, and what that means for the app:
# - The macOS slice is Apple silicon only (libtailscale builds its archive
#   for the host). An app that links it cannot be a universal binary.
# - TailscaleKit needs macOS 15.6 and iOS 18.1. With the framework present the
#   AegisKit package raises its own minimums to match (Package.swift).
set -euo pipefail

PLATFORMS="${PLATFORMS:-macos ios ios-sim}"

LIBTAILSCALE_REPO="https://github.com/tailscale/libtailscale.git"
LIBTAILSCALE_REF="${LIBTAILSCALE_REF:-da5e102031f151a30e3534766ac23a903cc6f79d}"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$root/.build/libtailscale"
out="$root/Packages/AegisKit/Vendor/TailscaleKit.xcframework"

# libtailscale is built as its own Go module. A go.work file in any folder
# above this checkout would otherwise claim the build and refuse it
# ("contained in a module that is not one of the workspace modules").
export GOWORK=off

command -v go >/dev/null || { echo "error: Go is required (brew install go)" >&2; exit 1; }
# xcodebuild needs the full Xcode. When the active developer directory is
# the Command Line Tools, use Xcode for this build without changing the
# system setting (that would need sudo xcode-select).
if ! xcodebuild -version >/dev/null 2>&1; then
  xcode_dir="${XCODE_APP:-/Applications/Xcode.app}/Contents/Developer"
  if [ -d "$xcode_dir" ]; then
    export DEVELOPER_DIR="$xcode_dir"
    echo "Using Xcode at $DEVELOPER_DIR"
  fi
fi
xcodebuild -version >/dev/null 2>&1 || {
  echo "error: Xcode is required (not only the Command Line Tools). Install it from the App Store," >&2
  echo "       or point at it: XCODE_APP=/path/to/Xcode.app $0" >&2
  exit 1; }

if [ ! -d "$work/.git" ]; then
  mkdir -p "$(dirname "$work")"
  git clone "$LIBTAILSCALE_REPO" "$work"
fi
git -C "$work" fetch --quiet origin
git -C "$work" checkout --quiet "$LIBTAILSCALE_REF"
echo "libtailscale at $(git -C "$work" rev-parse --short HEAD)"

products="$work/swift/build/Build/Products"
frameworks=()
for platform in $PLATFORMS; do
  case "$platform" in
    macos)   dir="Release" ;;
    ios)     dir="Release-iphoneos" ;;
    ios-sim) dir="Release-iphonesimulator" ;;
    *) echo "error: unknown platform '$platform' (macos, ios, ios-sim)" >&2; exit 2 ;;
  esac
  # A stale archive from another platform's build must not be reused, nor
  # one from when the plugins were built into it.
  rm -f "$work"/libtailscale*.a "$work"/libtailscale*.h
  make -C "$work/swift" "$platform"
  [ -d "$products/$dir/TailscaleKit.framework" ] || {
    echo "error: $platform build produced no framework in $products/$dir" >&2; exit 1; }
  # App Store uploads need a privacy manifest in every embedded framework
  # that calls a required-reason API. The Go runtime and libtailscale stat
  # their own state files (file timestamps) and read mach_absolute_time
  # (system boot time). A macOS framework keeps resources under Resources/,
  # an iOS one at its top level.
  fw="$products/$dir/TailscaleKit.framework"
  if [ -d "$fw/Versions/A" ]; then
    mkdir -p "$fw/Versions/A/Resources"
    cp "$root/scripts/TailscaleKit-PrivacyInfo.xcprivacy" "$fw/Versions/A/Resources/PrivacyInfo.xcprivacy"
  else
    cp "$root/scripts/TailscaleKit-PrivacyInfo.xcprivacy" "$fw/PrivacyInfo.xcprivacy"
  fi
  frameworks+=(-framework "$fw")
done

rm -rf "$out"
mkdir -p "$(dirname "$out")"
# The framework is built without library evolution (no .swiftinterface), so
# it must be compiled by the same Xcode as the app. That is the case here:
# it is built from source next to the app, never downloaded.
xcodebuild -create-xcframework "${frameworks[@]}" -allow-internal-distribution -output "$out"

echo "Wrote $out ($PLATFORMS)"
echo "Now run: xcodegen generate   (and reopen the project so the package re-resolves)"
