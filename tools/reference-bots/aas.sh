#!/bin/sh
set -eu
sh tools/reference-bots/build-aas.sh
odin build tools/reference-bots/aas -thread-count:2 -out:build/bots/odin-aas
python3 tools/reference-bots/aas.py "$@"
