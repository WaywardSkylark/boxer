# Test valley

Writes a mountain valley to measure with, as a Quake III map: two slopes with terraces and walls, a
road with switchbacks, a stream, an aqueduct, a village of about 200 houses in five kinds, trees and
posts, and a hill with a mast. The same seed gives the same bytes on Linux and Windows.

```sh
mkdir -p build
odin build tools/valley -o:speed -out:build/valley
build/valley small 7 base     # or medium, large; needs base/maps and base/scripts
```

It writes `maps/valley_small.bsp`, its `.arena` for the menu and `valley_small.cameras`. The pictures
come from `boxer-testmaps.pk3` (tools/make-paks.sh). Start it with `devmap valley_small`. Nothing
that this tool writes belongs in the repository or in the packages.

| Size | Side | Triangles in the longest view | Map file | Blocks | Drawing surfaces |
|---|---:|---:|---:|---:|---:|
| small | 512 m | 70,000 | 6.5 MB | 256 | 590 |
| medium | 1,024 m | 269,000 | 28.5 MB | 1,024 | 2,659 |
| large | 2,048 m | 999,000 | 113.8 MB | 4,096 | 10,572 |

- 32 units are 1 m. The ground is a grid of 4 m cells in every size, so only the extent grows.
- **Blocks of 32 m** have one drawing surface for each material, with tight bounds.
- **There is no visibility data.** The whole map is one cluster; only the view's edges leave
  blocks out. A fast picture here owes nothing to precomputed visibility.
- **Collision:** one block for each 4 m cell. Its two ground triangles always form a ridge, so
  together they are the top of one convex block, and you stand on exactly what you see.
- **Light** comes from the colours baked into the vertices. For a sky and haze that follow the
  same sun, append `--dusk 0` for day, `--dusk 1` for dusk or a fraction to mix the two.
  For example, `build/valley large 7 base cells --dusk 0.5` sets `"boxerDusk" "0.500000"`
  in the base map's worldspawn. Without the key, lighting and sky stay as authored.
- **Trees and posts** are five small models. Up to 600 are objects of their own (`func_static`), the
  rest is part of the ground's model. A fourth argument changes the 600, 0 to 1000.

Cameras: `village` (a street), `road` (looking across at the village), `ridge` (the longest view),
`drive15` and `drive30` (600 pictures at 60 a second, at 15 and 30 m/s), `path` (the road itself).
Each line is a name, a position, pitch and yaw.

## In cells

`build/valley small 7 base cells` writes the same valley cut into cells of 128 m, for loading while you move:

| File in maps/ | Holds |
|---|---|
| `valley_small_cells.bsp` | the sky, the water you see, the walls around everything, the start |
| `valley_small_cells.list` | the size of a cell, then for each cell its place, file size and counts |
| `valley_small_cells/X_Y.bsp` | one cell, in the valley's own positions |
| `valley_small_cells/far.bsp` | the whole valley from afar, one leaf for each cell, in the order of the list |

- **A cell's first model** has one surface for each material and all collision, water too. A block that touches
  several cells is in each of them whole.
- **Skirts** hang down at a cell's four sides, deep enough to close the gap to the far ground.
- **The second model** is the ground alone, **the third** the neighbours' ground triangles that share an edge with it, for
  physics. Nothing refers to them.
- **From afar** the ground is a grid of 16 m, houses are boxes with a roof, trees three or six triangles. Posts are left out.
- All trees and posts are built in. A cell's file is at most 1.5 MB, the largest one of the large valley 1 MB.

`devmap valley_small_cells` starts a walk. Cells up to 512 m around the player are loaded on a thread of their own and go again
beyond 640 m, within 128 MB (src/own/valley.odin). When the ground nearer than 32 m isn't there yet, the player's
time stands still. One cell alone opens like any map. A cell with curves, areas or over 128 surfaces is refused.

A cell is drawn as its coarse piece from `far.bsp` until the real one is on the graphics card, then both change places
in the same picture (src/own/valley_draw.odin). The base map must name every material the cells use: opaque, one stage,
no animation. Colours come from the vertices, a lightmap in a cell is ignored.

