#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
cd "$(dirname "$0")"
mkdir -p build
export SDL_AUDIODRIVER=dummy SDL_AUDIO_DRIVER=dummy
# The compiler distribution has this decoder as C source only on Linux.
# Its checks print the file name: keep the folder of this computer out of it.
${CC:-cc} -O2 -w -c -ffile-prefix-map="$(odin root)/=" "$(odin root)/vendor/stb/src/stb_vorbis.c" -o build/stb_vorbis.o
case "${1:-build}" in
  build) odin build src -o:speed -source-code-locations:filename -out:build/boxer -thread-count:2 ;;
  test)
    for p in core protocol console files vm net server render render/md3 render/script render/mapscene world client sound sound/output sound/vorbis video bots shell shell/sdl play own own/move things walker machine_sound bodies memory ../tools/bodies ../tools/track; do
      odin test src/$p -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true -define:ODIN_TEST_THREADS=2 -thread-count:2 -out:build/${p##*/}-tests
    done ;;
  *) echo "usage: ./build.sh [build|test]" >&2; exit 2 ;;
esac
