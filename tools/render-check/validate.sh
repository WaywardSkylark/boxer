#!/usr/bin/env bash
# The compositor and both screenshot runs have no connection to the desktop.
set -euo pipefail
cd "$(dirname "$0")"
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK I3SOCK
export XDG_RUNTIME_DIR
XDG_RUNTIME_DIR=$(mktemp -d)
pid=
cleanup() {
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
    fi
    rm -rf -- "$XDG_RUNTIME_DIR"
}
trap cleanup EXIT
layers="$HOME/.local/opt/vulkan-layers/usr"
export VK_ADD_LAYER_PATH="$layers/share/vulkan/explicit_layer.d"
export LD_LIBRARY_PATH="$layers/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
unset VK_INSTANCE_LAYERS
unset VK_LAYER_ENABLES
export VK_LAYER_VALIDATE_SYNC=1
run() {
    local log=$1
    shift
    if ! timeout 240s build/render-check --validation "$@" >"build/$log.log" 2>&1; then
        cat "build/$log.log"
        return 1
    fi
    cat "build/$log.log"
    if grep -Eiq 'validat|VUID-|UNASSIGNED-|[Ww]arning|[Ee]rror|[Ll]eak|unreleased' "build/$log.log"; then return 1; fi
}
run first --png build/first.png
run second --png build/second.png
cmp build/first.png build/second.png
echo 'Two identical PNGs'
cat > "$XDG_RUNTIME_DIR/config" <<'CFG'
xwayland disable
output * mode 1280x720
for_window [title="^iOdinquake3$"] floating enable
CFG
WLR_BACKENDS=headless WLR_HEADLESS_OUTPUTS=1 \
    sway -d -c "$XDG_RUNTIME_DIR/config" >build/sway.log 2>&1 &
pid=$!
for i in {1..1200}; do
    for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
        if [[ -S "$socket" ]]; then
            export WAYLAND_DISPLAY="${socket##*/}"
            break 2
        fi
    done
    kill -0 "$pid" 2>/dev/null || break
    sleep .1
done
if [[ -z "${WAYLAND_DISPLAY:-}" ]]; then echo "No private Wayland socket"; tail -25 build/sway.log; exit 1; fi
export SDL_VIDEO_DRIVER=wayland
run stress --stress
grep -qx '1000 frames, 20 resizes, 1 device restart' build/stress.log
