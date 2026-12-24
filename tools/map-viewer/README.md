# Static map viewer

Build with Odin, SDL3 and a Vulkan 1.2 loader. The shaders are embedded.
See [render-check](../render-check/README.md) for the shader build and
device requirements. Supply a local game directory containing baseq3.
Keep captures outside the checkout.

```sh
sh tools/map-viewer/build.sh
sh tools/map-viewer/test.sh
viewer=tools/map-viewer/build/map-viewer
"$viewer" --root "$Q3_ROOT" q3dm17
"$viewer" --root "$Q3_ROOT" q3dm17 --png /tmp/view.png --view 0 0 100 0 90
```

On Windows build with `odin build tools/map-viewer -out:map-viewer.exe`.
The same options apply. Map names may include maps/ and .bsp.

Fly with WASD and mouse, Space to rise, left Ctrl to descend and left
Shift for triple speed. V switches vsync, F11 switches fullscreen and
Escape exits. Movement ignores collision. The initial view uses the first
intermission point and its target, falling back to the first start plus
26 units of eye height or the origin. Supply `--view X Y Z PITCH YAW` to
use exact eye coordinates and angles in degrees. Positive pitch looks
down. Yaw zero faces +X, 90 faces +Y. Horizontal FOV is 90 degrees with
square pixels and a near plane at 4. No bob, weapon or underwater warp.

## Checks and timings

`--inspect` loads the map and pictures, computes the initial visible
batches and checks allocations without starting SDL or Vulkan.
`--png FILE` renders 960 × 600 offscreen. Add `--benchmark` to time
the same fixed view for 60 frames after five warm-ups. Load includes
the file search, world, texture uploads, device and pipeline setup,
ending before the first frame. Frame time includes visibility, index
generation, GPU work, readback and fence wait. It excludes PNG encoding.
Draw and triangle counts include the sky.

```sh
bash tools/map-viewer/validate.sh "$Q3_ROOT"
```

The script measures without validation, then replays the printed camera
under synchronization validation and memory tracking. It compares the
two PNGs byte for byte. Output goes to a private temporary directory,
recorded in tools/map-viewer/build/last-output. The validation layer must
be installed. Set HEAVY_MAP to replace ojfc-16 on other installations.
The default second map is the largest by uncompressed BSP size in the
test set.

## Comparison with renderergl1

* The static world uses plane faces, triangle soups and quadratic grids.
  Subdivision uses four units of error and curve detail 250. Adjacent
  grids are not stitched, so small cracks can appear at seams.
* The camera uses a fixed far plane of 262144 instead of a far plane
  derived from visible bounds. Leaf clusters, area connectivity and
  frustum restrict submission. Area portals start closed. Coplanar
  surfaces may draw in a different order because batches share pictures.
* For windowed defaults, map overbright is 2, display overbright is 0,
  gamma and intensity are 1 and picmip is 1. The base picture multiplies
  a lightmap or vertex light. Differences can arise from image resizing,
  mip filtering, atlas edge clamping and precision.
* Only the first real picture of a shader is used, including the first
  frame of an animation. Sky uses a static box or cloud picture.
  No stage blending, alpha tests, fog, moving textures, flares, dynamic
  lights, inline brush entities or player models. Backface rejection
  applies to planar surfaces. Missing pictures use a grid or plain sky.
* A map exceeding 2 million output vertices, 12 million indices or
  65 control points per grid dimension is rejected. The render-check
  image limits apply to map pictures too.

## Shader records

Set REF to the ioquake3 source tree and Q3_ROOT to the game directory.
Run `bash tools/map-viewer/compare.sh`. The script compiles the reference
parser directly from tr_shader.c. It uses the same virtual file list as
the viewer, feeds all scripts in that order to ScanAndLoadShaderFiles and
compares text records with cmp. Records stay in a temporary directory.

Each shader record includes its index, spelling, whether it wins lookup,
parse success, flags, explicit sort, fog and sky. Stage records include
state bits, generators, constants, requested pictures and image flags.
Deformation and texture modifier records include wave parameters. Floats
are written as eight hexadecimal digits. The comparison stops at
ParseShader, before driver-specific multitexture optimizations. Picture
and video requests always succeed in the host so absent game assets
cannot mask a parser difference. The CPU tests cover implicit pictures,
final sort defaults and invalid or duplicate definitions. Excess texture
modifiers reject the definition instead of dropping the entire session.
