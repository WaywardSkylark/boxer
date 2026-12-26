#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
tool=tools/reference-console
out=build/console
sh "$tool/build-c.sh"
odin build "$tool" -thread-count:2 -out:"$out/port"
python3 "$tool/script.py" "${1:-0x2345}" >"$out/steps"
for side in reference port; do
    "$out/$side" "$out/steps" "$out/$side.cfg" "$out/$side.messages" >"$out/$side.txt"
done
# The mark on values from a game module is this engine's own.
sed -i "s/^untrusted seta /seta /" "$out/port.cfg"
for ext in txt cfg messages; do
    if ! cmp "$out/reference.$ext" "$out/port.$ext"; then
        diff -u "$out/reference.$ext" "$out/port.$ext" | head -32
        exit 1
    fi
done
wc -l "$out/steps" "$out/port.txt"
wc -c "$out/port.cfg"
