#!/bin/sh
set -eu
code="${REF:-reference}/code"
mkdir -p build/bots
cc -DBOTLIB -ffunction-sections -fdata-sections -I"$code" tools/reference-bots/reader.c \
   "$code"/botlib/l_script.c "$code"/botlib/l_precomp.c "$code"/qcommon/q_shared.c \
   -Wl,--gc-sections -lm -o build/bots/reference
