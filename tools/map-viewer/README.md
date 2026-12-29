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
  grids in a common LOD group share error thresholds. Where one grid
  lacks a midpoint, subdivision inserts a row or column and recomputes
  the normals. The tests cover reversed edges, perpendicular grid axes
  and the near and far choices of indices.
* The camera uses a fixed far plane of 262144 instead of a far plane
  derived from visible bounds. Leaf clusters, area connectivity and
  frustum restrict submission. Area portals start closed. Faces within
  a batch follow the BSP child and leaf surface order.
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
  initial poses, including open doors and lowered platforms. The ordinary
  fly-through has no game simulation. Fixed jobs use the scene calls below.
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
three differences are at most eight. Each comparison requires two 960 × 600
captures, at least 98.5% of pixels within eight and MAE at most 1.0.
These limits allow some margin beyond the mirror scene (98.99%, 0.576).
Inspect the saved difference image for localized errors even on a pass.
Run `python3 reference/test_difference.py` to check the comparison itself. The reference runs with software
OpenGL, hardware gamma disabled and multitexture disabled to expose
individual passes.

### Results at 960 × 600 and 1375 ms

These are the default intermission cameras with the local baseq3 search
order. Installed replacement scripts and pictures can affect the result.

| Map | RGB MAE | RGB RMSE | Pixels within 8 | Largest channel error | Draws | Pipelines |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| q3dm17 | 0.059 | 0.545 | 99.92% | 65 | 79 | 13 |
| q3dm1 | 0.447 | 1.071 | 99.55% | 73 | 101 | 14 |
| ojfc-16 | 0.162 | 0.498 | 99.98% | 110 | 24 | 8 |

The sky flag alone does not select sky rendering. On q3dm17 the shader
has an ordinary black texture stage and no skyParms. Skipping those
surfaces exposed the clear color. The same clear-color difference
accounted for 205,081 pixels on ojfc-16. The viewer now draws ordinary
stages and clears uncovered map pixels to black. PNGs have opaque alpha,
so the blend factors on metal edges no longer show through in viewers.

Compared with separate texture and lightmap passes, the single pass changed eight of 1,728,000 pixels by more than 1/255 here. Two on q3dm17 at (336,369) and (623,369) changed by up to 52/255, five on q3dm8 and one on q3ctf3 by 2/255.

The lightmap overbright calculation agrees with the reference. The
previous positive bias came from rounding each mip average up at half
steps and blending between mip levels. The viewer now truncates integer
averages and uses the closest mip level with linear filtering inside it.
The two-sided teleporter widget has two additive stages. At (460,147)
the RGB error fell from (0,20,35) to (0,1,1) with the same time and
blend settings. Triangle soups now use vertex lighting regardless of
the BSP lightmap field, matching ParseTriSurf. This removed the bright
grate-lamp error and reduced the largest q3dm17 difference from 137 to 65.

Before the destination alpha fix, a diagnostic run kept the same time, camera and picmip, but forced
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
The persistent blocks on the trim and floor came from destination alpha.
To isolate layers, use `--passes SHADER N` to draw only the first N
stages of a named world shader. For the OpenGL checks the renderer
remapped the same surface to a temporary shader with the corresponding
stages. The first stage alone and the first two stages together both
matched within eight throughout each rectangle.

Both third stages blend a lightmap using DST_COLOR and ONE_MINUS_DST_ALPHA.
The reference uses a 24-bit RGB framebuffer, so the second factor is zero.
The Vulkan target had retained alpha from the translucent second stage,
adding part of the destination color again. Scene pipelines now clear
alpha to one and write only RGB. Source alpha still controls blending
and alpha tests.

| Region | Pixels over 8 before | After | Peak error before | After |
| --- | ---: | ---: | ---: | ---: |
| Reflective trim | 1,096 | 0 | 22 | 7 |
| Animated floor | 1,580 | 0 | 118 | 2 |

