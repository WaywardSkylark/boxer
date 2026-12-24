#!/bin/sh
set -eu
sh tools/reference-bots/build-c.sh
odin build tools/reference-bots -thread-count:2 -out:build/bots/port
python3 tools/reference-bots/compare.py "$1"
