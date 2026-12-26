# Standalone client checks

Run these from the source root after preparing the normal Vorbis object.
Keep all generated files under the ignored build directory.

```sh
mkdir -p build
export TMPDIR="$PWD/build" SDL_AUDIO_DRIVER=dummy
odin build tools/own -thread-count:2 -out:build/own-test
sh tools/own/smoke.sh
sh tools/own/smoke.sh "$INSTALL"
```

The first smoke run uses an empty directory, a broken BSP and a synthetic
collision course. The optional install root has base/boxer-base.pk3 and
base/boxer-testmaps.pk3. The second run also checks each separately and
then both together. It drives the real input callbacks and renderer calls,
tracks memory, and never opens a window.

For PNGs, pass a directory as the fourth argument, and optionally 1080
for 1920 by 1080 instead of 1280 by 720. The Vulkan target is offscreen.

```sh
mkdir -p build/pictures build/test-home
build/own-test "$INSTALL" "$PWD/build/test-home" main "$PWD/build/pictures"
```

## Movement comparison

Use the GPL Quake III Arena source tree with code/game/bg_pmove.c.
The comparison links that file, bg_slidemove.c and q_math.c. No game
module or asset package is needed.

```sh
python3 tools/own/course.py build/course.bsp
sh tools/own/reference/build.sh "$Q3_SOURCE"
LD_LIBRARY_PATH="$PWD/build" build/compare-move build/course.bsp
```

Both runs start at the same point on each of six parallel lanes, consume
the same sequence of 120 commands at 16 ms each, and trace the same BSP
via the same callbacks. Each command compares position and velocity.
The test reports maximum Euclidean errors in world units and units per
second. The fixture isolates movement from collision implementation
differences, rendering, network prediction and server spawn logic.