The final Vulkan comparisons used the same eight saved OpenGL images.
To reuse a capture, run `python3 reference/difference.py BASE REF.png`
from this directory with BASE pointing at the Vulkan PNG without its
extension. All eight reference logs reported zero stitched LOD cracks.
Those views exercise shared LOD selection. Midpoint insertion is covered
by a synthetic pair of grids with different tessellation.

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

## Scene calls and model comparisons

Use `mapscene.Game` with a mounted file system and a pixel-sized config.
Obtain the table from `mapscene.calls`. Begin the level, register assets,
optionally load a BSP and end the level. Attach `&game.scene` before
creating Vulkan targets. Each display frame starts with
`mapscene.begin_frame`, accepts one or more scene and HUD submissions and
ends with `render.game_frame`. Release the renderer before
`mapscene.shutdown`. Registration can continue between frames. New
pictures and pipelines are appended before drawing. Failed model, skin,
font and implicit image lookups are cached until the next level.

The game path keeps 1,023 entities, 32 lights, 600 polygons and 3,000
polygon vertices per scene. The frame has 256 view or HUD spans and
reserves 262,144 extra vertices and 524,288 extra indices beyond world
geometry. An overflow increments `scene.dropped` and prints one warning
per level. Batches are stably sorted by shader sort inside each view.
Weapon depth occupies the first 30 percent of the depth range. Fog uses
the current model frame sphere or polygon bounds. Inline geometry uses
the entity axes for lighting and the world coordinates for fog.

The client supplies blob marks for shadow mode 1. Mode 2 extrudes lit
silhouette edges 512 units into a stencil volume and darkens affected
pixels. Depth-only devices skip stencil shadows. Mode 3 projects onto
the plane supplied by the client using the registered `projectionShadow`
material. A portal or mirror renders one extra
view before the main view. Its exit plane clips the scene and mirrors
reverse the cull modes. As in the original renderer, `r_flares 1` leaves
both flare sources disabled. Use `r_flares 2` for ioquake3 surface flares
on visible map surfaces. Dynamic lights never add flares. The optional
surface flares test submitted
depth-writing triangles on the CPU. They can differ from a depth-buffer
read through holes in alpha-tested textures.

`mapscene.video_frame` copies one RGBA frame into a cinematic slot
and returns a handle for stretched pictures. A matching videoMap uses
that same slot. The 16 slots each accept up to 512 × 512 pixels and cache
up to eight resolutions. The map-only viewer uses the poster frame.

Use `VIEW_CASES=settings` with `views.sh` to compare graphics controls
through the client settings path. A subset such as `VIEW_CASES="shadow3 gamma"`
also captures the matching controls. Each setting must change both pictures.
Among pixels changed in either picture, at most 3% may differ between
renderers by more than 8 in any channel. The gamma check applies a power
of 1/1.6 to each channel of the finished GL1 control, since GL1 with
hardware gamma disabled brightens only textures.

Set VIEW_CASES to `player items menu portal mirror` before running
`views.sh` to submit the same fixed entities through both renderer
interfaces. The player uses interpolated attachment points for the
torso, head and weapon. The menu check draws the background and animated
banner in separate viewports. It excludes input and menu logic. The
portal and mirror use q3dm0. The other three checks use q3dm17.

| Scene | RGB MAE | RGB RMSE | Pixels within 8 | Largest channel error |
| --- | ---: | ---: | ---: | ---: |
| Player and weapon | 0.086 | 0.805 | 99.82% | 84 |
| Items | 0.123 | 1.004 | 99.67% | 93 |
| Menu | 0.070 | 0.334 | 100.00% | 10 |
| Portal | 0.300 | 0.650 | 99.94% | 45 |
| Mirror | 0.576 | 2.238 | 98.99% | 92 |

All five checks ran with validation and no missing images. The rounded
menu percentage includes a small number of errors above eight. Larger
differences remain at the gold armor outline and the pillars in the mirror.

### Runtime checks

