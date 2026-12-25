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
for safe in +safe +cvar_restart; do
    # No +echo here. An explicit action suppresses the first-run intro.
    saved=$(mktemp -d "$home/saved.XXXXXX")
    mkdir "$saved/baseq3"
    printf 'seta review_marker "preserve"\nseta com_introplayed "1"\n' > "$saved/original"
    cp "$saved/original" "$saved/baseq3/q3config.cfg"
    build/play-test "$game" "$saved" "$saved/trace" startup first "$safe"
    cmp "$saved/original" "$saved/baseq3/q3config.cfg"

    cfg_home=$(mktemp -d "$home/config.XXXXXX")
    mkdir "$cfg_home/baseq3" "$cfg_home/testmod"
    printf 'set test_config base\n' > "$cfg_home/baseq3/q3config.cfg"
    printf 'set test_auto yes\n' > "$cfg_home/baseq3/autoexec.cfg"
    printf 'set test_config mod\nseta test_written 1\n' > "$cfg_home/testmod/q3config.cfg"
    : > "$cfg_home/testmod/q3key"
    build/play-test "$game" "$cfg_home" "$cfg_home/trace" configs "$safe"
    grep -q 'seta test_written "1"' "$cfg_home/testmod/nested/check.cfg"
    test ! -e "$cfg_home/testmod/refused.txt"
done
for enabled in 0 1; do
    sound_home=$(mktemp -d "$home/audio.XXXXXX")
    mkdir "$sound_home/baseq3"
    printf 'set s_initsound %s\n' "$enabled" > "$sound_home/baseq3/q3config.cfg"
    SDL_AUDIO_DRIVER=dummy build/play-test "$game" "$sound_home" "$sound_home/trace" audio "$enabled"
    dump="$sound_home/baseq3/nested/audio.txt"
    test ! -e "$sound_home/baseq3/refused.cfg"
    grep -q "machgf1b" "$dump"
    grep -q "bytes of sound effects" "$dump"
    grep -q "Sound output:" "$dump"
done
