#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${Q3_ROOT:?Set Q3_ROOT to the directory containing baseq3}"
sh reference/build.sh
odin build compare -thread-count:2 -out:build/script-compare
out=$(mktemp -d "${TMPDIR:-/tmp}/script-check.XXXXXXXX")
echo "$out" >build/last-comparison
echo "Records in $out"
build/script-compare "$Q3_ROOT" raw | build/script-reference >"$out/c"
build/script-compare "$Q3_ROOT" >"$out/odin"
test -s "$out/c"
wc -l "$out/c"
cmp "$out/c" "$out/odin"
