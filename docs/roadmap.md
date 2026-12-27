# Design and roadmap

Boxer runs its own maps and machines, and Quake III Arena and Team Arena, on
Linux and Windows. This page explains the main choices and lists what comes next.
[Scope](scope.md) says what is left out.

## Main choices

| Subject | Choice |
| --- | --- |
| Reference | ioquake3 commit `2d3151f65e23f5959020ba030d68db546b6729f5`, kept unchanged beside the engine and [built separately](reference.md) for comparisons |
| Look and feel | The original Quake III 1.32. ioquake3's fixes and support for modern systems stay |
| Game code | Quake III's own compiled game files (QVM) run as they are. Movement, weapons, menus and bot decisions made there are not rewritten |
| Engine code | Odin, including the bot library. Only comparison tools use C |
| Own maps | Cut into cells of 128 m that load and unload around the player. A drive through 2 km at 30 m/s runs without a pause |
| Physics | An own library in fixed steps of 1/60 s with four parts each. The same input gives the same result on Linux and Windows |
| Machines | Forces come only from motors, springs, oil, air and the ground. An energy book keeps account of every store and loss |
| Movement on foot | Quake III's, with its speed gain in the air |
| Renderer | Vulkan 1.2. There is no OpenGL |
| Libraries | SDL3, the system libraries and the Vulkan loader. See the [notices](../NOTICE.md) |
| Compatibility | Quake III's maps, models, settings and network protocols 68 and 71 |
| Systems | Linux x86-64 and Windows x64 |

The game files are translated to x86-64 machine code while they load. Set
`vm_game`, `vm_cgame` or `vm_ui` to `1` to interpret one instead, which is
slower.

## How the source is laid out

| Folder | Contents |
| --- | --- |
| `src/core`, `src/console` | Errors, memory, settings and commands |
| `src/files` | Game folders, PK3 packages, checked downloads and writes to the home folder |
| `src/protocol`, `src/net` | Messages, compression and connections |
| `src/world` | Maps and collision |
| `src/vm` | The translator and interpreter for game files |
| `src/server`, `src/bots` | Server, IPv4 bans, public listing and bot library |
| `src/render` | Vulkan renderer, models and shader scripts |
| `src/sound`, `src/video` | Sound, music and RoQ films |
| `src/client`, `src/shell`, `src/play` | Client, console, menus and the game window |
| `src/own` | Boxer's own maps: menu, walking, cells, riding, saved moments |
| `src/things` | Crates, barrels and lifts in large numbers |
| `src/walker`, `src/machine_sound` | The [walking machines](machines.md) and their sound |
| `src/lib` | Copies of shared libraries: physics, objects, cells and file formats. `VERSION` names their commits |
| `assets` | Sources of the menu and test maps |
| `tools` | Test valley, measurements and comparisons with ioquake3 |

## What comes next

- **Speed.** Every machine is to run at least 13.5 m/s on level ground.
- **A fifth machine**, long and low, on runner blades.
- **Help for the rider**, in parts that can be switched off. It chooses better
  steps and speeds and adds no force of its own.
- **Practice:** the ghost of an earlier ride.
- **Cargo and saving**, up to one complete delivery.
- **Looks:** the machines are plain shapes until they work.
- **Faster drawing.** Static map passes now reuse GPU vertex buffers.
  Animated and deformed geometry still requires work each frame.
- **The remaining picture differences.** A few views differ visibly from
  the reference. See [how it is checked](verification.md).
