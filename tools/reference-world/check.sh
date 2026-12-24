#!/usr/bin/env bash
set -eu
bin=$1
: "${Q3_ROOT:?Set Q3_ROOT to the directory containing baseq3}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
map=maps/q3dm1.bsp

for run in a b; do
    "$bin" files "$Q3_ROOT" 12345 "$map" vm/cgame.qvm vm/ui.qvm \
        default.cfg maps/no-such-reference-map.bsp > "$tmp/files.$run"
    time "$bin" collision "$Q3_ROOT" "$map" 12345 100000 > "$tmp/traces.$run"
done
cmp "$tmp/files.a" "$tmp/files.b"
cmp "$tmp/traces.a" "$tmp/traces.b"
awk -F '\t' '
    $1 == "file" && $2 == "maps/q3dm1.bsp" && $3 ~ /^pak[0-9]+ [1-9]/ { map++ }
    $1 == "file" && $3 == "missing" { missing++ }
    $1 == "pure" && length($3) { pure++ }
    END { exit !(map == 1 && missing == 1 && pure == 2) }
' "$tmp/files.a"
awk -F '\t' '
    $1 == "point" || $1 == "box" || $1 == "capsule" { n[$1]++ }
    $1 == "curves" { changed = $3 }
    END {
        print changed, "traces changed with curves disabled"
        exit !(n["point"] == 33334 && n["box"] == 33333 && n["capsule"] == 33333 && changed > 0)
    }
' "$tmp/traces.a"

# Field 12 is the first trace's fraction. A negative fraction is impossible.
sed -E '2s/^(([^[:space:]]+[[:space:]]){11})[0-9a-f]{8}/\1bf800000/' \
    "$tmp/traces.a" > "$tmp/changed"
status=0
cmp "$tmp/traces.a" "$tmp/changed" || status=$?
test "$status" = 1
