#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
q="${REF:?Set REF to the ioquake3 source root}/code"
cc -DNDEBUG -O1 -std=gnu11 -ffunction-sections -fdata-sections -ffp-contract=off \
    -I"$q/renderergl1" -I/usr/include/SDL2 reference/parser.c "$q/qcommon/q_shared.c" "$q/qcommon/q_math.c" \
    -Wl,--gc-sections -lm -o build/script-reference
