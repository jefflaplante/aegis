#!/bin/bash
# Fails unless a built app has its own Go library in it and nothing of the
# other app's:
#
#   Aegis Assistant  the embedded tailnet: TailscaleKit inside the app and
#                    linked by it. No plugin (fuel, reps, vitals).
#   Aegis Health     the plugins, linked into its program. No tailnet.
#
# Package.swift leaves a library out without an error when it is not
# exactly where it looks in Vendor/, and an app built so cannot reach a
# gateway on a tailnet, or cannot keep a log.
#
#   scripts/check-tailnet.sh path/to/Aegis.app
#   scripts/check-tailnet.sh --health "path/to/Aegis Health.app"
set -euo pipefail

health=0
if [ "${1:-}" = "--health" ]; then health=1; shift; fi
app="${1:?usage: check-tailnet.sh [--health] path/to/App.app}"
if [ -d "$app/Contents" ]; then
    info="$app/Contents/Info.plist"; programs="$app/Contents/MacOS"; frameworks="$app/Contents/Frameworks"
else
    info="$app/Info.plist"; programs="$app"; frameworks="$app/Frameworks"
fi
binary="$programs/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info" 2>/dev/null || echo missing)"

# Every program and library inside the app that mentions a Go package. The
# Go runtime keeps its functions' names, so this holds for a stripped
# archive too, where the symbol table says nothing.
naming() {
    find "$app" -type f \( -perm -100 -o -name '*.dylib' \) -print0 | xargs -0 grep -laF -- "$1" 2>/dev/null || true
}
plugins="github.com/jefflaplante/fuel/ github.com/jefflaplante/reps/ github.com/jefflaplante/vitals/"
tailnet="tailscale.com/"

problem=""
if [ ! -f "$binary" ]; then
    problem="there is no program in it"
elif [ "$health" = 1 ]; then
    for name in $plugins; do
        case "$(naming "$name")" in
            *"$binary"*) ;;
            *) problem="its program has no ${name%/} in it (the plugins were left out)"; break ;;
        esac
    done
    found="$(naming "$tailnet")"
    if [ -z "$problem" ] && { [ -n "$found" ] || [ -e "$frameworks/TailscaleKit.framework" ]; }; then
        problem="the tailnet is in it: ${found:-TailscaleKit.framework}"
    fi
else
    if [ ! -e "$frameworks/TailscaleKit.framework/TailscaleKit" ]; then
        problem="TailscaleKit.framework is not inside it"
    else
        # Read whole first: with pipefail, grep -q closing the pipe early
        # would count as a failure.
        linked="$(otool -L "$binary")"
        exported="$(nm -gU "$frameworks/TailscaleKit.framework/TailscaleKit")"
        case "$linked" in
            *TailscaleKit.framework*) ;;
            *) problem="its program does not link TailscaleKit" ;;
        esac
        case "$exported" in
            *" T _tailscale_new"*) ;;
            *) problem="TailscaleKit does not export tailscale_new" ;;
        esac
    fi
    for name in $plugins; do
        found="$(naming "$name")"
        if [ -z "$problem" ] && [ -n "$found" ]; then problem="a plugin is in it (${name%/}): $found"; fi
    done
fi

if [ -n "$problem" ]; then
    echo "error: $app was not built right: $problem." >&2
    echo "       Do not install it." >&2
    if [ "$health" = 1 ]; then
        echo "       The library must be at Packages/AegisHealth/Vendor/AegisPluginsGo.xcframework" >&2
        echo "       ('make plugins' builds it there); then build the app again." >&2
    else
        echo "       The framework must be at Packages/AegisKit/Vendor/TailscaleKit.xcframework, not" >&2
        echo "       loose in Vendor/. 'make clean tailnet-ios' builds it there; then build again." >&2
        echo "       (TAILNET=0 builds without the tailnet on purpose.)" >&2
    fi
    echo "       If it is there already, SwiftPM's manifest cache still holds a reading" >&2
    echo "       of Package.swift from when it was not (its key ignores the library):" >&2
    echo "       rm -rf ~/Library/Caches/org.swift.swiftpm/manifests, then build again." >&2
    exit 1
fi
if [ "$health" = 1 ]; then echo "The plugins are in $app, and no tailnet"
else echo "The embedded tailnet is in $app, and no plugins"; fi
