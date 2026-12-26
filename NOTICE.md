# Source and library notices

Boxer is a fork of iOdinquake3, based on ioquake3 and Quake III Arena.
Boxer is distributed under the [GNU General Public License, version
2 or any later version](LICENSE), without warranty. The Odin adaptations
are modified versions of the corresponding engine routines. Identifiers
and source paths below refer to the [pinned reference](docs/reference.md).

## Quake III Arena and ioquake3

Copyright (C) 1999-2005 Id Software, Inc. Changes to the reference by
the ioquake3 contributors. GPL-2.0-or-later. This notice covers the
adapted portions of the following packages, including their data layouts,
tables and corresponding reference fixtures.

| Project path | Reference code |
| --- | --- |
| src/core, src/console | qcommon/common.c, cmd.c, cvar.c, q_shared.c |
| src/files | qcommon/files.c and file formats in qfiles.h |
| src/net, src/protocol | qcommon/net_ip.c, net_chan.c, msg.c, huffman.c, shared state and packet layouts |
| src/world | qcommon/cm_*.c and BSP file layouts |
| src/own/move | id Software, Quake III Arena game/bg_pmove.c and game/bg_slidemove.c |
| src/vm | qcommon/vm.c and vm_interpreted.c |
| src/server | server/sv_*.c and game module imports |
| src/client, src/shell, src/play | client/cl_*.c, client input and console code, SDL event handling and game module imports |
| src/bots | botlib/l_*, be_aas_*, be_ai_*, be_ea and associated file layouts |
| src/render | renderercommon and renderergl1 model, shader, surface, visibility, lighting and draw routines |
| src/sound, src/video | client/snd_* and cl_cin.c |
| tools | Comparison drivers, including excerpts compiled from the separate reference at test time |

Additional notices for the package checksum and WAV routines are in
[src/files/checksum.odin](src/files/checksum.odin) and
[src/sound/wav.odin](src/sound/wav.odin). The Vulkan shaders and their
compiled SPIR-V files in src/render/shaders use the project licence.

The reference checkout, the Quake III Arena game modules and all game
assets remain separate. The project licence covers the engine and tools.

## Other software

- The compiler supplies the Odin runtime, core packages and bindings.
  The [toolchain notices](docs/notices/odin.txt) include the Odin and
  component notices from the build described in [docs/building.md](docs/building.md). See also
  the [compiler runtime licence](docs/notices/compiler-rt.txt).
- SDL3 is linked dynamically. Its [zlib notice](docs/notices/SDL3.txt)
  accompanies the bindings. The Windows package includes SDL3.dll. The client loads the system Vulkan loader at
  runtime through Odin's Vulkan bindings. The declarations are generated
  from Khronos Vulkan-Headers. No driver, SDK or loader ships here.
- Ogg Vorbis sound uses stb_vorbis by Sean Barrett and contributors, which
  is in the public domain. The program contains the decoder from the
  compiler distribution. No source or library file of it ships here.
- Voice chat loads the Opus codec at runtime, under its
  [BSD licence](docs/notices/opus.txt). The Windows package includes
  opus.dll, built from the Opus 1.5.2 source in the pinned reference. On Linux
  the system's library is used and none ships here.
- The separate reference build and any tools installed to run comparisons
  retain their own notices. No reference executable is shipped here.
