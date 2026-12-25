#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${Q3_ROOT:?Set Q3_ROOT to the game directory}"
out=$(mktemp -d "${TMPDIR:-/tmp}/runtime-views.XXXXXXXX")
echo "$out" >build/last-runtime
echo "Output in $out"
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET
for job in shadow2 shadow3 fog; do
    map=q3dm1
    if [[ $job == fog ]]; then map=${FOG_MAP:-q3dm7}; fi
    if ! build/map-viewer --root "$Q3_ROOT" "$map" --job "$job" --png "$out/$job.png" --validation >"$out/$job.log" 2>&1; then
        tail -20 "$out/$job.log" >&2
        exit 1
    fi
    cat "$out/$job.log"
    if grep -Eiq 'VUID-|Validation Error|unreleased|validation warning' "$out/$job.log"; then exit 1; fi
    python3 - "$out/$job.png" <<'PY'
from PIL import Image
import sys
im = Image.open(sys.argv[1]).convert('RGB')
assert im.getpixel((48, 32)) == (0, 0, 255), "wrong cinematic frame"
PY
done
