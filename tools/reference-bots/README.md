# Bot script comparison

From the repository root on Linux, with the installed game directory in
`Q3_ROOT` and the ioquake3 checkout in `reference` (or set `REF`), run

```sh
sh tools/reference-bots/check.sh "$Q3_ROOT"
odin test src/bots -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:build/bots/test
```

The C driver links the original script reader and precompiler with memory,
diagnostic and file callbacks. Use only trusted stock paks with this driver.
The Python runner visits baseq3 paks in load order. Each new .c or .h under
botfiles is read twice, raw and preprocessed, with includes resolved against
that revision of the filesystem. It also checks the final overlay if the last
patch did not replace every file. The two .scc metadata files are excluded.
Input travels over pipes and comparison records stay in memory.

Each record has type, subtype, unsigned integer value, float bits and hex
token bytes, including quotes. Both streams mark end of input or error.
The comparison uses cmp and excludes diagnostic wording and source positions.
The installed set gave 845,747 matching records across 362 versions, including
426,607 for the 191 active files. The standalone reads of fw_items.c and
fw_weap.c lack definitions normally supplied by the including file. The active
bots/cadaver_i.c also reaches an undefined name in fw_items.c. The same
token prefixes and error markers are required from both readers.

## Using the package

A Library owns variables and global definitions. Set its host and read
callback, returning text borrowed until the next callback. Paths are relative
to botfiles. Use shutdown when finished. Load into a zero-initialized Source
with load, check its boolean result before consuming tokens, and call destroy
when finished. Reloading replaces the old token storage. On failure, problem,
file and line give the diagnostic. Only the test harness inspects partial
tokens on failure. Structure descriptors use byte offsets and sizes supplied
by the engine. Discard the destination on a failed read.

The reader limits each input to 4 MiB, total retained text to 16 MiB,
include depth to 32 and files per load to 256. The token work limit is
300,000 per load, including replacements. Macro expansion, conditionals and
expression recursion have depth limits of 64. Invalid input can be rejected
earlier than in C, including recursive includes, overflowing numbers,
unterminated comments and missing conditional terminators. Synthetic tests
exercise invalid inputs only in Odin.

## Area awareness system

Run `sh tools/reference-bots/aas.sh "$Q3_ROOT" 512` on Linux. The final
argument sets the number of segments per map. The harness reads the active
baseq3 AAS and BSP pairs in memory. The port computes the checksum from the
actual BSP with the files package. The upstream driver receives the expected
checksum as its server variable and uses the original file, sample, entity
and BSP readers. Only use trusted stock archives with the upstream driver.

The text comparison includes BSP class names and origins, moving entities
over 32 frames with gaps in updates, all area centers with presence and
ground face, and deterministic pairs of centers. Each pair tests an area
box query, up to 64 crossed areas with entry points, and a standing or
crouching trace with its end face. Float fields are printed as unsigned
bit patterns. No extracted maps or comparison streams are saved.

Call load_aas with a Library, AAS bytes, the BSP checksum, BSP entity text
and the entity capacity. An empty error string means success. The package
owns its copy and preserves the old map on failure. Node 1 is the root,
zero means solid and negative children identify areas. A shared leaf is
valid. A repeated internal node, a path past 125 internal nodes, or an
unreachable internal node fails validation. The parser accepts plain v4
and encoded v5 headers. The stock files use v5. Unit tests construct both
layouts and exercise truncated and damaged files without invoking C.

Use start_frame before the frame's update_entity calls. A missed update
clears the valid bit immediately and removes the links at the following
frame boundary. Passing nil removes an entity immediately. Import callbacks
take the library's host pointer. A nonnegative pass number enables dynamic
collisions in trace_client. A negative pass number traces the area tree alone.
Model bounds and actual entity collision are supplied by the server. The
synthetic tests use callbacks and require no server process.

The installed set includes an orphan q3ctf5.aas. The driver uses the BSP
for q3ctf4 only after checking that the two AAS files are byte-for-byte
identical. There are 36 AAS entries for 35 distinct BSPs. test_bigbox.bsp
has no AAS. Every installed AAS has precomputed reachabilities and clusters.
The default run compares 106,850 area centers and 18,432 segments.

One deliberate correction is in the portal case of reach_index. The C
reader replaces the negative portal reference with a positive cluster
number, then uses its negative as a portal subscript. The port reads both
the front cluster and the local number from the original portal. This
case is covered by the synthetic test and excluded from C comparisons.

## Travel and prediction

Run `COMPARE_ROUTES=1 sh tools/reference-bots/aas.sh "$Q3_ROOT" 1024`.
The reference builds its routing tables in memory from the original C
routines. It does not read or write a route cache. Starts and goals come
from areas with outgoing reachabilities. The comparison alternates default
travel flags and permission for bridges and rocket jumps. It compares time,
first reachability, limited route predictions and alternative portal goals.
Client motion runs eight simulated frames with varying commands, stop events
and time steps. Both sides use the same synthetic water boundary below Z -96
and trace the installed AAS geometry without dynamic obstacles.