Run `bash tools/map-viewer/runtime.sh` with Q3_ROOT set and Vulkan
validation layers installed. This submits a world frame, registers the
player, skin and weapon after the GPU has rendered that frame, then draws
three more frames. A test image in slot 15 changes from red to green and
then to blue at twice the width. The script checks the final pixel,
requires shadow batches on q3dm1 in both modes and a fogged weapon batch
on q3dm7, and rejects validation errors, leaks and dropped draws.
These are Vulkan checks without an OpenGL image oracle.

All three runtime checks passed under validation. The stencil and
projection checks submitted five and six shadow batches respectively.
The fog view submitted a fog pass for the weapon. No draws were dropped.

## Whole demo frames

On Linux, set REF, IOQ_BIN and Q3_ROOT as for the fixed views. Use a
Vulkan device with graphics timestamps, the validation layer, a GL
compatibility context with timer queries, SDL2 and GL headers, and Pillow.
From the repository root run

```sh
mkdir -p tools/map-viewer/build
odin build tools/map-viewer/frames -o:speed -out:tools/map-viewer/build/frames
bash tools/map-viewer/frames.sh
```

The script makes a private home for each of q3dm1, q3dm17 and ojfc-16,
records turning, firing and moving in ioquake3, then plays that recording
with timedemo. The proxy forwards the game’s renderer calls to renderergl1.
It saves each frame containing a world view through EndFrame, including
additional views, weapon, effects, icons and HUD. A clipped quad with the default shader flushes the final
HUD batch before AVI readback. Without this switch the GL capture left
out the last text, including the score or pickup name. Both sides draw 960 × 600 with picmip 1, no hardware gamma
and separate lightmap passes. Compare the printed GL and Vulkan device
names before interpreting the timings. A software GL fallback invalidates
a comparison with hardware Vulkan.

The replay uses the recorded view definitions, scene submissions and 2D
commands, resolving handles by registration name. It tests rendering
independently of client prediction and VM execution. The call stream is
a local, native-ABI test fixture. Use only streams produced here. This
path covers ordinary single-view matches without cinematic uploads or
renderer restarts. No demo, stream or image belongs in the repository.

The first replay enables validation. Frame 5 and every tenth frame
thereafter produce an RGB pair and an absolute difference image. The
comparison covers every pixel with no cropping or brightness adjustment.
The second replay disables validation and image copies. A timing pair
requires the same frame index, after five warm-up frames, excluding
captures and frames with asset registrations. CPU is the submitting
thread's clock. On GL it sums time inside forwarded draw calls and frame
boundaries. On Vulkan it includes decoding the in-memory commands, scene
assembly, submission and completion. GPU is GL_TIME_ELAPSED around the
GL backend at EndFrame or top-to-bottom Vulkan timestamps around the
render pass. These intervals include stalls and can overlap CPU work.
Elapsed time includes waiting for completion on each frame. It excludes
game simulation, recording I/O, PNG encoding and timing query retrieval.
GL also performs the offscreen swap. These are serialized frame costs.

The output directory is printed and saved in
`tools/map-viewer/build/last-frames`. Set REPLAY to that directory to
repeat the Vulkan passes against the saved reference. MAPS selects a
space-separated subset. Set DEMO_DIR to the earlier output directory
to run both renderers from those same demo files in a new directory.
For a CPU-only check, set CAPTURE_ONLY=1 and run
`tools/map-viewer/build/frames "$Q3_ROOT" "$out/q3dm1" inspect` with
`out` set to the printed directory.

### Diagnosing the frame differences

The original proxy missed the last GL text batch. All image comparisons
below use the corrected capture. The same demo files can have slightly
different frame counts across new recordings. Each pair uses the exact
same renderer calls from one playback.

* The score background and lagometer sample the built-in `*white` image.
  Treating it as a filename sampled the fallback grid at the UV origin.
  Green was 160 instead of 255 and the blue channel missed by up to 49.
* The status head uses a separate view without a world model. Its ambient
  and directed amounts were correct. The light direction comes from the
  map's sun even in this view. The previous fixed direction changed the
  light across the face and helmet.