**Things:** every 32 m along the road two crates and a barrel lie beside it, or in every sixth place a lift goes up and down.
They are in the entity text of their cell (src/things/text.odin says how) and settle on the ground when it loads. You can
push them, stand on them and ride the lift. Their models are written to `models/things/NAME.md3`; a kind without one stays
invisible (src/own/things_draw.odin). For physics the ground, the walls of houses, posts, lamps, the aqueduct and the mast
and the roofs are solid: the second model of a cell. A roof is the walk's own block, flat below, from its eaves up. Trunks are
entries in the text (`cedar`, `broad_tree`, `fruit_tree`), boxes as large as what stops the walk; src/things hangs them on
the ground's body, all copies share one shape, and they are no objects. Leaves and chimneys stop neither the player nor things.
Where two pieces of the aqueduct's deck meet, the hidden faces between them are left out: a machine's foot stumbled on them.
The counts `ground` (the whole
second model), `rim` and `things` at the end of a line of the list say how much memory they need. A list without them has no things.

## In areas

`build/valley large 7 base areas` writes the same cells for a world of any size: `valley_large_areas`. 8 x 8 cells are one
package, and nothing is read of an area that is far away.

| File in maps/ | Holds |
|---|---|
| `NAME.list` | `cells 2`, the size of a cell, the first cell and how many along a side, `step`, then what one cell takes at most; then for each area its place, counted from 0, and the counts of its far ground |
| `NAME/X_Y.pk3` | `list`, the lines of its cells as above; `far.bsp`, one leaf for each cell; `X_Y.bsp` for each cell. Its cells count from 0 to 7 |

Areas come within 3 km and go beyond 3.5 km, on a loading thread of their own (src/own/areas.odin). On the graphics card an area's
far ground is one piece with 64 parts that can hide alone. The first cell has to be a multiple of 8, the side at most
1,024 cells. The packages have to lie beside the map as files of their own. A list of kind 1 holds all its far ground all the time
and ends at 64 x 64 cells.

A game can also have the files made on the way, from something smaller. It gives a `Maker` (src/own/maker.odin) in `Game.maker`; a package
then has a member `part`, in whatever form the game likes, and may lack cells and `far.bsp`. The part is opened once for each area and kept
as long as it. `list` and the map's list stay as they are, and a file made with another size or other counts is refused.

Positions in a cell count from the corner of its cell, those in `far.bsp` from the corner of its area, except for things in the
text of a cell, which count from the world's middle. So a cell far out is as exact as one in the middle. In memory all positions
count from a centre, the corner of one cell. With `step` above 0 the centre moves by whole cells to the player once they are more
than so many cells from it; then the base map goes along, so it may only hold what is the same everywhere, such as the sky, and
there can be no things. A game has to say that it goes along, see `moved` in src/play/game.odin. The size of a cell must be a
power of two.

## Copies

What stands in a world many times, such as lamps, signs and trees, needs no corners in the cells. The base map's entity text names the
models, 32 at most, and how far off each is still drawn, in units. A cell's text says where they stand in it, 512 at most
(src/own/copies.odin):

```
{ "classname" "copies" "model" "models/street/lamp.md3" "reach" "12800" }
{ "classname" "copy" "of" "0" "origin" "100 200 16" "angle" "90" }
```

`of` counts the models from 0, `angle` turns around the upright axis, and places count from where the cell's file does. A model has one
frame and plain materials, and `NAME_1.md3` beside it is drawn from further off. Each model is one drawing for each material, however often
it stands there. Copies are only for the eye, and they go along when the centre moves.

## A wide world

`build/valley wide 352 base` writes `wide_352`: 352 x 352 cells, 45 km across, flat, with two roads and four blocks in each cell and
one crossing of two decks in the middle. Areas that look the same are one file under many names (hard links), so it takes 4 MB. Copy it
with `cp -a` or `tar`, which keep them. Its centre moves, 8 cells at most from the player.

```sh
build/valley-measure ROOT HOME wide_352 stress   # start, then 30 seconds at 90 m/s from the edge: times, waits, memory
build/valley-measure ROOT HOME wide_352 twins    # 16 pictures each in two places 32 km apart: the same in every dot
```

`stress` takes a wide world of any size (and a number of seconds after the word, for a longer drive), and follows the `path` points of its `.cameras` file, two or more. It fails after a wait, a place without ground, a cell shown as none or both of its pieces, over
16.7 ms for 99 of 100 pictures, 128 MB of cells in memory or 256 MB on the graphics card.

