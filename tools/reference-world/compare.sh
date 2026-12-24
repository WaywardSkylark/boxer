#!/usr/bin/env bash
set -euo pipefail
: "${Q3_ROOT:?Set Q3_ROOT to the directory containing baseq3}"
out=build/inventory
odin build compare -o:speed -thread-count:2 -out:build/files
build/files "$Q3_ROOT" "$out/pure" $(cat "$out/sums") > "$out/odin-pure"
build/files "$Q3_ROOT" "$out/all" > "$out/odin"
cmp "$out/c-pure" "$out/odin-pure"
cmp "$out/c" "$out/odin"
