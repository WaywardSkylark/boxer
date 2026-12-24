#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
export SDL_AUDIODRIVER=dummy SDL_AUDIO_DRIVER=dummy
out=build/sound
mkdir -p "$out/stb/lib" "$out/stb/vorbis"
root=$(odin root)
stb=$root/vendor/stb
cp "$stb"/vorbis/*.odin "$out/stb/vorbis/"
cc -O2 -c "$stb/src/stb_vorbis.c" -o "$out/vorbis.o"
ar rcs "$out/stb/lib/stb_vorbis.a" "$out/vorbis.o"
export TEST_VORBIS="$PWD/$out/silence.ogg"
ffmpeg -nostdin -loglevel error -y -threads 1 -f s16le -ar 22050 -ac 2 -i /dev/zero -t 0.1 -c:a libvorbis -threads 1 "$TEST_VORBIS"
for pkg in sound sound/output sound/vorbis; do
    odin test "src/$pkg" -collection:stb="$out/stb" -thread-count:2 -define:ODIN_TEST_THREADS=2 \
        -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -out:"$out/${pkg##*/}-tests"
done
