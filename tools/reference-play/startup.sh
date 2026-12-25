#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
check_start() {
    build/play-test "$game" "$home" "$home/trace" startup "$@"
}
game=$1
check_start video/intro.RoQ +cinematic intro.RoQ
cfg="$home/baseq3/q3config.cfg"
if test -f "$cfg" && grep -q 'seta com_introplayed "1"' "$cfg"; then exit 1; fi
check_start first
grep -q 'seta com_introplayed "1"' "$cfg"
check_start video/idlogo.RoQ
check_start '' +echo explicit
