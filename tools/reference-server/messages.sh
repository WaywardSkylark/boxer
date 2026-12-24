#!/bin/sh
set -eu
q=$1/code/qcommon
sv=$q/../server
mkdir -p build
sed -n '/^static void SV_EmitPacketEntities(/,/^}/p; /^static void SV_WriteSnapshotToClient(/,/^}/p; /^void SV_UpdateServerCommandsToClient(/,/^}/p' "$sv/sv_snapshot.c" >build/messages.inc
sed -n '/^static void SV_SendConfigstring(/,/^}/p' "$sv/sv_init.c" >>build/messages.inc
sed -n '/^static void SV_SendClientGameState(/,/^}/p' "$sv/sv_client.c" >>build/messages.inc
cc -O2 -ftrivial-auto-var-init=zero -fno-strict-aliasing -fwrapv -ffunction-sections -fdata-sections -Wl,--gc-sections \
  -Ibuild -I"$q" -I"$sv" tools/reference-server/messages.c \
  "$q/q_shared.c" "$q/msg.c" "$q/huffman.c" -lm -o build/reference-messages
odin build tools/reference-server/messages -thread-count:2 -out:build/compare-messages
build/reference-messages > build/msg-c.txt
build/compare-messages > build/msg-odin.txt
cmp build/msg-c.txt build/msg-odin.txt
diff -u build/msg-c.txt build/msg-odin.txt
wc -l build/msg-c.txt
