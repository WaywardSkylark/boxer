#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# check-layers.sh has to find each of these, and nothing in a clean tree.
set -eu
check=$(cd "$(dirname "$0")" && pwd)/check-layers.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/src/lib/a" "$work/src/own" "$work/tools"
: >"$work/tools/layers-left.txt"
expect() { # RESULT TEXT
    got=0; said=$("$check" "$work") || got=1
    case "$said" in *"$2"*) ;; *) got=-1 ;; esac
    [ "$got" = "$1" ] || { echo "check-layers-test: wanted $1 and \"$2\", got: $said" >&2; exit 1; }
}
printf 'import "core:os"\nimport b "../b"\n' >"$work/src/lib/a/a.odin"
printf 'import "../lib/a"\n// They ride a lift.\n' >"$work/src/own/own.odin"
expect 0 "0 wrong"
echo 'import "../../own"' >"$work/src/lib/a/bad.odin"; expect 1 "outside src/lib"
echo 'import "vendor:sdl3"' >"$work/src/lib/a/bad.odin"; expect 1 "a library uses vendor:sdl3"
rm "$work/src/lib/a/bad.odin"
echo 'import "../../../game"' >"$work/src/own/bad.odin"; expect 1 "outside src"
echo '// Like the Hare.' >"$work/src/own/bad.odin"; expect 1 "bad.odin:1: names a part of the game: Hare"
echo 'src/own/bad.odin game' >"$work/tools/layers-left.txt"; expect 0 "1 files left"
rm "$work/src/own/bad.odin"; expect 1 "take it out"
echo "check-layers-test: all found"
