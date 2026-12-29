# Objects of a large world, timed

Run on a quiet machine with one simulation thread. No game files or window are needed.

```sh
mkdir -p build
odin build tools/things -o:speed -out:build/things
build/things full
build/things drive
build/things memory
```

- `full` (also the default) keeps 100 cells of 128 m loaded. Each contains 45 posts, five lifts and 50 crates. The first 1,800 steps run with the crates asleep. In the next 1,800 a player circles at 30 m/s and nudges nearby heaps to keep about 50 bodies awake. A number in place of `full` changes that target. The picture list uses the game's interpolation and grouping with one model per kind.
- `drive` begins with 256 real cell records. It samples four parallel tracks at one stop per cell with 30 m/s lookahead, using the valley's loading distances. At each stop the synchronous loader catches up and the simulation advances one tick. Each of five rounds ends by unloading all cells. After every entry and exit, every original ID must occur exactly once among the live objects and the saved records. The checksum includes the records in row order.
- `memory` repeats the drive with allocation tracking. Compare live bytes after unloading at the end of rounds one and five. It also checks for leaks on shutdown. Use the untracked run for speed.

Times in milliseconds cover the step, picture list and object entry and exit separately. Parsing the map, building the collision mesh and auditing IDs are outside those timings. The 99th percentile targets are 2.0 ms awake, 0.4 ms at rest, 0.4 ms for the list and 1.0 ms per cell operation.

A single run says little about the 99th percentile on a machine that does anything else: single runs gave 13 to 15 ms where the
fastest of 16 gave 1.65. Every run does the same steps, so compare the fastest time of each step over many runs. The times of the steps
came from a private copy, as `full` prints only the summary of one run. 50 awake, 16 runs, 28 December 2026, milliseconds:

| Processor | middle | 99th percentile | worst |
|---|---:|---:|---:|
| Ryzen 7 PRO 2700U | 1.34 | 1.65 | 1.99 |
| the same, another 16 | 1.33 | 1.68 | 2.34 |
| A10-8700P | 1.84 | 2.22 | 2.49 |

The last is over the target of 2.0. It was accepted as an eighth of a frame.

- `Def.room` asks for the memory of all objects at the start, about 0.1 s for 10,000. Without it a cell takes 2 to 3 ms whenever
  a list has to grow.
- Lifts in cells that aren't near move four times a second, unless a loose thing is on them.
- **Limit:** a crate on a lift whose cell goes away while it moves is kept where it was, and falls when the cell is near
  again. The lift is elsewhere by then. It needs a part that says "carried by".
