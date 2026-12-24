#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p tools/map-viewer/build
odin build tools/map-viewer -o:speed -thread-count:2 -out:tools/map-viewer/build/map-viewer
