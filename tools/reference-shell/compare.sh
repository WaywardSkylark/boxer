#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
root=$1
home=$2
build/shell-play "$root" "$home/baseq3/demos/sample.dm_71" "$home/schedule" "$home/odin-details" >"$home/odin"
cmp "$home/calls" "$home/odin" || diff -u "$home/calls" "$home/odin"
cmp "$home/details" "$home/odin-details" || diff -u "$home/details" "$home/odin-details"
wc -l "$home/calls"
