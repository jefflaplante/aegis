#!/usr/bin/env bash
# Builds the reference foods file Aegis Health ships (Packages/AegisHealth/Vendor/foods.db):
# the fuel plugin at the version Packages/AegisHealth/Go/go.mod pins downloads
# USDA FoodData Central (Foundation, SR Legacy, survey foods; about 18 MB)
# and builds its foods.db, then writes the read-only copy an app ships:
# no Branded set, no caches (`fuel db export-bundle`).
#
#   FOOD_ZIPS=dir   build from FoodData Central zips already downloaded there
#   FOODS_DROP=...  datasets to leave out, comma-separated (e.g. sr_legacy)
#
# Nothing is written outside a temporary folder until the file is whole.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/Packages/AegisHealth/Vendor/foods.db"
module="$root/Packages/AegisHealth/Go"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# reps and vitals are private: fetched over SSH, as build-plugins.sh does.
export GOPRIVATE="${GOPRIVATE:-github.com/jefflaplante/*}"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.git@github.com:.insteadOf GIT_CONFIG_VALUE_0=https://github.com/
export GOWORK=off

# Installed as a program of its own, so its dependencies come from fuel's
# go.sum. Built inside our module it would need entries (its command line's)
# that `go mod tidy` removes, since the app only imports fuel's plugin.
version="$(cd "$module" && go list -m -f '{{.Version}}' github.com/jefflaplante/fuel)"
echo "Building fuel $version, the version go.mod pins"
GOBIN="$work" go install "github.com/jefflaplante/fuel@$version"

mkdir -p "$work/data"
if [[ -n "${FOOD_ZIPS:-}" ]]; then
    "$work/fuel" --dir "$work/data" db update --from "$FOOD_ZIPS"
else
    "$work/fuel" --dir "$work/data" db update
fi

drop=()
if [[ -n "${FOODS_DROP:-}" ]]; then drop=(--drop "$FOODS_DROP"); fi
mkdir -p "$(dirname "$out")"
rm -f "$work/foods.db"
"$work/fuel" --dir "$work/data" db export-bundle "$work/foods.db" "${drop[@]+"${drop[@]}"}"
mv -f "$work/foods.db" "$out"
echo "Wrote $out ($(du -h "$out" | cut -f1))"
