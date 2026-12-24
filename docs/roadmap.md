# iOdinquake3 | Engine roadmap

**Revised plan · 24 December 2026 · Work has not started**

Write the ioquake3 engine in Odin and run Quake III Arena on it, unmodified. This is a project of its own. Our games come later, and each one starts from its own copy of the finished engine.

**Done means:** Quake III plays on the Odin engine, alone against bots and online with normal ioquake3 players and servers. None of the engine's own C code is left.

Checked against ioquake3 commit `2d3151f65e23f5959020ba030d68db546b6729f5` (15 December 2026). Line counts are from that commit and are rounded.

## Decisions

| Subject | Decision |
|---|---|
| Starting point | A new Odin program from the first day. ioquake3 stays beside it, unchanged, as the reference to compare with |
| Game code | Quake III's own compiled game files (QVM) run as they are. Movement, weapons, menus and bot behaviour are not ported |
| Renderer | Vulkan 1.2 from the first picture. No OpenGL in our engine |
| Borrowed C code | Only the bot library, until stage 7 |
| Outside libraries | May stay in C. In practice only the window library should be needed |
| File types | Read in Odin, for Quake III now and for our own games later |
| Compatibility | Quake III's maps, models, settings, recordings and network protocol (71) stay exactly as they are |
| Systems | Linux x86-64 and Windows x64, both tested from stage 2 |
| Licence | GPL-2.0-or-later. Ported files keep the original copyright notice |

**Why start in Odin.** The other way is to keep the C program and swap pieces inside it. The central code (files, settings, commands, memory, errors) shares so much state that every swap needs an adapter, which is then thrown away. A separate program avoids that, and the original stays playable for comparing.

**What it costs.** Our engine can't be played on until stage 4, so stages 2 and 3 depend on their comparisons.

**Why Vulkan 1.2.** It is what both test computers support today: the Linux one has 1.3 features, the Windows one has 1.2 with its present driver. Newer features may be used where they are found, never required. Vulkan checks our code with its validation layers, which OpenGL has no equal to. ioquake3 keeps drawing with OpenGL, in its own program, and is what we compare pictures with.

### File types in Quake III

| Type | How it is read |
|---|---|
| pk3 archives | Odin's core library unpacks them; the search order is ours to write |
| jpg, tga, png | Odin's core library |
| wav | Small reader of our own |
| bsp maps, md3 models | Written here. OdinRay already has a tested Odin md3 reader to start from |
| qvm game files, roq videos, aas bot maps | Written in stages 3, 6 and 7 |

Decoding a jpg can differ by a shade between libraries, so picture comparisons need a small tolerance.

### Left out of the first version

Team Arena, voice chat, OpenGL, Ogg and Opus sound, video recording, HTTP downloads, macOS and browsers. Quake III needs none of them. Any of them can be added later.

## Stages

| Stage | Result | C code it covers | Proof |
|---|---|---|---|
| 1. Reference | ioquake3 built, with recorded data to compare with | none | The same recording gives the same results twice |
| 2. Foundations | Files, settings, commands, network messages | 37,000 lines, with stages 3 and 4 | Same output as C, byte for byte |
| 3. World and game files | Maps, collision, QVM runner | in the line above | Same results on all of Quake III's maps |
| 4. **Server** | A server that people can play on | in the line above | Normal ioquake3 players finish a match on it |
| 5. **Vulkan renderer** | Quake III's maps, models and effects drawn by Odin | 31,000 lines | Pictures match ioquake3's from fixed views |
| 6. **Client** | Quake III is playable | 27,000 lines | A full match on our server and on an ioquake3 server |
| 7. Bots | Single player works | 36,000 lines | A full match against bots; no engine C code left |

**Stages 4 and 5 run side by side.** The renderer needs only the files from stage 2 and the maps from 3.1, so it does not wait for the server.

Each stage is a point where we can stop, look and decide. Dates come after stage 2, from how long the work really took.

### Stage 1 | Reference

- **1.1 Build.** Build the unmodified client and server on both systems. Write down the commit, compilers, options and commands. *Pass:* a clean checkout builds again from the notes alone.
- **1.2 Recordings.** Record our own test games with ioquake3: walking, jumping, stairs, water, teleporters, every weapon, and a long match. Quake III's own demos are protocol 48, which ioquake3 doesn't play. *Pass:* they play back on the reference.
- **1.3 Comparison tool.** Small C programs that call ioquake3's own code and write out what it answers, for messages, traces and game files. *Pass:* two runs give identical output, and a changed value is reported as a difference.

### Stage 2 | Foundations

