#!/usr/bin/env bash
# Builds TailscaleKit (Tailscale's embedded-node Swift framework) from source
# for macOS, iOS and the iOS simulator and packs the three into one
# xcframework where the AegisKit package looks for it.
#
# The Go archive inside it is not libtailscale's own: it is the module in
# Packages/AegisKit/Go, which holds libtailscale's exports (copied, checked
# by scripts/sync-libtailscale-exports.sh) and the plugins (fuel, reps,
# vitals). One process can hold only one Go runtime, so the tailnet and the
# plugins are one archive. It is built here under the names libtailscale's
# Xcode project links, with the flags of libtailscale's Makefile, and the
# framework exports both sets of symbols (scripts/check-tailnet.sh checks).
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

# The archive is built as its own Go module. A go.work file in any folder
# above this checkout would otherwise claim the build and refuse it
# ("contained in a module that is not one of the workspace modules").
export GOWORK=off
# reps and vitals are private: fetched with git over SSH, not the proxy.
export GOPRIVATE="${GOPRIVATE:+$GOPRIVATE,}github.com/jefflaplante/*"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.git@github.com:jefflaplante/.insteadOf" \
  GIT_CONFIG_VALUE_0="https://github.com/jefflaplante/"
gomod="$root/Packages/AegisKit/Go"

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
"$root/scripts/sync-libtailscale-exports.sh" "$work"

# archive <out> [env...]: the combined module as a c-archive at $work/<out>,
# where libtailscale's Makefile would put its own, so its targets find it
# built and its Xcode project links it.
archive() {
  local out="$1"; shift
  rm -f "$work/$out" "$work/${out%.a}.h"
  (cd "$gomod" && env CGO_ENABLED=1 "$@" go build -buildmode=c-archive -o "$work/$out" .)
}
macos_min=15.0

products="$work/swift/build/Build/Products"
frameworks=()
for platform in $PLATFORMS; do
  case "$platform" in
    macos)   dir="Release" ;;
    ios)     dir="Release-iphoneos" ;;
    ios-sim) dir="Release-iphonesimulator" ;;
    *) echo "error: unknown platform '$platform' (macos, ios, ios-sim)" >&2; exit 2 ;;
  esac
  # A stale archive from another platform's build must not be reused.
  # The flags are libtailscale's Makefile's for each target.
  case "$platform" in
    macos)
      archive libtailscale.a MACOSX_DEPLOYMENT_TARGET=$macos_min \
        CGO_CFLAGS="-mmacos-version-min=$macos_min" CGO_LDFLAGS="-mmacos-version-min=$macos_min" ;;
    ios)
      archive libtailscale_ios.a GOOS=ios GOARCH=arm64 CC="$work/swift/script/clangwrap-ios.sh" \
        GOFLAGS="-ldflags=-w -tags=ios" ;;
    ios-sim)
      rm -f "$work/libtailscale_ios_sim.a"
      archive libtailscale_ios_sim_arm64.a GOOS=ios GOARCH=arm64 CC="$work/swift/script/clangwrap-ios-sim-arm.sh" \
        GOFLAGS="-ldflags=-w -tags=ios"
      archive libtailscale_ios_sim_x86_64.a GOOS=ios GOARCH=amd64 CC="$work/swift/script/clangwrap-ios-sim-x86.sh" \
        GOFLAGS="-ldflags=-w -tags=ios" ;;
  esac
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
