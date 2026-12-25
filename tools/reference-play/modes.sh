#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
runner=${2:-build/play-test}
for item in desktop:-2 custom:-1 640:3 high:4 normal:3 fast:2 fastest:2; do
    choice=${item%:*}
    cfg="$home/$choice/baseq3/modes.cfg"
    mkdir "$home/$choice"
    "$runner" "$1" "$home/$choice" "$home/trace" modes "$choice"
    grep -Fx "seta r_mode \"${item#*:}\"" "$cfg"
done
grep -Fx 'seta r_customwidth "1234"' "$home/custom/baseq3/modes.cfg"
grep -Fx 'seta r_customheight "768"' "$home/custom/baseq3/modes.cfg"
