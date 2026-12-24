#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p tools/render-check/build
odin build tools/render-check -thread-count:2 -out:tools/render-check/build/render-check
