#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
q=$1/code/qcommon
mkdir -p build
sed -n '/^void Info_Print(/,/^}/p' "$q/common.c" >build/admin.inc
sed -n '/^static client_t \*SV_GetPlayerBy/,/^}/p; /^static int SV_Strlen(/,/^}/p; /^static void SV_\(Status\|KickNum\|DumpUser\)_f(/,/^}/p' "$q/../server/sv_ccmds.c" >>build/admin.inc
cc -O2 -ffunction-sections -fdata-sections -Wl,--gc-sections -Ibuild -I"$q" -I"$q/../server" tools/reference-server/admin.c "$q/q_shared.c" -lm -o build/admin-c
odin build tools/reference-server/admin -thread-count:2 -out:build/admin-odin
build/admin-c > build/admin-c.txt
build/admin-odin > build/admin-odin.txt
cmp build/admin-c.txt build/admin-odin.txt
diff -u build/admin-c.txt build/admin-odin.txt
wc -l build/admin-c.txt
