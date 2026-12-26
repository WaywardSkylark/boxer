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
