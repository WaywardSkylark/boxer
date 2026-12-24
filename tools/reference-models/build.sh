#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
q="${REF:?Set REF to the ioquake3 source directory}/code"
cc -std=gnu11 -O2 -DNDEBUG -ffp-contract=off -fno-strict-aliasing -ffunction-sections -fdata-sections \
  -I"$q/renderergl1" -I/usr/include/SDL2 reference.c "$q/qcommon/q_math.c" "$q/qcommon/q_shared.c" \
  -Wl,--gc-sections -lm -o build/reference
