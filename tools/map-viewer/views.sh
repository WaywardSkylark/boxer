#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${REF:?Set REF to the ioquake3 source directory}"
: "${IOQ_BIN:?Set IOQ_BIN to the folder with ioquake3 and renderer_opengl1.so}"
root=${*:-${Q3_ROOT:-}}
[[ -n "$root" && -d "$root/baseq3" ]]
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK I3SOCK
export SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy LP_NUM_THREADS=2 LIBGL_ALWAYS_SOFTWARE=1
out=$(mktemp -d "${TMPDIR:-/tmp}/compare-views.XXXXXXXX")
echo "$out" >build/last-views
echo "Pictures in $out"
run=$(mktemp -d "${TMPDIR:-/tmp}/view-engine.XXXXXXXX")
trap 'rm -rf -- "$run"' EXIT
export HOME="$run/home"
mkdir "$HOME"
cp "$IOQ_BIN/ioquake3" "$run/"
export VIEW_RENDERER="$IOQ_BIN/renderer_opengl1.so"
cases=${VIEW_CASES:-q3dm17 q3dm1 ojfc-16}
width=960 height=600
unset VIEW_HD
defines=()
case "$cases" in
    quality|menu-best|max|max-aniso)
        export VIEW_HD=1
        width=1920 height=1080
        defines=(-DVIEW_HD)
        python3 reference/fullscreen.py "$run"
        export VIEW_RENDERER="$run/fullscreen.so"
        profiles=$cases
        if [[ $cases == quality ]]; then profiles="menu-best max max-aniso"; fi
        cases=
        for profile in $profiles; do
            for job in ${VIEW_JOBS:-sky lava fog curve metal lit items weapon portal mirror flare}; do
                cases+=" $profile-$job"
                if [[ $profile == max && $job == lit ]]; then cases+=" max-projection"; fi
            done
        done
        ;;
esac
cc "${defines[@]}" -DNDEBUG -fPIC -shared -I"$REF/code/renderergl1" -I/usr/include/SDL2 reference/view.c \
    -o "$run/renderer_view.so" -ldl -lm
# Each series starts with an unchanged control at exactly the same camera.
if [[ $cases == settings ]]; then
    cases="picmip0 picmip3 vertex curves bilinear gamma fastsky unlit lod shadow2 shadow3 flares"