## Checking and measuring

```sh
build/valley-measure ROOT HOME valley_large_cells drive       # 40 seconds; drive-all is the whole road
build/valley-measure ROOT HOME valley_large_cells drive-cold  # Linux: files read from the disk, not from memory
build/valley-measure ROOT HOME valley_large_cells drive-draw  # also draws, without a window; or drive-draw-cold
build/valley-measure ROOT HOME valley_large_cells cull        # needs a graphics card, no window
build/valley-measure ROOT HOME valley_large_cells cost        # times and card memory at 40 places; cost-all leaves nothing out
build/valley-measure ROOT HOME valley_large_cells things FOLDER # pictures of a crate, of it pushed, and of a lift
```

`drive` moves along the road at 30 m/s in real time, without a window. It fails if the ground was missing
once, if cells took over 2 ms of the main thread (99th percentile), or if memory grew after five times there and back.
`cull` looks round at 200 places and draws each picture with and without leaving out what lies outside the view. Both must be
the same in every dot. It prints how many pieces were tested and drawn.
With drawing, `drive` also fails if a cell was ever shown as none or both of its pieces.
It also prints how long reading one file took, and fails if a thing got lost.

`build/valley-rest base small` (from tools/valley/rest) loads all cells, lets every thing settle for 20 seconds, compares its height
with the ground of the walk, and pushes each one. It also asks at every upright face whether things stop where the walk stops, and
throws crates at 300 of them, at up to 600 trees, and at up to 600 places of roofs: down on both slopes and up under the eaves.
It fails if a thing got lost, if a crate was inside something for one step, or under 95% could be pushed.

`build/valley-same base small` (from tools/valley/same) compares the valley in one map, written with 0 objects, with its
cells: every triangle, and every step of a walk along the road and of 1,500 jumps over borders and corners of cells.

`sh tools/valley/check.sh` writes everything twice and compares it, then loads each size, compares
every ground triangle with the collision under it and walks the whole road.

```sh
odin build tools/valley/measure -o:speed -out:build/valley-measure
build/valley-measure ROOT HOME valley_small gpu              # ROOT holds base/, HOME is any empty folder
build/valley-measure ROOT HOME valley_small pictures FOLDER
```

`measure` runs the program's own loading, walk and drawing without a window at 1600 x 900. tools/bench
can't be used here: it needs a match with bots, and a walk has no server. `cpu` instead of `gpu` leaves
the graphics processor out. *Walk* is one 16 ms step of the player, *Picture* builds the picture's
triangles, *Submit* hands them over, *Gpu* draws them. Without a window these follow one another;
in a window the last can overlap the next picture.

### Resident terrain

Use `build/valley-measure ROOT HOME valley_small cells FOLDER` with an existing output
folder. The offscreen test cancels a partial upload, swaps visible cells 50 times,
checks that the page count stays level and that removed slots retire, and saves
a stepped border with two skirts from low and high viewpoints. On a floating-point
depth buffer, two plates 1/8 unit apart at 65,000 units must stay in the right order.
Enable the Vulkan validation layer for this run when it is installed.

Terrain callers use `src/render/cells.odin` on the main thread between frames.

1. Register each opaque single-pass material with `ms.register_material(game, path, -3, true)`
   before finishing the level. Supply final world positions, UVs and vertex colours.
   Indices address the whole cell. A part's first and count are in indices. Include
   skirts in the geometry on both sides of a detail boundary. Animated water and
   deformations stay in the base scene.
2. After map attachment call `render.add_cell(renderer, mesh)`. Keep all mesh slices
   valid and immutable until `cell_ready` or removal. The renderer copies at most
   2 MiB per submitted frame across all cells. To lower that, set
   `renderer.level.cells.budget` in bytes, at least four, rounded down to a word.
   The default is restored by zero.
3. Added cells start hidden. Keep a coarse piece resident at its real height.
   Once the detailed piece is ready, call `show_cell` for both pieces before the
   next frame to swap them. A failed show leaves the selection unchanged.
4. `remove_cell` invalidates a handle immediately, even during upload. Source
   data can then be released. Device space is reused after the last submission
   fence and empty pages are retained until level teardown.

