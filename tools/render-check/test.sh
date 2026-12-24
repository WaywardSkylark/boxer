#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p tools/render-check/build
for shader in src/render/shaders/*.spv; do
    spirv-val --target-env vulkan1.2 "$shader"
done
odin test src/render -thread-count:2 -define:ODIN_TEST_THREADS=2 \
    -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -define:ODIN_TEST_ALWAYS_REPORT_MEMORY=true \
    -out:tools/render-check/build/render-tests
