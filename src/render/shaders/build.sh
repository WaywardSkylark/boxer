#!/bin/sh
set -eu
cd "$(dirname "$0")"
glslc --target-env=vulkan1.2 night.vert -o night.vert.spv
for stage in BRIGHT BLUR AIR EXPOSE COMPOSE; do
    glslc --target-env=vulkan1.2 -D"$stage" night.frag -o "night_$stage.frag.spv"
done
glslc --target-env=vulkan1.2 -DAIR -DMULTI night.frag -o night_MS.frag.spv
for shader in scene.vert scene.frag map.vert copies.vert map.frag gamma.vert gamma.frag; do
    glslc --target-env=vulkan1.2 "$shader" -o "$shader.spv"
done
glslc --target-env=vulkan1.2 -DHAZE map.frag -o haze_map.frag.spv
for shader in map.vert copies.vert map.frag; do
    glslc --target-env=vulkan1.2 -DSUN "$shader" -o "sun_$shader.spv"
done
glslc --target-env=vulkan1.2 -DSUN -DHAZE map.frag -o sun_haze.frag.spv
glslc --target-env=vulkan1.2 caster.vert -o caster.vert.spv
for shader in toy.vert toy.frag; do glslc --target-env=vulkan1.2 "$shader" -o "$shader.spv"; done
glslc --target-env=vulkan1.2 -DHAZE toy.frag -o haze_toy.frag.spv
glslc --target-env=vulkan1.2 -DSHINE -DSUN map.vert -o shine.vert.spv
glslc --target-env=vulkan1.2 -DSHINE -DHAZE map.frag -o shine.frag.spv
glslc --target-env=vulkan1.2 -DSHINE -DHAZE -DSUN map.frag -o shine_sun.frag.spv
glslc --target-env=vulkan1.2 page.vert -o page.vert.spv
for sun in '' sun_; do
    glslc --target-env=vulkan1.2 ${sun:+-DSUN} page.frag -o "${sun}page.frag.spv"
    glslc --target-env=vulkan1.2 ${sun:+-DSUN} -DHAZE page.frag -o "${sun}haze_page.frag.spv"
    glslc --target-env=vulkan1.2 ${sun:+-DSUN} -DHAZE -DSHINE page.frag -o "${sun}shine_page.frag.spv"
done
glslc --target-env=vulkan1.2 -DSHINE -DSUN -DFINISH map.vert -o material.vert.spv
glslc --target-env=vulkan1.2 -DSHINE -DSUN -DFINISH -DCURVED map.vert -o material_curved.vert.spv
glslc --target-env=vulkan1.2 -DSUN -DFINISH copies.vert -o material_copies.vert.spv
glslc --target-env=vulkan1.2 material.frag -o material.frag.spv
glslc --target-env=vulkan1.2 -DSUN material.frag -o material_sun.frag.spv
glslc --target-env=vulkan1.2 -DSHINE -DSUN -DFINISH -DPAGE map.vert -o material_page.vert.spv
glslc --target-env=vulkan1.2 -DSHINE -DSUN -DFINISH -DPAGE -DCURVED map.vert -o material_page_curved.vert.spv
glslc --target-env=vulkan1.2 -DPAGE material.frag -o material_page.frag.spv
glslc --target-env=vulkan1.2 -DPAGE -DSUN material.frag -o material_page_sun.frag.spv
