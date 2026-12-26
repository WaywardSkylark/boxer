# Objects of a large world, timed

Runs `src/things` without a window: 100 made-up cells of 128 m with 100 objects each, posts, lifts and heaps of crates.
A player goes round at 30 m/s and pushes what is in the way, and heaps near them are nudged until the wanted number of
bodies is awake.

```sh
mkdir -p build
odin build tools/things -o:speed -out:build/things
build/things          # 50 bodies awake
build/things 100
```

It takes about 10 seconds and prints middle, 99th percentile and worst in milliseconds, and a checksum of all objects at the end. The
checksum is the same on Linux and Windows. The 99th percentile only means something on a computer that does nothing else.

| | Goal, 99th percentile |
|---|---:|
| A step, 50 awake | 2.5 ms |
| A step, everything at rest | 0.6 ms |
| A cell in or out | 1.0 ms |

- Awake bodies are what costs, not objects.
- `Def.room` asks for the memory of all objects at the start, about 0.1 s for 10,000. Without it a cell takes 2 to 3 ms whenever
  a list has to grow.
- Lifts in cells that aren't near move four times a second, unless a loose thing is on them.
- **Limit:** a crate on a lift whose cell goes away while it moves is kept where it was, and falls when the cell is near
  again. The lift is elsewhere by then. It needs a part that says "carried by".
