#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
export SDL_AUDIO_DRIVER=dummy
mkdir -p "$root/install/base/maps" "$root/home"
run() {
    build/own-test "$root/install" "$root/home" "$1"
}
run empty
run saved
run override
mkdir -p "$root/home/base"
printf 'seta in_joystick "0"\n' >"$root/home/base/q3config.cfg"
printf 'broken' >"$root/install/base/maps/trial.bsp"
run bad
truncate -s 134217732 "$root/install/base/maps/trial.bsp"
run big
python3 tools/own/course.py "$root/install/base/maps/trial.bsp"
python3 - "$root/install/base/maps/trial.bsp" <<'PY'
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
at, size = struct.unpack_from("<ii", d, 8+7*8)
struct.pack_into("<ii", d, 8+7*8, len(d), 300*40)
d += d[at:at+40]*300
open(sys.argv[1], "wb").write(d)
PY
run many
for limit in corners triangles; do
    python3 tools/own/course.py "$root/install/base/maps/trial.bsp"
    python3 - "$root/install/base/maps/trial.bsp" "$limit" <<'PY'
import struct, sys
d = bytearray(open(sys.argv[1], "rb").read())
corners, indices = (2000001, 3) if sys.argv[2] == "corners" else (3, 12000003)
surface = struct.pack("<12i", 0, -1, 3, 0, corners, 0, indices, -3, 0, 0, 0, 0) + bytes(56)
for lump, data in ((10, bytes(44*corners)), (11, bytes(4*indices)), (13, surface)):
    struct.pack_into("<ii", d, 8+lump*8, len(d), len(data))
    d += data
open(sys.argv[1], "wb").write(d)
PY
    run "$limit"
done
python3 tools/own/course.py "$root/install/base/maps/trial.bsp"
run course
LC_ALL=C sed 's/info_player_start/info_player_other/g' "$root/install/base/maps/trial.bsp" >"$root/nostart"
mv "$root/nostart" "$root/install/base/maps/trial.bsp"
run nostart
if [ "$#" -gt 0 ]; then
    mkdir -p "$root/one/base"
    for p in boxer-base boxer-testmaps; do
        cp "$1/base/$p.pk3" "$root/one/base/"
        build/own-test "$root/one" "$root/home" "$p"
        rm "$root/one/base/$p.pk3"
    done
    build/own-test "$1" "$root/home" main
fi
