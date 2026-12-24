# Map viewer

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
down. Pass `--time MS` to freeze animation at that millisecond. Snapshots
default to zero. The window normally advances from zero after loading.
Yaw zero faces +X, 90 faces +Y. Horizontal FOV is 90 degrees with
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

The script freezes time at 1375 ms and measures without validation,
then replays the printed camera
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
* Shader passes run in sort order. Each group reuses the visible indices
  for its passes. Pipelines are keyed by blend, depth, alpha test, cull
  and polygon offset, built when the target format is first known and
  retained over same-format resizes. CPU stage evaluation writes transformed
  vertices to the current frame slot after its fence. No optional Vulkan
  features are required.
* The sky draws first with a static outer box and an eight-by-eight grid
  per cloud face. Fog uses the BSP brush plane, a 256-by-32 lookup image
  and the shader's fog color and opaque distance. Inline models use their
  initial poses, including open doors and lowered platforms. There is no
  game simulation, player model, portal view, dynamic light or flare.
  A videoMap uses the first decoded RoQ frame and ignores sound.
  Entity color defaults to white. Noise uses a fixed lattice seed and
  can differ from the reference runtime. Game text defaults to empty.
* The viewer limits a map to 256 pipeline states, 4096 material groups,
  2 million source vertices, 4 million stage vertices, 12 million indices
  and 65 control points per grid dimension. The render-check image limits
  apply to map pictures too.

## Fixed OpenGL comparisons

Set REF and Q3_ROOT as below. Set IOQ_BIN to the absolute path of a
Linux build directory containing ioquake3 and renderer_opengl1.so.
Run `bash tools/map-viewer/views.sh` with the built viewer, a C compiler,
SDL2 headers, Python and Pillow installed. Both renderers run offscreen.
The script uses a private home and a temporary copy of the executable.
The test renderer module forwards the public renderer API to the original
OpenGL library, supplies the viewer's eye, basis, field of view and time,
and queues an uncompressed frame read immediately after the world scene.
It strips transient entities and keeps inline models submitted by the game.
The client may submit different movers and area visibility from the viewer.

Each view produces Vulkan, OpenGL and absolute-difference PNGs outside
the tree. MAE and RMSE are measured over 8-bit RGB channels without scaling
or alignment. The within-eight percentage counts a pixel only when all
three differences are at most eight. The reference runs with software
OpenGL, hardware gamma disabled and multitexture disabled to expose
individual passes.

### Results at 960 × 600 and 1375 ms

These are the default intermission cameras with the local baseq3 search
order. Installed replacement scripts and pictures can affect the result.

| Map | RGB MAE | RGB RMSE | Pixels within 8 | Largest channel error | Draws | Pipelines |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| q3dm17 | 0.142 | 1.227 | 99.30% | 65 | 79 | 10 |
| q3dm1 | 0.498 | 1.707 | 99.28% | 118 | 101 | 10 |
| ojfc-16 | 0.162 | 0.498 | 99.98% | 110 | 24 | 6 |

The sky flag alone does not select sky rendering. On q3dm17 the shader
has an ordinary black texture stage and no skyParms. Skipping those
surfaces exposed the clear color. The same clear-color difference
accounted for 205,081 pixels on ojfc-16. The viewer now draws ordinary
stages and clears uncovered map pixels to black. PNGs have opaque alpha,
so the blend factors on metal edges no longer show through in viewers.

The lightmap overbright calculation agrees with the reference. The
previous positive bias came from rounding each mip average up at half
steps and blending between mip levels. The viewer now truncates integer
averages and uses the closest mip level with linear filtering inside it.
The two-sided teleporter widget has two additive stages. At (460,147)
the RGB error fell from (0,20,35) to (0,1,1) with the same time and
blend settings. Triangle soups now use vertex lighting regardless of
the BSP lightmap field, matching ParseTriSurf. This removed the bright
grate-lamp error and reduced the largest q3dm17 difference from 137 to 65.

A diagnostic run kept the same time, camera and picmip, but forced
GL_LINEAR and a Vulkan maximum LOD of zero. The following counts use
half-open pixel rectangles with the origin at top left. Each count is
the number of pixels exceeding eight in at least one channel.

| Region | x range | y range | Normal | Base level only |
| --- | --- | --- | ---: | ---: |
| q3dm17 upper teleporter | 440–520 | 100–160 | 68 | 2 |
| q3dm17 jump pad | 433–530 | 460–490 | 166 | 44 |
| q3dm17 reflective trim | 324–386 | 405–439 | 1,096 | 1,096 |
| q3dm1 vertical rusted trim | 390–430 | 62–322 | 1,131 | 881 |
| q3dm1 animated floor | 402–538 | 432–516 | 1,580 | 1,574 |

Mip selection explains much of the error on the moving orange edges.
It does not explain the persistent blocks. Pixel rays hit the
environment-mapped, alpha-blended pewter on q3dm17 and the scrolling,
turbulent fire under an alpha-blended floor on q3dm1. The latter has
the peak difference at (510,458). These layered materials still need a
per-stage comparison to separate coordinate generation, sampling and
blending. The reference reported zero stitched LOD cracks on all three
maps and the differences showed no open curve seams.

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

The installed-file comparison produced 28,773 identical records from
303 files, 6,943 definitions and 6,527 unique names. No installed script
used videoMap. A synthetic 16 × 16 RoQ frame tests poster decoding.
