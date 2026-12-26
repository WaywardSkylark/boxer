#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
export SDL_AUDIODRIVER=dummy SDL_AUDIO_DRIVER=dummy
out=build/sound
mkdir -p "$out"
for pkg in sound sound/output sound/vorbis; do
    odin test "src/$pkg" -thread-count:2 -define:ODIN_TEST_THREADS=2 \
        -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -out:"$out/${pkg##*/}-tests"
done