The port keeps reverse links in C traversal order and calculates travel
within each area on demand. Changing the enabled state of an area invalidates
the tables. Per-map caches hold at most 1,024 tables and 2,097,152 costs.
Out-of-range travel totals are discarded to avoid wrapping into shorter
routes. Search work is bounded even for cyclic input. No stock AAS requires
generation of reachabilities, cluster building or an optimization pass.

## Bot decisions

Run `sh tools/reference-bots/ai.sh "$Q3_ROOT"` on Linux. The active pak
overlay goes to both drivers on stdin. The comparison uses the C character,
weight, weapon, chat, movement and elementary action routines. It checks
the following records with cmp.

- Character values at skills 1 through 5, including float bits
- Deterministic and sampled scores for eight inventories per weight program,
  with weapon selection after each inventory
- Five initial chat categories per file with four attempts each, alternating
  synonym contexts, plus eight reply inputs and the next random draws
- Direction components, action flags, result flags and speed for 64 starts
  across eight travel types in empty space. For jump pads the C driver
  follows the original BotTravel_JumpPad normalization before the obstacle
  check and move. The pinned ioquake3 version omits this step.

The installed overlay gave 34,625 matching lines. The two readers reject
bots/cadaver_t.c at a missing separator. This diagnostic is expected. The
comparison skips scoring bots/cadaver_i.c because preprocessing stops at
the undefined FS_ARMOR. The script comparison still checks its token prefix.
Duplicate weight names must remain in file order even though lookup returns
only the first definition.

Use a single Library for a server. Set ai.command for console actions and
optionally ai.rng.draw to share a random stream with the host. Otherwise
seed selects a private generator matching glibc on Linux or the Microsoft
runtime on Windows. Load the item, weapon and dialog tables before allocating
bot states. After loading a map call init_items with the game type. Each
frame call start_frame, update the entities, then call update_items.
Use allocate, lookup and release with the relevant pool in ai. Handles are
one-based and independent across pools. A Match borrows the input string.
Copy the variables before releasing the input. shutdown frees retained state.

The unit tests use synthetic scripts and geometry for malformed input, item
selection, goal avoidance, routing decisions, map replacement and state
lifetimes. The isolated movement comparison does not exercise moving brush
models, grapple timing or combat. The dedicated match below exercises the
game syscall adapter in combat.

## Dedicated server

The server game module handles `addbot`. Run a map first, then enter
`addbot sarge 4`, `status` and `kick allbots` at the server console.
Bots use local slots and game snapshots. They consume reliable server
commands directly and do not send network packets. Loading a map requires
a matching AAS file to enable navigation. Set `bot_enable` to 0 before
loading the map to disable bots.

The comparison uses a Linux Release reference build made with CMake and
Unix Makefiles in `build/`, including the ioq3ded object files. From the
repository root with the installed game directory in Q3_ROOT, run

```sh
mkdir -p build/bots
odin build tools/reference-bots/match -thread-count:2 -o:speed -out:build/bots/match
python3 tools/reference-bots/match.py "$Q3_ROOT" q3dm1
python3 tools/reference-bots/match.py "$Q3_ROOT" q3dm17
python3 tools/reference-bots/program.py "$Q3_ROOT" build/iodinquake3
```

The match driver uses the dedicated server's normal command buffer, game
VM, map and simulation. Each run loads the selected map (default q3dm1) and adds Sarge, Visor, Major
and Grunt in order at skill 4. Both engines get game seed 1234 and bot
library seed 1. Each advances 6,000 frames of 50 ms. The reference driver
recompiles two server translation units in memory to set GAME_INIT's seed
and run the frame loop without waiting for a wall clock. It links a separate
executable in build/bots, leaves the reference checkout and ioq3ded intact
and uses a temporary home directory with networking disabled.

The q3dm1 comparison uses the unchanged io bot library. For q3dm17,
match.py passes `--id-steering` to ded.py to recompile one extra unit,
botlib/be_ai_move.c, with three statements from the original game.
The unchanged io driver first differed at frame 221. Normalizing the
jump-pad and airborne barrier directions before checking for obstructions
moved the first difference to frame 1923. Breaking on the first matching
pad exit during airborne recovery restored agreement for all 6,000 frames.
Run `python3 tools/reference-bots/ded.py "$Q3_ROOT" q3dm17` without the
flag to inspect the original io inputs.

The driver compares 24,000 commands and samples scores, positions,
movement and attacks at one-minute intervals. It fails on the first
differing command or sample. Both engines must keep all four bots active for the
whole match and report movement and attacks from each bot.

After q3dm1 the Odin driver also checks fast restart, five more minutes
of combat on q3dm17 and reuse of a freed bot slot. The separate q3dm17
comparison starts fresh with the same seeds. A second run on each map
tracks allocations through shutdown and checks that the samples and
commands agree with the timed run.

