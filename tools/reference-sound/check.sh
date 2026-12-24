#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
export SDL_AUDIODRIVER=dummy
c=${1:-reference}/code/client
out=build/sound
mkdir -p "$out"
sed -n '/^static int ResampleSfx(/,/^}/p' "$c/snd_mem.c" >"$out/resample.inc"
cc -O2 -fwrapv -fno-strict-aliasing -ffp-contract=off -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -I"$c" -I"$out" tools/reference-sound/mix.c "$c/snd_mix.c" "$c/../qcommon/q_math.c" -lm -o "$out/c"
"$out/c" >"$out/c.txt"
odin build tools/reference-sound/compare -thread-count:2 -out:"$out/odin"
"$out/odin" >"$out/odin.txt"
cmp "$out/c.txt" "$out/odin.txt"
wc -l "$out/c.txt"
