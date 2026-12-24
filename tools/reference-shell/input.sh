#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
q=${1:-reference}/code/qcommon
c=$q/../client
out=build/shell
mkdir -p "$out"
cc -O2 -fwrapv -fno-strict-aliasing -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -I"$q" -I"$c" tools/reference-shell/input.c "$c/cl_keys.c" "$q/q_shared.c" "$q/q_math.c" -lm -o "$out/input"
"$out/input" > "$out/c.txt"
odin build tools/reference-shell/compare -thread-count:2 -out:"$out/compare"
"$out/compare" > "$out/odin.txt"
cmp "$out/c.txt" "$out/odin.txt" || diff -u "$out/c.txt" "$out/odin.txt"
wc -l "$out/c.txt"
