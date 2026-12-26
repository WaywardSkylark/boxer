#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Compare local-host output with both cheat modes, using isolated homes.
set -eu
game=$1
ref=$2
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
export HOME="$work" SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy SDL_AUDIO_DRIVER=dummy
export LIBGL_ALWAYS_SOFTWARE=1 LP_NUM_THREADS=2
unset DISPLAY WAYLAND_DISPLAY
mkdir "$work/odin"
build/play-test "$game" "$work/odin" "$work/trace" host >"$work/out" 2>&1 || {
    grep -E 'false$|^(Drop|Fatal|unreleased)' "$work/out" || :
    exit 1
}
sed -n '/^BEGIN$/,/^FINISH$/p' "$work/out" >"$work/actual"
for mode in map devmap; do
    home="$work/$mode"
    mkdir -p "$home/baseq3"
    touch "$home/baseq3/q3key"
    cat >"$home/baseq3/probe.cfg" <<'CFG'
echo BEGIN
sv_cheats
timelimit 7
timelimit
fraglimit 9
fraglimit
g_gravity 700
g_gravity
capturelimit 3
capturelimit
pmove_fixed
pmove_msec 12
pmove_msec
nextmap
g_gametype 3
g_gametype
sv_running 0
timescale 2
echo FINISH
wait 2
quit
CFG
    timeout 60 "$ref" +set fs_basepath "$game" +set fs_homepath "$home" \
        +set com_standalone 0 +set cl_renderer opengl1 +set net_enabled 0 \
        +set s_initsound 0 +set cl_motd 0 +set com_introplayed 1 +set r_fullscreen 0 \
        +set r_mode 0 +set r_picmip 3 +set r_vertexlight 1 +set pmove_fixed 1 \
        +"$mode" q3dm1 +wait 20 +exec probe.cfg >"$home/log" 2>&1
    sed -n '/^BEGIN$/,/^FINISH$/p' "$home/log" >>"$work/expected"
    grep -q '^seta timelimit "7"' "$home/baseq3/q3config.cfg"
done
test "$(grep -c '^FINISH$' "$work/expected")" = 2
diff -u "$work/expected" "$work/actual"
echo "Hosted map and devmap console output matches"
