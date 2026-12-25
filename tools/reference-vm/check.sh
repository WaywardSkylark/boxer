#!/bin/sh
set -eu
: "${Q3_ROOT:?set Q3_ROOT to the directory containing baseq3}"
for name in qagame cgame ui 1 71 43981 99731; do
    for runner in reference odin; do
        python3 tools/reference-vm/input.py "$name" | "build/$runner-vm" "$name" > "build/$runner-$name.txt"
    done
    python3 tools/reference-vm/input.py "$name" | build/odin-vm "$name" translated > "build/translated-$name.txt"
    cmp "build/reference-$name.txt" "build/translated-$name.txt"
    cmp "build/reference-$name.txt" "build/odin-$name.txt"
    diff -u "build/reference-$name.txt" "build/odin-$name.txt"
    wc -l "build/odin-$name.txt"
done

python3 tools/reference-vm/input.py bench >build/vm-loop.bin
for runner in reference odin; do
    : >"build/$runner-times.txt"
done
for i in 1 2 3 4 5 6 7; do
    for runner in reference odin; do
        "build/$runner-vm" bench <build/vm-loop.bin >"build/$runner-bench.txt" 2>>"build/$runner-times.txt"
    done
    cmp build/reference-bench.txt build/odin-bench.txt
done
for runner in reference odin; do
    printf '%s median ' "$runner"
    sort -n -k3 "build/$runner-times.txt" | sed -n '4p'
done
