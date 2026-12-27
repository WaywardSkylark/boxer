# Boxer at a glance

Boxer is an Odin game engine for Linux x86-64 and Windows x64. It uses
SDL3 and Vulkan 1.2. See [building](building.md) and [notices](../NOTICE.md).

## Running a map

[Standalone play](standalone.md) uses Boxer's menu and test packages.
A map can load in one piece or in 128 m cells around the player. A room
can supply an object list beside its map. Blast Hall has boxes, a tool
to hold and throw them, and rockets that can also launch the player.
Movement on foot includes circle jumps and strafe jumps.

In maps with moving objects, physics advances in fixed steps of 1/60 s
with four substeps. F5 saves a moment and F9 returns to it. A moment
lasts until the map closes. Returning can fail if nearby cells have
unloaded.

## Two ways to test walking

- The [rides](machines.md) in `src/walker` use joints, motors, ground
  contact and stored energy. `src/own` handles riding, gauges and the
  camera. `src/machine_sound` supplies sounds from motion.
- The [body reader](bodies.md) in `src/bodies` builds a body from a
  JSON5 plan. The human, spider and dog are in `assets/bodies`.
  From the project root, the built [track tool](../tools/track/README.md)
  accepts `build/track try assets/bodies/dog.json5 speed=1`. It checks
  standing and walking on level ground and reports weak parts.

## Original game support

With the original data, Boxer runs Quake III Arena and Team Arena,
including their game modules, bots and network protocols 68 and 71.
The virtual machine translates modules to x86-64 when loading them.
Set `vm_game`, `vm_cgame` or `vm_ui` to `1` to use the interpreter for
that module. See [scope](scope.md), [reference](reference.md) and
[verification](verification.md) for coverage and known differences.

## Source guide

| Folders under `src` | Responsibility |
|---|---|
| `core`, `console`, `files` | Errors, memory, commands, settings, packages and downloads |
| `client`, `shell`, `play` | Window, input, menus and game sessions |
| `world`, `things` | Maps, collision, crates, barrels and lifts |
| `render`, `sound`, `video` | Models, materials, lighting, audio and RoQ movies |
| `vm`, `server`, `bots`, `protocol`, `net` | Game modules, hosting, bots, messages and connections |
| `lib` | Shared [libraries](layers.md) pinned by commit in `lib/VERSION` |

`assets` holds menu and map sources. `tools` holds generators, tests,
measurements and comparisons with ioquake3.
