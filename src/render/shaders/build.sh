#!/bin/sh
set -eu
cd "$(dirname "$0")"
for shader in scene.vert scene.frag map.vert copies.vert map.frag gamma.vert gamma.frag; do
    glslc --target-env=vulkan1.2 "$shader" -o "$shader.spv"
done
glslc --target-env=vulkan1.2 -DHAZE map.frag -o haze_map.frag.spv
