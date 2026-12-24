#!/bin/bash
# Fails unless a built app has the embedded tailnet: TailscaleKit inside the
# app and linked by it, with the plugins' exports (fuel, reps, vitals share
# its Go archive) there too. Package.swift leaves the tailnet out without an error
# when Vendor/TailscaleKit.xcframework is not exactly where it looks, and
# such an app cannot reach a gateway on a tailnet.
#
#   scripts/check-tailnet.sh path/to/Aegis.app
set -euo pipefail

app="${1:?usage: check-tailnet.sh path/to/Aegis.app}"
if [ -d "$app/Contents" ]; then
    binary="$app/Contents/MacOS/Aegis"
    framework="$app/Contents/Frameworks/TailscaleKit.framework"
else
    binary="$app/Aegis"
    framework="$app/Frameworks/TailscaleKit.framework"
fi

problem=""
if [ ! -f "$binary" ]; then
    problem="there is no program at $binary"
elif [ ! -e "$framework/TailscaleKit" ]; then
    problem="TailscaleKit.framework is not inside it"
else
    # Read whole first: with pipefail, grep -q closing the pipe early
    # would count as a failure.
    linked="$(otool -L "$binary")"
    case "$linked" in
        *TailscaleKit.framework*) ;;
        *) problem="its program does not link TailscaleKit" ;;
    esac
fi
if [ -z "$problem" ]; then
    exported="$(nm -gU "$framework/TailscaleKit")"
    for sym in _tailscale_new _plugins_open _plugin_manifest _plugin_call _plugin_view _plugin_free; do
        case "$exported" in
            *" T $sym"$'\n'*|*" T $sym") ;;
            *) problem="TailscaleKit does not export $sym (the Go archive was built without the plugins)"; break ;;
        esac
    done
fi
if [ -z "$problem" ]; then
    used="$(nm -u "$binary")"
    case "$used" in
        *_plugin_call*) ;;
        *) problem="its program does not call the plugins (AegisPlugins was left out)" ;;
    esac
fi

if [ -n "$problem" ]; then
    echo "error: $app was built without the embedded tailnet or the plugins: $problem." >&2
    echo "       Do not install it. The framework must be at" >&2
    echo "       Packages/AegisKit/Vendor/TailscaleKit.xcframework, not loose in Vendor/." >&2
    echo "       'make clean tailnet-ios' builds it there again; then build the app again." >&2
    echo "       If it is there already, SwiftPM's manifest cache still holds a reading" >&2
    echo "       of Package.swift from when it was not (its key ignores the framework):" >&2
    echo "       rm -rf ~/Library/Caches/org.swift.swiftpm/manifests, then build again." >&2
    echo "       (TAILNET=0 builds without the tailnet on purpose.)" >&2
    exit 1
fi
echo "The embedded tailnet and the plugins are in $app"
