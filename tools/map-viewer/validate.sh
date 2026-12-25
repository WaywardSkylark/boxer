#!/usr/bin/env bash
# Run against local files without opening a window. Keep output outside the tree.
set -euo pipefail
root=${*:-${Q3_ROOT:-}}
[[ -d "$root/baseq3" && -n "$root" ]] || { echo 'Pass the directory containing baseq3 or set Q3_ROOT.' >&2; exit 2; }
viewer="$(dirname "$0")/build/map-viewer"
[[ -x "$viewer" ]] || { echo 'Run tools/map-viewer/build.sh first.' >&2; exit 2; }
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET SWAYSOCK VK_LAYER_ENABLES VK_INSTANCE_LAYERS
layers="$HOME/.local/opt/vulkan-layers/usr"
if [[ -d "$layers/share/vulkan/explicit_layer.d" ]]; then
    export VK_ADD_LAYER_PATH="$layers/share/vulkan/explicit_layer.d"
    export LD_LIBRARY_PATH="$layers/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
out=$(mktemp -d "${TMPDIR:-/tmp}/map-viewer.XXXXXXXX")
echo "$out" > "$(dirname "$viewer")/last-output"
echo "Output in $out"
for map in q3dm17 "${HEAVY_MAP:-ojfc-16}"; do
    [[ "$map" =~ ^[a-zA-Z0-9_-]+$ ]] || exit 2
    log="$out/$map.log"
    if ! "$viewer" --root "$root" "$map" --time 1375 --png "$out/$map.png" --benchmark >"$log" 2>&1; then
        tail -30 "$log" >&2
        exit 1
    fi
    cat "$log"
    read -r -a view <<< "$(sed -n 's/^.* view=//p' "$log")"
    [[ ${#view[@]} -eq 5 ]]
    check="$out/$map.validation.log"
    if ! VK_LAYER_VALIDATE_SYNC=1 "$viewer" --root "$root" "$map" --view "${view[@]}" --time 1375 --validation --png "$out/$map.check.png" >"$check" 2>&1 ||
        grep -Eiq 'validation|vuid|warning|error|unreleased|unassigned' "$check"; then
        tail -30 "$check" >&2
        exit 1
    fi
    cmp "$out/$map.png" "$out/$map.check.png"
    echo "$map validation passed, matching PNGs"
done
