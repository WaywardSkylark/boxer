#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
q=${REF:-reference}/code/qcommon
mkdir -p build/console
cc -DNDEBUG -std=gnu11 -O1 -ffunction-sections -fdata-sections -Wl,--gc-sections \
  -I"$q" tools/reference-console/reference.c "$q/cvar.c" "$q/q_shared.c" \
  -lm -o build/console/reference