### First differences found during comparison

At frame 647, Sarge was falling at 120 units/s with the game ground flag
clear. The AAS ten-unit ground probe hit a walkable plane. Skipping that
probe made the port take the airborne path without predicting the jump.
The reference predicted ground contact after eight steps and issued
(89, -89, 127). Checking the probe before air control restores that input.
At q3dm1 frame 2607, repeated punctuation matched an empty reply key.
Skipping that reply changed Sarge's decision to stop and chat.

At q3dm17 frame 528, scaling vertical velocity by a single-precision
0.1 rounded the landing height to exactly 24.25. The reference used
double precision for the multiplication and landed at 24.2500038.
The tiny nonzero direction made the game include pitch in the command.
At frame 5971, Sarge had no airborne route. The reference reset the
status fields and left the game's incoming direction (15, 15, -8)
intact for fallback aiming. Four frames later, the same fallback read
a vertical component left over from another use of the guest stack.
Matching the reference's config-string padding restored the expected zero.

Developer visualization, diagnostic dumps and training file output are
outside the stock match path and remain inactive.

### Four-bot CPU comparison

Measure process CPU time over the 6,000 q3dm1 frames only. For the
reference with bytecode interpretation enabled, run
`python3 tools/reference-bots/ded.py "$Q3_ROOT" --interpreted`.
The default reference build compiled qagame to native code on this run.

| Engine and game VM | CPU ms/frame |
| --- | ---: |
| Odin before interpreter changes, with ground fix | 1.95 |
| Odin after interpreter changes | 1.47 |
| ioq3ded interpreted | 1.28–1.38 |
| ioq3ded compiled | 0.50 |

These are individual runs including command logging. A separate CPU profile
of the two-map driver (`perf record -e cpu-clock:u -F 499`) attributed
79.6% of samples to `vm::call`. The next function accounted for 1.9%.
Each Odin run produced the same log after excluding timing lines, including
all commands, samples, item pickups, deaths and chat. The two reference
modes also agreed with each other.

## Full single-player matches

From the repository root, set `Q3_ROOT` to the installation directory
containing `baseq3`. Run

```sh
mkdir -p build/finish
odin build tools/reference-bots/tiers -thread-count:2 -o:speed -out:build/finish/tiers
sh tools/reference-bots/tiers.sh "$Q3_ROOT"
```

Append arena names to select or repeat maps in order, for example
`q3dm1 q3dm2 q3dm1 q3dm2`. The wrapper creates a fresh home.
The full run keeps one client and local server process alive for the first
two tiers, disconnecting between arenas. It runs the stock game modules
with 50 ms frames, skill 3, placeholder media handles and sound off.
Each `spmap` uses the arena's own opponents and frag limit. The local
player moves forward, turns, jumps and presses attack periodically to fire
and respawn. A stationary player can go a long time without meeting the
opponent on q3dm2.

The check requires intermission with the winning score at or above the
arena limit within 30 minutes of game time. Every expected bot must have
moved on more than ten frames and pressed attack. Either side can win.
For menu progression and saved awards see the separate
[campaign check](../reference-play/README.md#single-player-campaign).

Every 30 seconds of game time and at intermission, `memory` reports arena,
elapsed milliseconds, leading score, live bytes, live allocations and peak
bytes since initialization. The same counters are sampled after disconnect.
`activity` reports cumulative bot movement and attack frames, followed by
permanent bytes in the engine and local server hunks. `settings` gives the
number and logical size of retained shell variables including strings.
`outstanding` counts
live allocations after teardown and must be zero, as must
`bad_frees`. The tracker measures
Odin allocations through the context allocator. It excludes process RSS,
stack space, external libraries and GPU memory.

### Linux x86-64 run on engine revision `d98a3c0`

| Arena | Active bots | Winning score | Game seconds | Live bytes after disconnect |
| --- | ---: | ---: | ---: | ---: |
| q3dm1 | 1 | 10 | 156.95 | 140,817,944 |
| q3dm2 | 1 | 10 | 285.95 | 140,818,074 |
| q3dm3 | 2 | 15 | 418.20 | 140,818,240 |
| q3tourney1 | 1 | 10 | 160.35 | 140,818,245 |
| q3dm4 | 3 | 20 | 349.60 | 140,818,406 |
| q3dm5 | 2 | 15 | 395.45 | 140,818,406 |
| q3dm6 | 5 | 20 | 314.00 | 140,818,739 |
| q3tourney2 | 1 | 10 | 297.70 | 140,818,744 |

All eight games finished in 39 minutes 38.2 seconds of simulated play.
Peak tracked memory was 187,544,787 bytes. Permanent hunk usage stayed at
6,682,080 and 5,367,712 bytes at each sample. Live allocations after
disconnect rose from 1,812 to 1,830 across the arenas, an increase of
800 bytes. Teardown released all tracked allocations.