A level can hold 4,096 slots and 256 MiB of device pages including pending
retirements. Pages are at least 8 MiB and a cell needs one contiguous range.
Each cell has at most 64 parts. `.No_Room` means a limit or fragmentation kept
the cell out. Keep the coarse piece visible and retry after eviction. `.Invalid`
means the mesh or material cannot be used. Handles expire at level teardown.
The original BSP and entity limits still apply per base map. Streamed geometry
does not consume the map's vertex or entity slots.

Standalone maps use reversed depth, clearing to zero and comparing nearer values
as greater. Floating-point depth keeps precision at long distances. Fixed-point
depth on older hardware has coarser spacing at the far end. A map with no PVS
can also keep its opaque triangle indices resident. Curves, remaps, animation,
projected lights and debug geometry retain the existing paths when needed.

### Rigid copies

The test needs a generated valley_large and its cameras, a new test home
and the ordinary standalone packages. Run in the repository root.
The generator refuses to replace existing models.

```sh
mkdir -p "$TEST_HOME/base/models" build/entities build/copies
odin build tools/valley/fixtures -thread-count:2 -out:build/fixtures
build/fixtures "$TEST_HOME/base/models"
odin build tools/valley/measure -thread-count:2 -o:speed -out:build/valley-measure
for mode in entities copies; do
    build/valley-measure "$ROOT" "$TEST_HOME" valley_large "$mode" "build/$mode"
done
for pair in 1 2 3 4 5; do
    for mode in entities copies; do
        build/valley-measure "$ROOT" "$TEST_HOME" valley_large "$mode"
    done
done
```

With an output folder the tool renders 384 copies around the village
from three cameras. Without it the same eight two-surface models occupy
a fixed 100 by 100 grid across the valley. Each has a simpler _1 file.
The control raises the test scene's entity and batch capacities to fit the
list. Production limits and ordinary Quake III submissions are unchanged.
The comparison includes terrain and towers, ten warm-up frames followed
by 60 synchronized offscreen frames per camera. Check for zero drops and
matching visibility and triangle checksums before comparing launch medians.
The checksum counts triangles and visible objects. Also compare the pictures
to catch differences in transforms, lighting and depth.

For a standalone scene, register each model and call
`mapscene.prepare_copies(game, handle)` before end_level. Use single-frame
MD3 files or triangle-only inline models with opaque, static, single-pass
materials. The detail files use the same projected-size selection as entities.
Materials and geometry stay fixed through level teardown.

After begin_frame and clear_scene, before each main render_scene, call
`mapscene.draw_copies(game, places, groups)` once. Places are world-space
`physics.Place` values with unit quaternions (identity is 1). Groups are
`mapscene.Copies{model, first, count}`, in strictly increasing handle order.
The zero-based ranges must partition places without gaps. Empty groups are valid and keep the current first index.
Both slices stay valid and unchanged through render_scene. Positions and
turns may change every picture. Allow at most 65,536 submitted places per
picture, including previous views' visible copies. Both calls return false
on rejection and report the reason once per model and error.

Copies draw once per visible model, detail and material. The main view
receives diffuse lighting where requested. Mirrors, portals, per-copy fog,
projected light passes, shadows, skins, material remaps and animation are
outside this path. Use ordinary entities for those features.

## Proving ground

Generate the 144 m square yard with Boxer assets only. The generator uses the
same meshes, cell list, BSP writer and object models as the valley. Run
`tools/make-paks.sh` first if the two Boxer packages are missing.

```sh
mkdir -p build/yard/base build/yard/home build/yard/pictures
cp base/boxer-base.pk3 base/boxer-testmaps.pk3 build/yard/base/
odin build tools/valley -o:speed -out:build/valley
odin build tools/valley/rest -o:speed -out:build/valley-rest
odin build tools/valley/measure -o:speed -out:build/valley-measure
build/valley yard build/yard/base
build/valley-rest build/yard/base yard
build/valley-measure "$PWD/build/yard" "$PWD/build/yard/home" yard pictures "$PWD/build/yard/pictures"
build/boxer +set fs_basepath "$PWD/build/yard" +devmap yard
```

