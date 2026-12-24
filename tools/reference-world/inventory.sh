#!/usr/bin/env bash
set -euo pipefail
: "${Q3_ROOT:?Set Q3_ROOT to the directory containing baseq3}"
export LC_ALL=C
bin=build/reference-world
out=build/inventory
mkdir -p "$out"
{
    "$bin" names "$Q3_ROOT" 12345
    find "$Q3_ROOT/baseq3" -type f -printf '%P\n'
} | sort -u > "$out/names"
{
    sed 's/^/F /' "$out/names"
    awk -F/ '{p=""; for(i=1;i<NF;i++){p=p (i==1?"":"/") $i; print "D " p}}' "$out/names" | sort -u
    printf 'D \nD maps\t.bsp\nD scripts\t.shader\nD sound/\t.wav\nD \t/\n'
} > "$out/all"
"$bin" batch "$Q3_ROOT" 12345 < "$out/all" > "$out/c"
# Ask for two stock paks in increasing order, plus one absent checksum.
awk '$1=="search" && $3 ~ /^baseq3\/pak[08]\.pk3$/ {print $5}' "$out/c" | tac > "$out/sums"
echo 0 >> "$out/sums"
printf 'F maps/q3dm1.bsp\nF vm/cgame.qvm\nF vm/ui.qvm\nF default.cfg\nF pak0.pk3\nD maps\nD scripts\nD \t.cfg\n' > "$out/pure"
"$bin" batch "$Q3_ROOT" 12345 $(cat "$out/sums") < "$out/pure" > "$out/c-pure"
wc -l "$out/names" "$out/all" "$out/c"
