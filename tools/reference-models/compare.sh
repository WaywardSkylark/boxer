#!/bin/sh
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d "${TMPDIR:-/tmp}/model-check.XXXXXXXX")
echo "$out" >build/last-models
echo "Output in $out"
trap 'rm -f "$out/input"' EXIT
build/compare "${Q3_ROOT:?Set Q3_ROOT to the game directory}" raw >"$out/input"
build/reference <"$out/input" >"$out/c"
build/compare "$Q3_ROOT" >"$out/odin"
cmp "$out/c" "$out/odin" || { diff -u "$out/c" "$out/odin" | head -20; exit 1; }
cut -f1 "$out/c" | sort | uniq -c
