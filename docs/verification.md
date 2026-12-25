# Verifying an engine checkout

Start at the root of a new checkout with the prerequisites in the
[build notes](../README.md#build-and-play). No game installation, C engine
source, reference binaries, shader compiler or generated files from a previous
build are required for the steps in this section.

| Platform | Build | Run the 19 unit-test packages |
| --- | --- | --- |
| Linux x86-64 | `./build.sh` | `./build.sh test` |
| Windows x64, PowerShell | `.\build.ps1` | `.\build.ps1 test` |

Each test runs with allocation tracking and a dummy audio driver. On Linux
an additional `odin check src -target:windows_amd64 -thread-count:2` checks
the Windows code paths. Linking and running the Windows build still need
a native test.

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
interpreter in `src/vm` and the bot code in `src/bots`. The program uses
Odin's core and vendor packages, system libraries, SDL3 and a dynamically
loaded Vulkan implementation. None of the ioquake3 C code is compiled,
linked or loaded by the engine. The game supplies QVM bytecode in PK3
files. The four embedded shaders have GLSL sources beside them. To
regenerate them after editing, run `sh src/render/shaders/build.sh` with
`glslc` installed and review the resulting SPIR-V changes.

A clean optimized Linux x86-64 build at `cb5993f` passed 140 tests in 19 packages.
The isolated build reported 179 engine and 490 toolchain Odin files,
plus four shaders. The direct shared dependencies were `libSDL3.so.0`,
`libm.so.6`, `libc.so.6` and `ld-linux-x86-64.so.2`. Counts and system
library names can vary with the revision and toolchain.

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
