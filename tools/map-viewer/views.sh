#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${REF:?Set REF to the ioquake3 source directory}"
: "${IOQ_BIN:?Set IOQ_BIN to the folder with ioquake3 and renderer_opengl1.so}"
root=${*:-${Q3_ROOT:-}}
[[ -n "$root" && -d "$root/baseq3" ]]
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK I3SOCK
export SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy LP_NUM_THREADS=2 LIBGL_ALWAYS_SOFTWARE=1
out=$(mktemp -d /tmp/compare-views.XXXXXXXX)
echo "$out" >build/last-views
echo "Pictures in $out"
run=$(mktemp -d /tmp/view-engine.XXXXXXXX)
trap 'rm -rf -- "$run"' EXIT
export HOME="$run/home"
mkdir "$HOME"
cp "$IOQ_BIN/ioquake3" "$run/"
export VIEW_RENDERER="$IOQ_BIN/renderer_opengl1.so"
cc -DNDEBUG -fPIC -shared -I"$REF/code/renderergl1" -I/usr/include/SDL2 reference/view.c \
    -o "$run/renderer_view.so" -ldl -lm
for label in ${VIEW_CASES:-q3dm17 q3dm1 ojfc-16}; do
    export VIEW_JOB=""
    map=$label
    args=(--benchmark)
    case "$label" in
        player|items|menu|portal|mirror)
            map=q3dm17
            if [[ "$label" == mirror || "$label" == portal ]]; then map=q3dm0; fi
            export VIEW_JOB="$label"
            args=(--job "$label" --validation)
            ;;
    esac
    export VIEW_MS=1375
    export VIEW_BGR="$out/$label.bgr"
    build/map-viewer --root "$root" "$map" --time "$VIEW_MS" --png "$out/$label.png" "${args[@]}" >"$out/$label.log" 2>&1
    cat "$out/$label.log"
    VIEW_CAMERA=$(sed -n 's/^.* view=//p' "$out/$label.log")
    if [[ -n "$VIEW_JOB" ]]; then VIEW_CAMERA="0 0 0 0 0"; fi
    export VIEW_CAMERA
    [[ -n "$VIEW_CAMERA" ]]
    if ! timeout -k 3 120 "$run/ioquake3" +set fs_basepath "$root" +set fs_homepath "$HOME" \
        +set cl_renderer view +set net_enabled 0 +set s_initsound 0 +set cl_motd 0 +set com_introplayed 1 \
        +set r_fullscreen 0 +set r_mode -1 +set r_customwidth 960 +set r_customheight 600 \
        +set com_maxfps 30 +set bot_enable 0 +set r_picmip 1 +set r_vertexlight 0 +set r_ignorehwgamma 1 \
        +set cg_draw2D 0 +set cg_drawGun 0 +set r_ext_multitexture 0 +map "$map" >"$out/$label.gl.log" 2>&1 ||
        [[ ! -s "$VIEW_BGR" ]]; then
        tail -20 "$out/$label.gl.log" >&2
        exit 1
    fi
    python3 reference/difference.py "$out/$label"
done