The player starts on the strip. For repeatable trials, each row of
`base/maps/yard.starts` gives `name x y z pitch yaw`. The position is on
the ground in world units (32 per metre). Angles are degrees. Add the
standing height of the body's origin before placing it. For photographs
`yard.cameras` gives eye positions, including a view from below the bridge.

| Start | Course |
|---|---|
| strip | 12 m wide with 48 m each of hard ground, gravel and wet earth |
| terraces | 12 m ramps rising 2, 4 and 7 m, each with a 5 m landing and 14 steps down |
| turn | 6 m lanes around a 3 m inside radius, then eight 25 cm steps up |
| rocks | Staggered footholds and four separate 2 m deep gaps, 1 to 4 m wide |
| cargo | 12 m pad, two rails 25 cm apart vertically, loading shelves at 0.5 and 1.5 m |
| bridge | 4 m break, 8 m drop, 2.5 m maintenance ledge 2 m below the deck, beam 5 m above, 10 m ramp |

Each 48 m cell has a single physics mesh. Its first solid surface
(model 1) names the grip for that entire cell, including its verges.
`textures/ground/gravel` gives 0.25 and `textures/ground/wet_earth` gives
0.17. All other names give 0.8. The soles of the machines are rubber (1.5): 1.1 on hard ground, 0.6 on gravel and 0.5 on wet earth. The visible surface in model 0 shares its
vertices and indices. Physics uses the square root of the product of
the two contacting coefficients. Player movement is unchanged.

The generator checks every directed edge for exactly one opposite edge
and writes the neighbouring triangles into the rim. The small meshes
double as far pieces. The rest check sweeps a standing 2.6 × 1.5 × 3 m
box at each start, walks the approaches, compares stopping distances at
6 m/s and checks thrown crates against the walk brushes at 60 Hz.
Then the two-legged machine (src/walker) walks the strip at 2 m/s with a stop on
each ground, and rounds the turn at 1 and 1.5 m/s. It fails if the machine falls
or leaves the lane. The word `contacts` after `yard` prints every touch of a foot
with ground that isn't level.

## Rides

`rides` sends the machine through the large valley by itself, without a display, and says where and why it falls. Run it before
a change of its walk is merged. The yard's trials (trial/) are flat and measure one thing at a time; this is the ground people play on.

```sh
odin build tools/valley -out:build/valley && build/valley large 7 base cells
odin build tools/valley/rides -o:speed -out:build/rides
build/rides base/maps/valley_large_cells short threads=4    # 40 rides on 4 threads, a quarter of a minute
build/rides base/maps/valley_large_cells full threads=4     # 200, about a minute
```

- **Places:** 25 each of streets, the road, meadows, slopes, edges, forest, gravel and wet earth, in rides/places.txt. The ground
  alone decided, so two versions of the machine get the same ones. When the valley changes, write them anew with
  `build/rides base/maps/valley_large_cells find > tools/valley/rides/places.txt` (minutes).
- **A way** is up to 90 m long and free of walls, trees and crates. It has no edge over 25 cm. Slopes are 6 to 17 degrees at their
  steepest place, five sorts, everything else is flatter. Gravel and wet earth are the valley's ground with their friction.
- **A ride** lasts 40 seconds, or until the end of its way, at full stick, so it runs; `stick=0.6` is the most that walks. It
  steers as the game does. A third stops three times for 5 seconds, a third goes round
  bends of 10 m at three quarters of that (in streets and on the road from side to side), a third walks.
- **It fell** when the game would say so. The time, place and tilt are those of the last moment when it leaned less than 14 degrees.
  `Against` and the two steps mean: within the second before. `Stuck` is 8 seconds of full stick without a metre of the way.
- **Single ways:** `build/rides base/maps/valley_large_cells 101,112` makes these alone, the same as in the whole list. `trace` prints
  20 lines a second. To look for causes `air` keeps the tank full and `grip=2` replaces the ground's friction.
- **Another machine** gets a line in `machines` (`main.odin`) and rides with `design=NAME`, on the same ways and with the same limits.
- **Too steep** is a way beyond 10 degrees on hard ground, 8 up or 6 down on gravel or 6 on wet earth, what the machine is built
  for. These count apart.
- Each ride has a world of its own. The number of threads changes nothing, and Linux and Windows give the same.
