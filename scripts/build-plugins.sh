#!/usr/bin/env bash
# Builds the Go library in Aegis Health: the plugins (fuel, reps, vitals)
# and the exports Swift calls them through, from Packages/AegisHealth/Go,
# as static libraries in one xcframework where the AegisHealth package
# looks for it. There is no tailnet in it, and Aegis Assistant never links
# it (scripts/check-tailnet.sh checks both apps).
#
# Requires: Xcode, Go (version per go.mod), and SSH access to the private
# reps and vitals repositories.
#
#   ./scripts/build-plugins.sh                       # macOS (tests), iOS, iOS simulator
#   PLATFORMS="macos" ./scripts/build-plugins.sh     # only what you need (faster)
set -euo pipefail

PLATFORMS="${PLATFORMS:-macos ios ios-sim}"
macos_min=14.0
ios_min=17.0

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
gomod="$root/Packages/AegisHealth/Go"
out="$root/Packages/AegisHealth/Vendor/AegisPluginsGo.xcframework"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A go.work file above this checkout would claim the build.
export GOWORK=off
# reps and vitals are private: fetched with git over SSH, not the proxy.
export GOPRIVATE="${GOPRIVATE:+$GOPRIVATE,}github.com/jefflaplante/*"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.git@github.com:jefflaplante/.insteadOf" \
  GIT_CONFIG_VALUE_0="https://github.com/jefflaplante/"

command -v go >/dev/null || { echo "error: Go is required (brew install go)" >&2; exit 1; }
# Use the full Xcode for this build when the Command Line Tools are active.
if ! xcodebuild -version >/dev/null 2>&1; then
  xcode_dir="${XCODE_APP:-/Applications/Xcode.app}/Contents/Developer"
  if [ -d "$xcode_dir" ]; then export DEVELOPER_DIR="$xcode_dir"; fi
fi
xcodebuild -version >/dev/null 2>&1 || { echo "error: Xcode is required (not only the Command Line Tools)" >&2; exit 1; }

# archive <folder> <sdk> <clang target> <GOOS> <GOARCH>
archive() {
  mkdir -p "$work/$1"
  (cd "$gomod" && env CGO_ENABLED=1 GOOS="$4" GOARCH="$5" \
    CC="$(xcrun --sdk "$2" --find clang) -isysroot $(xcrun --sdk "$2" --show-sdk-path) -target $3" \
    go build -trimpath -ldflags=-w -buildmode=c-archive -o "$work/$1/libaegisplugins.a" .)
}

libraries=()
for platform in $PLATFORMS; do
  case "$platform" in
    macos) archive macos macosx "arm64-apple-macos$macos_min" darwin arm64 ;;
    ios) archive ios iphoneos "arm64-apple-ios$ios_min" ios arm64 ;;
    ios-sim)
      archive sim-arm64 iphonesimulator "arm64-apple-ios$ios_min-simulator" ios arm64
      archive sim-x86_64 iphonesimulator "x86_64-apple-ios$ios_min-simulator" ios amd64
      mkdir -p "$work/ios-sim"
      lipo -create "$work/sim-arm64/libaegisplugins.a" "$work/sim-x86_64/libaegisplugins.a" -output "$work/ios-sim/libaegisplugins.a" ;;
    *) echo "error: unknown platform '$platform' (macos, ios, ios-sim)" >&2; exit 2 ;;
  esac
  libraries+=(-library "$work/$platform/libaegisplugins.a")
done

rm -rf "$out"
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework "${libraries[@]}" -output "$out"
echo "Wrote $out ($PLATFORMS)"
