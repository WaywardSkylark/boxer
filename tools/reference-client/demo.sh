#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
engine=tools/reference-client/engine.sh
if ! sh "$engine" "$1" "$tmp" +map q3dm1 +wait 100 +record original +wait 60 +stoprecord +quit >"$tmp/record.log" 2>&1; then
    grep -Ei 'error|failed|could not|couldn.t|OpenGL' "$tmp/record.log" |tail -8
    exit 1
fi
file="$tmp/baseq3/demos/original.dm_71"
if ! test -s "$file"; then
    grep -Ei 'error|failed|record|demo|level' "$tmp/record.log"|tail -7
    exit 1
fi
echo 'Reference demo created'
mkdir -p build/client
odin build tools/reference-client/play -thread-count:2 -out:build/client/play
build/client/play "$file"
ours="$tmp/baseq3/demos/outgoing.dm_71"
sh tools/reference-client/live.sh "$1" "$ours"
build/client/play "$ours"
if ! sh "$engine" "$1" "$tmp" +set timedemo 1 +set nextdemo quit +demo outgoing.dm_71 >"$tmp/play.log" 2>&1; then
    grep -Ei 'error|failed|could not|couldn.t|demo' "$tmp/play.log" |tail -8
    exit 1
fi
grep -E '[1-9][0-9]* frames .* fps' "$tmp/play.log"
if grep -Eiq 'demo file was truncated|illegible server message|bad demo' "$tmp/play.log"; then exit 1; fi
