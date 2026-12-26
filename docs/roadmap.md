# Design and roadmap

Version 0.9 plays Quake III Arena from start to finish on Linux and
Windows. This page explains the main choices and lists what comes next.
[Scope](scope.md) says what is left out.

## Main choices

| Subject | Choice |
| --- | --- |
| Reference | ioquake3 commit `2d3151f65e23f5959020ba030d68db546b6729f5`, kept unchanged beside the engine and [built separately](reference.md) for comparisons |
| Look and feel | The original Quake III 1.32. ioquake3's fixes and support for modern systems stay |
| Game code | Quake III's own compiled game files (QVM) run as they are. Movement, weapons, menus and bot decisions made there are not rewritten |
| Engine code | Odin, including the bot library. Only comparison tools use C |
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
| `tools` | Comparisons with ioquake3 |

## What comes next

- **Faster drawing.** The map is prepared again for every frame. Keeping it
  on the graphics card would remove most of that work.
- **The remaining picture differences.** A few views differ visibly from
  the reference. See [how it is checked](verification.md).
- **Smoother frames on q3dm8.** One frame of about 30 ms showed up in each
  measured run.
