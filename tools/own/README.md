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

The first smoke run uses an empty directory, a broken BSP, maps over each limit and a synthetic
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
A seventh lane checks the landing delay before leaving waist-deep water.
The next 20,000 commands use seed 0x3b0c2026. Each set of 100
starts on the next lane. Inputs include mixed 1 to 50 ms intervals,
half and full speed in both directions, jump, crouch, abrupt yaw changes
and the maximum positive and negative pitch. The first unequal position,
velocity, grounded state, crouch, jump latch, water depth, landing timer or water-jump
timer stops the check and prints both results. To replay the random
commands from a real spawn, pass a standalone BSP followed by `--map`. The fixture isolates movement from collision implementation
differences, rendering, network prediction and server spawn logic.

## Obstacle signs

Use the movement course with the red 320-unit gap. Extract its BSP
to a temporary directory and run the check from the repository root.

```sh
odin build tools/own/signs -thread-count:2 -out:build/check-signs
build/check-signs "$COURSE/maps/test_move.bsp"
```

The check uses the collision map to run up each step and slope, enter
the low passage standing and crouched, swim out of the pool and jump
each gap at six frame intervals. The jumps start at full straight-line
speed and leave the platform earlier for shorter gaps. The earlier
256-unit red gap could be crossed at 125 frames per second because the
player can land with only part of the collision box on the far side.
