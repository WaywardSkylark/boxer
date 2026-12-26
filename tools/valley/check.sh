#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Writes every size twice, whole and in cells, compares the bytes, then loads each one and walks its
# road, and compares the walk in one map with the walk in cells.
# Needs base/*.pk3 from tools/make-paks.sh. No graphics processor, five to ten minutes.
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export SDL_AUDIO_DRIVER=dummy
odin build tools/valley -o:speed -thread-count:2 -vet -strict-style -out:build/valley
odin build tools/valley/same -o:speed -thread-count:2 -out:build/valley-same
odin build tools/valley/measure -o:speed -thread-count:2 -out:build/valley-measure
for d in base again; do mkdir -p "$root/$d/maps" "$root/$d/scripts"; done
mkdir "$root/home"
cp base/*.pk3 "$root/base/"
for size in small medium large; do
    build/valley "$size" 7 "$root/base"
    build/valley "$size" 7 "$root/again" >/dev/null
    build/valley-measure "$root" "$root/home" "valley_$size" check
    # One map without single objects is what the cells are cut from.
    for d in base again; do
        build/valley "$size" 7 "$root/$d" 0 >/dev/null
        build/valley "$size" 7 "$root/$d" cells
    done
    build/valley-same "$root/base" "$size"
done
for d in maps scripts; do diff -r "$root/base/$d" "$root/again/$d"; done
echo "the same bytes twice"
