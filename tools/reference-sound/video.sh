#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
export SDL_AUDIODRIVER=dummy SDL_AUDIO_DRIVER=dummy
out=build/sound
mkdir -p "$out"
c=${REF:-reference}/code/client
cc -O2 -fno-strict-aliasing -fwrapv -ffp-contract=off -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -I"$c" tools/reference-sound/video.c -lm -o "$out/c-video"
odin build tools/reference-sound/video -thread-count:2 -o:speed -out:"$out/odin-video"
python3 tools/reference-sound/video.py "$@"