* In frame 35, forcing both renderers to linear sampling at base level
  reduced the number of pixels exceeding eight on the q3dm1 tower from
  435 to 226. The column texture has non-power-of-two dimensions. GL
  resamples it down to powers of two before picmip. Vulkan now uses
  the same four samples and truncation.
* On q3dm17 the base-level check left 3,500 of the original 3,520 trim
  errors. At pixel (110,167), two faces with the same material and
  depth have different UVs. Restoring BSP order alone left 3,542
  errors. The triangles in faces 296 and 693 coincide exactly, with
  distinct lightmaps 4 and 3. Grouping all atlas tiles into one batch
  applied both lightmaps followed by both texture multiplications. At
  (110,167) that gave RGB (4,3,3) against (14,13,11). Each lightmap
  now retains its own batch, so each texture multiplies its own lightmap.
* The GL logs and Vulkan loader both counted zero midpoint insertions
  on these three maps. None of those differences was a curve crack.

Before optimization, a CPU-only replay of 42 q3dm17 frames took 1.414 ms
per frame to prepare the scene. Models used 0.696 ms and world geometry
0.649 ms, including 0.103 ms in visibility and 0.059 ms in light projection.
Sorting used 0.027 ms. The renderer now checks the combined bounds of
both animation frames before transforming vertices and fills contiguous
ranges of vertex and index buffers. A separate experiment caching more
Vulkan commands showed no clear gain and was reverted.

### Corrected capture baseline

These figures precede the HUD, model and geometry fixes above. Each
row uses 34 paired frames and four 960 × 600 image pairs from one demo.
Validation ran separately without diagnostics. The three timing columns
give medians in milliseconds, GL first and Vulkan second. The last column
is the range across shots of the fraction of pixels with all RGB channels
within eight levels.

| Map | CPU | GPU | Elapsed | Within eight |
| --- | ---: | ---: | ---: | ---: |
| q3dm1 | 1.584 / 1.894 | 2.135 / 2.508 | 3.452 / 3.275 | 99.32–99.53% |
| q3dm17 | 1.353 / 2.050 | 0.769 / 0.876 | 2.508 / 2.832 | 98.67–99.45% |
| ojfc-16 | 1.978 / 2.266 | 1.447 / 1.455 | 3.568 / 3.205 | 99.28–99.52% |

### CPU image regression

Set `INSPECT_ONLY=1` when running `frames.sh` to replay the client calls,
load every registered source, apply power-of-two resampling and picmip,
and generate all levels without Vulkan. Set `REPLAY` to an existing
capture for a fully CPU-only run. This exercises the same working slice
through resampling and reduction, including the change of row stride.
The regression run covered 307 pictures and 2,171 levels on q3dm1,
278 and 1,917 on q3dm17, and 172 and 1,103 on ojfc-16.

### Final whole-frame comparison

Both renderers used the same graphics device. Each replay contained 42
world frames, with 34 paired timings and four full-frame captures.
Validation reported no errors, dropped draws or missing registrations.
The table gives median milliseconds with GL first and Vulkan second.

| Map | CPU | GPU | Elapsed | Mean elapsed |
| --- | ---: | ---: | ---: | ---: |
| q3dm1 | 1.455 / 1.527 | 2.042 / 2.427 | 3.171 / 2.980 | 3.204 / 3.001 |
| q3dm17 | 1.371 / 1.439 | 0.765 / 0.850 | 2.590 / 2.063 | 2.690 / 2.251 |
| ojfc-16 | 1.705 / 2.191 | 1.374 / 1.594 | 3.248 / 3.221 | 3.687 / 3.652 |

Elapsed time fell on both stock maps. Treat the 0.027 ms median margin
on ojfc-16 as a tie at this sample size. The separate CPU and GPU
intervals were higher for Vulkan on all three maps. The timing scopes
overlap and the two backends have different submission and swap costs.
This comparison measures serialized rendering, with no claim about
interactive throughput or the cost of running the game code.

