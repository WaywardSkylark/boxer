#!/bin/sh
set -eu
q=$1/code/qcommon
mkdir -p build
sed -n '/^static void SVC_Status(/,/^}/p; /^void SVC_Info(/,/^}/p' "$q/../server/sv_main.c" >build/queries.inc
cc -O2 -fno-strict-aliasing -fwrapv -ffunction-sections -fdata-sections -Wl,--gc-sections \
  -Ibuild -I"$q" -I"$q/../server" tools/reference-server/reference.c \
  "$q/q_shared.c" "$q/msg.c" "$q/huffman.c" -lm -o build/reference-server
odin build tools/reference-server/compare -thread-count:2 -out:build/compare-server
build/reference-server > build/server-c.txt
build/compare-server > build/server-odin.txt
cmp build/server-c.txt build/server-odin.txt
diff -u build/server-c.txt build/server-odin.txt
wc -l build/server-c.txt
