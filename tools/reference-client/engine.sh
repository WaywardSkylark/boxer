#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
root=$1
home=$2
shift 2
export HOME="$home" SDL_VIDEODRIVER=offscreen SDL_AUDIODRIVER=dummy
export LIBGL_ALWAYS_SOFTWARE=1 LP_NUM_THREADS=2
unset DISPLAY WAYLAND_DISPLAY
timeout -k 3 75 build/Release/ioquake3 +set fs_basepath "$root" +set fs_homepath "$home" \
    +set cl_renderer opengl1 +set net_enabled 0 +set s_initsound 0 +set cl_motd 0 +set com_introplayed 1 \
    +set r_fullscreen 0 +set r_mode -1 +set r_customwidth 320 +set r_customheight 240 \
    +set com_maxfps 30 +set bot_enable 0 +set r_picmip 3 +set r_vertexlight 1 "$@"