The four counts below are pixels with any absolute channel difference
above eight in frames 5, 15, 25 and 35. MAE is the range of frame mean
absolute RGB errors in 8-bit levels.

| Map | 5 | 15 | 25 | 35 | MAE |
| --- | ---: | ---: | ---: | ---: | ---: |
| q3dm1 | 11 | 11 | 24 | 207 | 0.175–0.338 |
| q3dm17 | 7 | 3 | 4 | 108 | 0.032–0.097 |
| ojfc-16 | 18 | 13 | 19 | 28 | 0.005–0.045 |

Across all 12 frames, 453 of 6,912,000 pixels exceeded eight. The
following checks use half-open bounds in frame 35.

* The q3dm1 column at x 410–470, y 180–315 now has a maximum error of
  three. The q3dm17 trim at x 0–455, y 150–252 dropped from 3,542
  pixels above eight to 40. The sample at (110,167) now matches exactly.
* The lagometer green matches exactly in the sampled bars. The blue
  background sample differs by at most two. The head rectangle at
  x 425–520, y 525–600 has two pixels above eight on q3dm1, none on
  q3dm17 and one on ojfc-16. The red beam region on ojfc-16 at x
  268–455, y 227–288 has four pixels above eight.
* The largest single difference is 180 at (179,582) on the rotating
  ammunition icon in frame 25 of all three demos. GL shows yellow there
  and Vulkan shows the surrounding metal. The two pixels to either side
  agree within one level. Other remnants include the helmet silhouette,
  distant beams and textured edges. Their distribution is consistent
  with triangle coverage, depth and texture sampling differences.
  The exact cause of every isolated pixel has not been established.

### Fullscreen quality comparison

Use the existing Release build of ioquake3 made with CMake and Unix
Makefiles. Set `REF` to the matching source tree and `IOQ_BIN` to its
`build/Release` directory. From the repository root run

```sh
sh tools/map-viewer/build.sh
VIEW_CASES=quality bash tools/map-viewer/views.sh "$Q3_ROOT"
```

Use `VIEW_CASES=menu-best`, `max` or `max-aniso` to isolate one profile.
Set e.g. `VIEW_JOBS="sky lit"` to run a subset. Each profile uses
1920×1080, full texture resolution, no compression, trilinear filtering,
lightmaps, dynamic lights, detail textures and sky. The menu profile
uses curve error 4, LOD bias 0 and a fixed shadow mark. Max uses error
1, bias −2, high quality mipmaps, flares and stencil shadows. Its lit
view repeats with projected shadows. Max-aniso requests the device
limit on each backend as a separate ioquake3 comparison.

The offscreen GL1 module is relinked in temporary storage. It enables
fullscreen and hardware gamma for the original color mapping calculations.
The AVI readback applies the resulting table once. The harness checks
that 64 maps to 128 at gamma 1 with one overbright bit. No display ramp
is installed. The viewer submits the same controls through client setup
and logs unimplemented controls. It does no brightness compensation.
All views run after a comparison
failure. See `tools/map-viewer/build/last-views` for the output folder.

Only the 1920×1080 lava camera uses a different limit. Require 96.5%
of pixels within eight levels per RGB channel and mean absolute error
at most 1.4. The other views still require 98.5% and 1.0. The lava
camera measured 97.11% and 1.217 on menu-best, 96.93% and 1.319 on
max before the mip filter change.

The surface fills much of the screen with a 128×128 JPEG using 4:2:0
chroma. GL1's bundled JPEG 9f uses a 16×16 inverse transform for chroma.
Odin interpolates subsampled rows. On the source lavahell image, JPEG
9f and libjpeg-turbo agreed on every Y value, but the mean absolute Cb
and Cr differences were 2.61 and 2.51. The largest RGB differences from
Odin were 28, 11 and 43 for JPEG 9f and 3, 2 and 3 for libjpeg-turbo.
