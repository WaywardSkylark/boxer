#!/bin/sh
set -eu
code="${REF:-reference}/code"
mkdir -p build/bots
cc -DBOTLIB -DBOT_AI -ffunction-sections -fdata-sections -ffp-contract=off -I"$code" tools/reference-bots/reader.c tools/reference-bots/steer.c "$code"/botlib/be_ea.c "$code"/qcommon/q_math.c \
   "$code"/botlib/be_ai_chat.c "$code"/botlib/be_ai_weight.c "$code"/botlib/be_ai_weap.c "$code"/botlib/l_struct.c "$code"/botlib/l_libvar.c \
   "$code"/botlib/l_script.c "$code"/botlib/l_precomp.c "$code"/qcommon/q_shared.c \
   -Wl,--gc-sections -lm -o build/bots/c-ai
odin build tools/reference-bots -thread-count:2 -out:build/bots/odin-ai
BOT_AI=1 python3 tools/reference-bots/compare.py "$1"
