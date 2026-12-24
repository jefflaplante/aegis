#!/usr/bin/env bash
# libtailscale's exports (tailscale_new, tailscale_up, ...) are its root
# package, a `package main`. Go cannot import a main package, and one
# process can hold only one Go runtime, so its files are copied into the
# Go module that also holds the plugins (Packages/AegisKit/Go) and built
# there as one archive (scripts/build-tailscalekit.sh).
#
# This checks that the copies are exactly the files at the libtailscale
# commit build-tailscalekit.sh pins, and fails if one differs. --write
# copies them first (after bumping LIBTAILSCALE_REF; then also move
# tailscale.com in Packages/AegisKit/Go/go.mod to libtailscale's version).
#
#   ./scripts/sync-libtailscale-exports.sh [--write] [libtailscale checkout]
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
write=0
if [ "${1:-}" = "--write" ]; then write=1; shift; fi
work="${1:-$root/.build/libtailscale}"
dest="$root/Packages/AegisKit/Go"
FILES="tailscale.go tailscale.c tailscale.h fd_other.go fd_linux.go"

ref="$(sed -n 's/^LIBTAILSCALE_REF="\${LIBTAILSCALE_REF:-\([0-9a-f]*\)}"$/\1/p' "$root/scripts/build-tailscalekit.sh")"
[ -n "$ref" ] || { echo "error: no LIBTAILSCALE_REF in scripts/build-tailscalekit.sh" >&2; exit 1; }
[ -d "$work/.git" ] || { echo "error: no libtailscale checkout at $work (build-tailscalekit.sh clones it)" >&2; exit 1; }

problem=0
for f in $FILES; do
  if ! pinned="$(git -C "$work" show "$ref:$f" 2>/dev/null)"; then
    echo "error: libtailscale $ref has no $f" >&2; problem=1; continue
  fi
  if [ "$write" = 1 ]; then
    git -C "$work" show "$ref:$f" > "$dest/$f"
  elif ! cmp -s <(git -C "$work" show "$ref:$f") "$dest/$f"; then
    echo "error: Packages/AegisKit/Go/$f differs from libtailscale $ref:$f" >&2; problem=1
  fi
done
# A new export in libtailscale's root package that is not copied here
# would be missing from the app.
for f in $(git -C "$work" ls-tree --name-only "$ref" | grep -E '\.(go|c|h)$' | grep -v '_test\.go$'); do
  case " $FILES " in *" $f "*) ;; *) echo "error: libtailscale $ref has $f, which is not copied" >&2; problem=1 ;; esac
done
[ "$problem" = 0 ] || { echo "       Run: $0 --write" >&2; exit 1; }
echo "libtailscale's exports match $ref"
