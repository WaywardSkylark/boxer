# Engine benchmarks

Use a clean stock installation, with no extra configs or mods in the game folder.
Follow the normal build prerequisites, including SDL3 on PATH on Windows.
Also install Python 3.10 or newer, Git and, on Linux, Sway with access to a
Vulkan GPU. Close unrelated workloads and keep power and cooling conditions
constant. On Windows leave the foreground game alone. Linux starts a private
1600 × 900 headless Wayland display on the GPU for each graphical launch.
Each process gets a temporary home under build/bench and dummy sound output.

Run from the checkout with GAME pointing to the parent of baseq3.

```sh
tools/bench/run.sh GAME --out build/baseline
```

```powershell
tools/bench/run.ps1 GAME --out build/baseline
```

One command builds both speed binaries, runs five independent launches per
fixed workload and one ordinary-clock launch per map. Allow several minutes
for the suite. Each measured process has a 59 second timeout. Use
`--build-only` first and then `--no-build --case fixed-q3dm8 --repeats 1`
to schedule a single process. Other choices include `wall-q3dm8`,
`fixed-q3dm17`, `fixed-q3tourney6` and `server-0`, `server-8`, `server-16`,
`server-24`. The default destination is build/bench/results. Use fresh
directories to keep unrelated series apart.

## Compare two checkouts

Build the old checkout first with `--build-only`. In the new checkout run

```sh
tools/bench/run.sh GAME --against ../old/build/bench --out build/pair
tools/bench/run.sh compare build/pair/old build/pair/new
```

The same arguments work with run.ps1. Keep the two build directories
separate. The runner checks executable hashes against the build manifests.
Each JSON file describes one process. Compare requires at least five
alternating old/new pairs per fixed case on the same system with matching
workloads, driver and result checksums. It exits unsuccessfully if a fixed
case cannot be compared. Wall-clock scenes are always excluded.

For each phase the figures are the median of launch medians and the median
of launch p99s (nearest rank within each process). Changes are relative to
old, so negative means less time. Only the whole frame or server tick gets a
speed verdict. Compare the medians of the launch medians. The absolute
percentage change must exceed the larger of 3% and the old build's spread
in these same pairs (slowest old launch median divided by fastest, minus
one, as a percentage). For example, a 27% dedicated server spread makes
a 20% change inconclusive. A zero median due to timer resolution also
prevents a verdict. This rule of thumb gives no confidence interval. Phase medians need
not sum to the median interval. Peak working set in MiB and load time in ms
are single observations per process. They depend strongly on cache state.

## Workloads and boundaries

* Scenes use 1600 × 900, original lighting, full texture resolution, filtered
  mips, subdivision 1, LOD bias −2, no frame cap or vsync. The ordered eight
  skill-4 bots and console settings are in each file. The local player gives
  no input. Seed 0 is the game's startup seed. After 120 active frames,
  measure 2,400 frames. Fixed scenes advance 10 ms per frame and continue
  600 frames for 30 one-second samples of outgoing sequenced loopback bytes
  to the one player, including fragments and game headers, excluding UDP/IP.
  Ordinary-clock scenes use elapsed milliseconds. Their bot decisions,
  checksums and frame mix depend on machine speed. Use them for context only.
* Events includes both event passes. Server includes the local server step.
  Client game excludes time inside the renderer callbacks. Picture includes
  those callbacks and scene assembly. Submit includes CPU encoding, Vulkan
  submission and present. Wait covers frame acquisition and synchronization.
  Neither is a GPU timestamp. Other includes client networking, audio and
  recorder bookkeeping. Clock reads add some cost. Use the same recorder
  in both builds. Scene load runs from before display creation to first
  active frame. The checksum covers active player positions and scores and
  scene batch and index counts, including the fixed traffic tail. It is a
  workload check, not an image comparison.
* Dedicated q3dm17 uses seed 1234, 24 slots and no client or socket. Load
  covers engine initialization through map startup. Add eight skill-4 bots
  at a time with 30 ticks between batches, then warm up 40 more ticks.
  Check status and active bot counts. Each of 30 observations averages
  process CPU over 20 ticks of 50 ms game time. The reported p99 is the
  worst block average. Windows process time can be coarse for empty servers.
  The checksum covers level times, bot positions and scores per block.

Run parser and decision tests with `python3 -B tools/bench/test_bench.py`.
No game files are needed for these tests.