- **2.1 Errors and memory.** Decide these first; everything depends on them (see Risks).
- **2.2 Settings and commands.** Including the archive file, latched and protected settings.
- **2.3 Files.** Search order, pure-server checksums, writing only to the home folder. *Pass:* same file chosen and same checksums as C, for the whole game.
- **2.4 Messages.** Bit packing, Huffman coding, the changes between two states, packet splitting. *Pass:* same bytes in both directions, and damaged packets are refused.

### Stage 3 | World and game files

- **3.1 Maps.** Load every part, including curved surfaces. Refuse damaged files without a crash.
- **3.2 Collision.** Boxes, capsules, points and curved surfaces. *Pass:* exactly the same results as C for at least 100,000 recorded and random traces on each map.
- **3.3 QVM runner.** A plain interpreter first. *Pass:* the game file starts, runs frames and gives the same calls and answers as in C.

### Stage 4 | Server

- **4.1 Server loop.** Joining, leaving, map changes, votes, restarts, and what each player can see.
- **4.2 Game calls.** Everything the game file asks of the engine. Bots may use the borrowed library or be off.
- **4.3 Play test.** Normal ioquake3 clients, with the default pure setting on. Repeat with delayed and lost packets, using ioquake3's own test settings. *Pass:* a whole match, a map change and a reconnect.

### Stage 5 | Vulkan renderer

- **5.1 Start.** Window, device, memory, frames, resizing, and starting again after the graphics device is lost. *Pass:* a clean run with the validation layers on, on both systems.
- **5.2 World.** A map viewer: surfaces, lightmaps, curves, sky, and what is visible from where. The first thing to look at.
- **5.3 Shader scripts.** Every stage type Quake III uses, and fog. Quake's blend settings become a limited set of Vulkan pipelines, made while the map loads and not during play.
- **5.4 Models, effects, text and menus.** Including shadows, marks, portals and mirrors.
- **5.5 Comparison.** The same views from ioquake3 and from ours, brightness included, and frame times on the same recording. *Pass:* differences are explained, no validation errors, and no slower than ioquake3 on the same computer.

### Stage 6 | Client

- **6.1 Connection and recordings.** Join servers, play and record demos. *Pass:* the stage 1 recordings play to the end.
- **6.2 Input and console.**
- **6.3 The game's drawing calls.** Connect the client game file and the menus to the renderer.
- **6.4 Sound and videos.** Effects, music and roq videos.
- **6.5 Play test.** Our client on an ioquake3 server, ioquake3's client on ours, and both on ours.

### Stage 7 | Bots

- **7.1 Bot library.** Finding paths, goals, weapons and chat, from Quake III's own aas files.
- **7.2 Single player.** Every tier, start to finish.
- **7.3 Close-out.** Remove the last borrowed code. Clean builds on both systems, notices, and a list of what is left out.

## After the engine | Our games

- Each game gets its own copy of the engine, from a numbered engine version, in its own project.
- Changes a game needs stay in that game. Faults found there are fixed in the engine first, then taken over.
- New file types, tools and looks are written in Odin, per game. Newer Vulkan features, such as modern lighting, belong here, so that Quake III keeps its look. Movement in Odin belongs here too, because in Quake III it is part of the game code.
- A game may replace the QVM files with Odin code. Quake III itself keeps using the QVM files.
- **Licence:** a released game must share the source of its engine and of any game code made from Quake's. Our own art, maps, music and sounds stay ours. No Quake III data may be included.

## Risks

| Risk | What we do |
|---|---|
| C jumps straight out of deep code on an error (`longjmp`); Odin has no equal | Decide in 2.1. The QVM runner stops at a flag, and the engine returns errors the ordinary way |
| Vulkan needs far more set-up code than OpenGL before anything shows | A map viewer first, on its own, long before the client needs it |
| Graphics drivers differ, above all on Windows | Test on both systems from 5.1, with the validation layers on |
| OpenGL and Vulkan round and blend slightly differently | Compare pictures with a small, written-down tolerance, and look at them |
| Tiny rounding differences move players differently from the C version | Same precision and order as C, exact comparisons, no loosened tests |
| The plain QVM interpreter may be too slow | Measure in stage 4. Port the compiler for x86-64 only if needed |
| Damaged or hostile files and packets | Check every size and position before use, in every reader |

## Working rules

1. **One owner for each task and file.** Shared definitions change only through the lead.
2. **Compare before replacing.** Nothing takes over until it matches the reference. A failing case is kept as a test.
3. **Never change expected results to make a test pass.** If the reference was wrong, that is a separate change with its reason.
4. **Say what was run.** Passed, failed, blocked and not run are four different things.
5. **No Quake III data in the project,** and no results that contain it. Tests make their own small files; checks against the real game run only where it is installed.
6. **Keep the project public-ready.** Facts about the program only. Who does what stays on the task board.

## To start

Begin with 1.1. When it passes, 1.2, 1.3 and 2.1 can run side by side. 2.2 to 2.4 follow once 2.1 is decided.
