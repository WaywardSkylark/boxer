# Verifying an engine checkout

Start at the root of a new checkout with the prerequisites in the
[build notes](building.md). No game installation, C engine
source, reference binaries, shader compiler or generated files from a previous
build are required for the steps in this section.

| Platform | Build | Run the 26 unit-test packages |
| --- | --- | --- |
| Linux x86-64 | `./build.sh` | `./build.sh test` |
| Windows x64, PowerShell | `.\build.ps1` | `.\build.ps1 test` |

The machines' tests in `src/walker` are the longest part. They ride each
machine on level ground, slopes and wet ground and fail if it falls.

Each test runs with allocation tracking and a dummy audio driver. On Linux
an additional `odin check src -target:windows_amd64 -thread-count:2` checks
the Windows code paths without linking them.

## Engine dependencies

On Linux, run `./tools/check-engine.sh` with Python 3.9 or newer and
binutils installed. It copies just `src` into a temporary directory,
builds it and checks Odin's dependency report. It rejects source inputs
outside the engine and compiler trees, non-Odin source inputs, unexpected
files in the copy and embedded inputs other than the SPIR-V shaders.
It prints the executable's direct shared libraries for manual review.
An unexpected library name alone will not fail the check. The script
deletes the temporary build on exit.

The entry point is `src/main.odin`. The client and server call the
QVM runner in `src/vm` and the bot code in `src/bots`. The program uses
Odin's core and vendor packages, system libraries, SDL3 and a dynamically
loaded Vulkan implementation. None of the ioquake3 C code is compiled,
linked or loaded by the engine. The game supplies QVM bytecode in PK3
files. The embedded shaders have GLSL sources beside them. To
regenerate them after editing, run `sh src/render/shaders/build.sh` with
`glslc` installed and review the resulting SPIR-V changes.

The direct shared libraries on Linux are `libSDL3.so.0`, `libm.so.6`,
`libc.so.6` and `ld-linux-x86-64.so.2`.

## Historical results for iOdinquake3 1.0

These results describe the upstream release from which Boxer was forked.

- **Unit tests:** 291 tests in 21 packages pass on Linux and Windows.
- **Single player:** all 26 arenas, the eight films and the saved progress
  gave the same results as ioquake3. The test shortened the matches.
- **Network:** a full match between a Linux server and a Windows client.
- **Voice chat:** a Linux and a Windows player on two computers each heard the
  other's recorded sentence in full.
- **Pictures:** 511 fixed views on the 36 stock maps were compared with
  Quake3e's Vulkan renderer at 1920x1080. Of the 475 views which are not
  empty, 439 match it in at least 98.5% of their pixels, counting a pixel
  as equal when no colour channel differs by more than 8 of 255.
- **Speed:** with eight bots at 1600x900 on a Radeon R6 laptop, the median
  frame took 5.1 ms on q3dm17, 5.1 ms on q3dm8 and 7.0 ms on q3tourney6.
  Quake3e took 3.4, 2.0 and 4.7 ms.
- **Damaged input:** `tools/damage` feeds altered maps, packages, demos and
  packets to the engine. This finds faults but can't prove there are none.

Graphics were tested on AMD hardware only.

## Optional comparisons

The separate [reference setup](reference.md) builds ioquake3 for
comparisons. Drivers under `tools` can include upstream C and the
installed game files. These checks have additional requirements.

- [Protocol](../tools/reference-protocol/README.md), [VM](../tools/reference-vm/README.md), [files and collision](../tools/reference-world/README.md)
- [Client and demos](../tools/reference-client/README.md), [server](../tools/reference-server/README.md), [local play and campaign](../tools/reference-play/README.md)
- [Bot decisions and complete matches](../tools/reference-bots/README.md)
- [Rendering](../tools/map-viewer/README.md), [models](../tools/reference-models/README.md), [audio and video](../tools/reference-sound/README.md)

Keep the imported source, installed assets, generated logs and comparison
outputs outside version control. See the [dependency notices](../NOTICE.md).
