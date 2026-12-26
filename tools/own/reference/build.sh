#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
g=$1/code/game
mkdir -p build
cc -O2 -ffp-contract=off -fno-strict-aliasing -fwrapv -fPIC -I"$g" -shared -Wl,-z,defs \
    tools/own/reference/bridge.c "$g/bg_pmove.c" "$g/bg_slidemove.c" "$g/q_math.c" -lm -o build/libmovement.so
odin build tools/own/reference -thread-count:2 -out:build/compare-move
