#!/bin/sh
set -eu
q=$1/code/qcommon
mkdir -p build
# Keep the channel itself and replace the socket transport with a capture.
sed '/^\/\/===/q' "$q/net_chan.c" > build/channel.inc
cc -std=gnu11 -O2 -ftrivial-auto-var-init=zero -fwrapv -fno-strict-aliasing -ffunction-sections -fdata-sections -Wl,--gc-sections -Ibuild -I"$q" tools/reference-protocol/reference.c "$q/huffman.c" -o build/reference-protocol
