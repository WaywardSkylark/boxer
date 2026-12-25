#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
q=$1/code/qcommon
c=$q/../client
out=build/play
mkdir -p "$out"
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
sed -n '/^void CL_FirstSnapshot(/,/^}/p' "$c/cl_cgame.c" > "$out/first.inc"
{
    grep -E "^#define.*(MAX_PACKETLEN|FRAGMENT_SIZE|FRAGMENT_BIT)" "$q/net_chan.c"
    sed -n '/^void Netchan_TransmitNextFragment(/,/^}/p; /^void Netchan_Transmit(/,/^}/p; /^void QDECL NET_OutOfBandData(/,/^}/p' "$q/net_chan.c"
    sed -n '/^qboolean CL_Netchan_TransmitNextFragment(/,/^}/p; /^void CL_Netchan_Transmit(/,/^}/p' "$c/cl_net_chan.c"
    sed -n '/^void CL_WritePacket(/,/^}/p' "$c/cl_input.c"
    sed -n '/^void CL_DeltaEntity /,/^}/p; /^void CL_ParsePacketEntities(/,/^}/p; /^void CL_ParseSnapshot(/,/^}/p' "$c/cl_parse.c"
} > "$out/client.inc"
cc -O2 -ftrivial-auto-var-init=zero -fwrapv -fno-strict-aliasing -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -I"$out" -I"$q" -I"$c" tools/reference-play/replay.c "$q/q_shared.c" "$q/msg.c" "$q/huffman.c" -lm -o "$out/reference"
export SDL_AUDIO_DRIVER=dummy
build/play-test "$2" "$home" "$out/state" ${3:-} > "$out/odin.txt"
"$out/reference" < "$out/state" > "$out/c.txt"
cmp "$out/c.txt" "$out/odin.txt" || diff -u "$out/c.txt" "$out/odin.txt"
wc -l "$out/c.txt"
