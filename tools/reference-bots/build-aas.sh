#!/bin/sh
set -eu
code="${REF:-reference}/code"
mkdir -p build/bots
cc -DBOTLIB -ffunction-sections -fdata-sections -ffp-contract=off -I"$code" tools/reference-bots/aas.c \
   "$code"/botlib/be_aas_entity.c "$code"/botlib/be_aas_file.c "$code"/botlib/be_aas_sample.c "$code"/botlib/be_aas_bspq3.c \
   "$code"/botlib/be_aas_routealt.c "$code"/botlib/be_aas_move.c "$code"/botlib/be_aas_route.c "$code"/botlib/be_aas_reach.c \
   "$code"/botlib/l_script.c "$code"/qcommon/q_shared.c "$code"/qcommon/q_math.c \
   -Wl,--gc-sections -lm -o build/bots/c-aas
