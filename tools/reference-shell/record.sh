#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
root=$1
bin=$2/Release
out=$PWD/build/shell
mkdir -p "$out"
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
export HOME="$home" SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy
export LIBGL_ALWAYS_SOFTWARE=1 LP_NUM_THREADS=2
unset DISPLAY WAYLAND_DISPLAY
run() {
    exe=$1
    shift
    timeout -k 3 90 "$exe" +set fs_basepath "$root" +set fs_homepath "$home" \
        +set cl_renderer opengl1 +set net_enabled 0 +set s_initsound 0 +set cl_motd 0 +set com_introplayed 1 \
        +set r_fullscreen 0 +set r_mode -1 +set r_customwidth 320 +set r_customheight 240 \
        +set vm_ui 1 +set vm_cgame 1 +set com_maxfps 30 +set bot_enable 0 +set r_picmip 3 +set r_vertexlight 1 "$@"
}
run "$bin/ioquake3" +map q3dm1 +wait 100 +record sample +wait 60 +stoprecord +quit >"$home/record.log" 2>&1
test -s "$home/baseq3/demos/sample.dm_71"
cp "$bin/renderer_opengl1.so" "$out/"
export SHELL_DETAILS="$home/details" SHELL_SCHEDULE="$home/schedule" SHELL_CALLS="$home/calls"
run "$out/reference" +set timedemo 1 +set nextdemo quit +demo sample.dm_71 >"$home/play.log" 2>&1
grep -E 'sizes |[0-9]+ frames .*fps' "$home/play.log"
test -s "$home/schedule"
test -s "$home/calls"
sh tools/reference-shell/compare.sh "$root" "$home"
