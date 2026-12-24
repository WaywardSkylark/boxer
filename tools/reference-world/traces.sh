#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
cd "$(dirname "$0")"
make -j2
odin build traces -thread-count:2 -o:speed -out:build/odin-world
python3 traces.py "$@"