fi
status=0
capture() {
    local label=$1 map series setting value control home args extra
    export VIEW_JOB=""
    map=$label
    args=(--benchmark)
    extra=(+set r_picmip 1 +set r_vertexlight 0)
    series=world
    setting=
    value=
    control=
    home=$HOME
    case "$label" in
        world-base) setting=r_gamma; value=1 ;;
        picmip0|picmip3) setting=r_picmip; value=${label#picmip} ;;
        vertex) setting=r_vertexLight; value=1 ;;
        curves) setting=r_subdivisions; value=80 ;;
        bilinear) setting=r_textureMode; value=GL_LINEAR_MIPMAP_NEAREST ;;
        gamma) setting=r_gamma; value=1.6 ;;
        sky-base|fastsky) series=sky; setting=r_fastsky; value=0; if [[ $label == fastsky ]]; then value=1; fi ;;
        lit-base|unlit) series=lit; setting=r_dynamiclight; value=1; if [[ $label == unlit ]]; then value=0; fi ;;
        lod) series=lit; setting=r_lodbias; value=2 ;;
        shadow2|shadow3) series=lit; setting=cg_shadows; value=${label#shadow} ;;
        flare-base|flares) series=flare; setting=r_flares; value=0; if [[ $label == flares ]]; then value=2; fi ;;
        player|items|menu|portal|mirror)
            map=q3dm17
            if [[ "$label" == mirror || "$label" == portal ]]; then map=q3dm0; fi
            export VIEW_JOB="$label"
            args=(--job "$label" --validation)
            ;;
    esac
    if [[ -n ${VIEW_HD:-} ]]; then
        local profile=${label%-*} job=${label##*-}
        local subdivisions=4 bias=0 simple=1 flares=0 shadows=1 aniso=0
        if [[ $profile != menu-best ]]; then
            subdivisions=1 bias=-2 simple=0 flares=1 shadows=2
        fi
        if [[ $profile == max-aniso ]]; then aniso=1; fi
        if [[ $job == projection ]]; then job=lit shadows=3; fi
        case "$job" in
            sky|lit|curve) map=q3dm1 ;;
            flare|portal|mirror) map=q3dm0 ;;
            items|weapon|metal) map=q3dm17 ;;
            fog) map=q3dm7 ;;
            lava) map=q3dm13 ;;
            *) echo "Unknown profile view $job" >&2; exit 2 ;;
        esac
        export VIEW_JOB=$job
        home=$run/$label
        mkdir "$home"
        # The reference accepts only 32 startup commands. Apply the full
        # profile from the private home before renderer initialization.
        mkdir "$home/baseq3"
        local controls=(r_picmip 0 r_texturebits 32 r_colorbits 32 r_ext_compressed_textures 0
            r_textureMode GL_LINEAR_MIPMAP_LINEAR r_vertexLight 0 r_fastsky 0 r_dynamiclight 1
            r_detailtextures 1 r_gamma 1 r_overBrightBits 1 r_subdivisions "$subdivisions"
            r_lodbias "$bias" r_simpleMipMaps "$simple" r_flares "$flares" cg_shadows "$shadows"
            r_ext_texture_filter_anisotropic "$aniso" r_ext_max_anisotropy 1024)
        args=(--profile "$profile" --job "$job" --validation)
        extra=()
        for ((i=0;i<${#controls[@]};i+=2)); do
            args+=(--setting "${controls[i]}" "${controls[i+1]}")
            printf 'set %s "%s"\n' "${controls[i]}" "${controls[i+1]}" >>"$home/baseq3/autoexec.cfg"
        done
        # The original draws no flares even at 1. ioquake3 does.
        echo 'set r_flares "0"' >>"$home/baseq3/autoexec.cfg"
        echo "$label ${controls[*]}"
    elif [[ -n $setting ]]; then
        control=$series-base
        if [[ $label != "$control" && ! -f $out/$control.png ]]; then
            capture "$control"
        fi
        export VIEW_JOB=$series
        map=q3dm1
        if [[ $series == flare ]]; then map=q3dm0; fi
        home=$run/$label
        mkdir "$home"
        args=(--job "$series" --setting "$setting" "$value" --validation)
        extra=(+set "$setting" "$value")
        if [[ $label == flares ]]; then extra=(+set r_flares 1); fi
    fi
    export VIEW_MS=1375
    export VIEW_BGR="$out/$label.bgr"
    build/map-viewer --root "$root" "$map" --time "$VIEW_MS" --png "$out/$label.png" "${args[@]}" >"$out/$label.log" 2>&1 ||
        { cat "$out/$label.log"; exit 1; }
    cat "$out/$label.log"
    if grep -Eiq 'VUID-|Validation Error|validation warning|unreleased' "$out/$label.log"; then exit 1; fi
    VIEW_PLAYER=$(sed -n 's/^player=//p' "$out/$label.log")
    export VIEW_PLAYER
    VIEW_CAMERA=$(sed -n 's/^.* view=//p' "$out/$label.log")
    if [[ -n "$VIEW_JOB" && -z $setting && -z ${VIEW_HD:-} ]]; then VIEW_CAMERA="0 0 0 0 0"; fi
    export VIEW_CAMERA
    [[ -n "$VIEW_CAMERA" ]]
    if [[ $label == gamma ]]; then
        python3 reference/setting.py --gamma "$out/$control" "$out/gamma.expected.png"
        python3 reference/difference.py "$out/$label" "$out/gamma.expected.png" || status=1
    elif ! timeout -k 3 120 "$run/ioquake3" +set fs_basepath "$root" +set fs_homepath "$home" \
        +set cl_renderer view +set net_enabled 0 +set s_initsound 0 +set cl_motd 0 +set com_introplayed 1 \
        +set r_fullscreen 0 +set r_mode -1 +set r_customwidth "$width" +set r_customheight "$height" \
        +set com_maxfps 30 +set bot_enable 0 +set r_ignorehwgamma 1 \
        +set cg_draw2D 0 +set cg_drawGun 0 +set r_ext_multitexture 0 "${extra[@]}" +map "$map" >"$out/$label.gl.log" 2>&1 ||
        [[ ! -s "$VIEW_BGR" ]]; then
        tail -20 "$out/$label.gl.log" >&2
        exit 1
    else
        if [[ -n ${VIEW_HD:-} ]] && ! grep -q 'Capture gamma 0 128 255 overbright 1' "$out/$label.gl.log"; then
            echo "Missing fullscreen gamma table in $label" >&2
            exit 1
        fi
        python3 reference/difference.py "$out/$label" || status=1
    fi
    if [[ -n $control && $label != "$control" ]]; then
        python3 reference/setting.py "$out/$control" "$out/$label" || status=1
    fi
}
for label in $cases; do
    if [[ ! -f $out/$label.png ]]; then capture "$label"; fi
done
exit "$status"
