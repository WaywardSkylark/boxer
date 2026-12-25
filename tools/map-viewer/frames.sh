#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
cd "$(dirname "$0")"
: "${REF:?Set REF to the ioquake3 source directory}"
: "${IOQ_BIN:?Set IOQ_BIN to the folder with ioquake3 and renderer_opengl1.so}"
: "${Q3_ROOT:?Set Q3_ROOT to the game directory}"
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK I3SOCK
export SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy LP_NUM_THREADS=2
out=${REPLAY:-$(mktemp -d "${TMPDIR:-/tmp}/demo-frames.XXXXXXXX")}
mkdir -p build
echo "$out" >"${RESULT_FILE:-build/last-frames}"
echo "Frames in $out"
export VIEW_RENDERER="$IOQ_BIN/renderer_opengl1.so"
if [[ -z ${REPLAY:-} ]]; then
    cp "$IOQ_BIN/ioquake3" "$out/"
    cc -O2 -DNDEBUG -fPIC -shared -I"$REF/code/renderergl1" -I/usr/include/SDL2 reference/frames.c \
        -o "$out/renderer_frames.so" -ldl -lm -lGL
    cp "$VIEW_RENDERER" "$out/"
fi
run() {
    local log=$1
    shift
    timeout -k 3 180 "$out/ioquake3" +set fs_basepath "$Q3_ROOT" +set fs_homepath "$HOME" \
        +set ttycon 0 +set name Player +set net_enabled 0 +set s_initsound 0 +set cl_motd 0 +set com_introplayed 1 \
        +set r_fullscreen 0 +set r_mode -1 +set r_customwidth 960 +set r_customheight 600 \
        +set com_maxfps 60 +set bot_enable 0 +set r_picmip 1 +set r_vertexlight 0 +set r_ignorehwgamma 1 \
        +set cg_draw2D 1 +set cg_drawGun 1 +set r_ext_multitexture 0 "$@" </dev/null >"$log" 2>&1 ||
        { tail -20 "$log"; exit 1; }
}
for map in ${MAPS:-q3dm1 q3dm17 ojfc-16}; do
    export PREFIX="$out/$map" STREAM="$out/$map.calls" HOME="$out/home-$map"
    if [[ -z ${REPLAY:-} ]]; then
        mkdir -p "$HOME/baseq3"
        if [[ -n ${DEMO_DIR:-} ]]; then
            mkdir -p "$HOME/baseq3/demos"
            cp "$DEMO_DIR/home-$map/baseq3/demos/sample.dm_71" "$HOME/baseq3/demos/"
        else
            echo 'wait 80;record sample;+right;+attack;wait 80;-attack;-right;+forward;wait 60;-forward;+left;wait 80;-left;+attack;wait 60;-attack;stoprecord;quit' >"$HOME/baseq3/path.cfg"
            run "$PREFIX.record" +set cl_renderer opengl1 +set fixedtime 16 +map "$map" +exec path.cfg
        fi
        test -s "$HOME/baseq3/demos/sample.dm_71" || { tail -20 "$PREFIX.record"; exit 1; }
        run "$PREFIX.gl" +set cl_renderer frames +set fixedtime 0 +set timedemo 1 +set nextdemo quit +demo sample.dm_71
        grep -E 'GL_RENDERER|[0-9]+ frames .*fps' "$PREFIX.gl"
        grep -m1 '^cost' "$PREFIX.gl"
    fi
    if [[ ${CAPTURE_ONLY:-} == 1 ]]; then continue; fi
    if [[ ${INSPECT_ONLY:-} == 1 ]]; then
        build/frames "$Q3_ROOT" "$PREFIX" inspect
        continue
    fi
    for mode in validation timing; do
        build/frames "$Q3_ROOT" "$PREFIX" "$mode" >"$PREFIX.$mode" 2>&1 ||
            { tail -20 "$PREFIX.$mode"; exit 1; }
        head -2 "$PREFIX.$mode"
    done
    for shot in "$PREFIX"-???.png; do
        base=${shot%.png}
        if [[ -f $base.bgr ]]; then python3 reference/difference.py "$base"
        else python3 reference/difference.py "$base" "$base.gl.png"; fi
    done
    python3 reference/cost.py "$PREFIX"
done
