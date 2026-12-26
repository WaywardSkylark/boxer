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
- **Light** is a fixed sun in each corner's colour. There is no haze.
- **Trees and posts** are five small models. Up to 600 are objects of their own (`func_static`), the
  rest is part of the ground's model. A fourth argument changes the 600, 0 to 1000.

Cameras: `village` (a street), `road` (looking across at the village), `ridge` (the longest view),
`drive15` and `drive30` (600 pictures at 60 a second, at 15 and 30 m/s), `path` (the road itself).
Each line is a name, a position, pitch and yaw.

## Checking and measuring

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
