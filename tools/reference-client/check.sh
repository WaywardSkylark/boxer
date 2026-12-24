#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
q=${1:-reference}/code/qcommon
c=$q/../client
out=build/client
mkdir -p "$out"
{
    grep -E "^#define.*(MAX_PACKETLEN|FRAGMENT_SIZE|FRAGMENT_BIT)" "$q/net_chan.c"
    sed -n '/^void Netchan_TransmitNextFragment(/,/^}/p; /^void Netchan_Transmit(/,/^}/p; /^void QDECL NET_OutOfBandData(/,/^}/p' "$q/net_chan.c"
    sed -n '/^qboolean CL_Netchan_TransmitNextFragment(/,/^}/p; /^void CL_Netchan_Transmit(/,/^}/p' "$c/cl_net_chan.c"
    sed -n '/^void CL_WritePacket(/,/^}/p' "$c/cl_input.c"
    sed -n '/^void CL_DeltaEntity /,/^}/p; /^void CL_ParsePacketEntities(/,/^}/p; /^void CL_ParseSnapshot(/,/^}/p' "$c/cl_parse.c"
} > "$out/client.inc"
cc -O2 -ftrivial-auto-var-init=zero -fwrapv -fno-strict-aliasing -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -I"$out" -I"$q" -I"$c" tools/reference-client/reference.c "$q/q_shared.c" "$q/msg.c" "$q/huffman.c" -lm -o "$out/reference"
"$out/reference" > "$out/c.txt"
odin build tools/reference-client/compare -thread-count:2 -out:"$out/compare"
"$out/compare" > "$out/odin.txt"
cmp "$out/c.txt" "$out/odin.txt"
wc -l "$out/c.txt"
