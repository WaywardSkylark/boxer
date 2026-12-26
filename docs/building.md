# Build from source

Use a fresh checkout with a matched Odin compiler and library tree.
The Linux build runs with Odin dev-2026-12-nightly revision `709b1cf`.
The compiler needs its normal native linker, the SDL3 bindings and the
Vulkan bindings from its distribution. The client needs a Vulkan 1.2
driver and loader. Both modes link SDL3 and the Vorbis decoder that comes
with Odin. The build scripts put it in the build directory: on Linux they
compile its C source with `cc`, on Windows they copy the library. Odin's own
directory is not written to. The compiled shaders are
checked in. Building the program and running the unit tests require no
game data or ioquake3 checkout.

## Linux x86-64

Install Odin on PATH, the native C development and linker tools, and the
SDL3 development package (including the unversioned `libSDL3.so`).
From the repository root in a shell, run

```sh
odin version
./build.sh
./build.sh test
GAME="/path/to/Quake 3 Arena"
./build/boxer +set fs_basepath "$GAME"
```

## Windows x64

Use the native Windows Odin distribution with the Visual Studio x64
C++ build tools and Windows SDK available to the linker. Keep the x64
`SDL3.lib` import library in Odin's `vendor/sdl3` directory and put the
matching `SDL3.dll` on PATH for the tests and executable. For example, from
a PowerShell prompt in the repository root, using an extracted x64 SDL3
development kit, run

```powershell
odin version
$SDL = 'C:\path\to\SDL3\lib\x64'
$env:Path = "$SDL;$env:Path"
$Bindings = Join-Path (odin root) 'vendor\sdl3'
if (!(Test-Path "$Bindings\SDL3.lib")) { Copy-Item "$SDL\SDL3.lib" $Bindings }
.\build.ps1
.\build.ps1 test
$Game = 'C:\path\to\Quake 3 Arena'
.\build\boxer.exe +set fs_basepath "$Game"
```

Voice chat needs the Opus library when the program runs, not to build it.
On Linux it comes from the system's opus package. On Windows,
`tools\build-opus.ps1` compiles `build\opus.dll` from the source in the
[reference checkout](reference.md#fetch), with the C compiler of the build
tools. `tools\package.ps1` puts it in the package. Two voice tests are
skipped with a warning without it.

Both build scripts optimize for speed by default (`-o:speed`). For a debug
build, run `odin build src -debug -thread-count:2 -out:build/boxer`
after a build script has run once and made the Vorbis decoder. The same goes
for the programs under tools that use the client. On Windows use
`-out:build/boxer.exe`. Both test commands use SDL's dummy audio
driver and two test threads.

## Packaging Boxer

Run `./tools/package.sh` for the Linux archive or
`.\tools\package.ps1 -SDL $SDL` after building Opus on Windows. The scripts
read the version in `src/core/version.odin`. Version 0.1.0 produces
`build/boxer-0.1.0-linux-x86_64.tar.gz` or
`build\boxer-0.1.0-windows-x64.zip`. Neither package includes game data.
