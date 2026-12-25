# iOdinquake3

iOdinquake3 is an Odin engine for Quake III Arena. The same executable
runs the Vulkan client, a local game with bots, or a dedicated UDP server.
The original UI, client game and server game run from their QVM files,
translated to x86-64 code as they load. The engine includes its own bot library.

You need a separate Quake III Arena installation with
`baseq3/pak0.pk3` through `pak8.pk3`. Set the base path to the **parent**
of `baseq3`. Game data and game modules are not included.

## Build and play

Use a fresh checkout with a matched Odin compiler and library tree.
The Linux build runs with Odin dev-2026-12-nightly revision `709b1cf`.
The compiler needs its normal native linker, the SDL3 bindings and the
Vulkan bindings from its distribution. The client needs a Vulkan 1.2
driver and loader. Both modes link SDL3. The four compiled shaders are
checked in. Building the program and running the unit tests require no
game data or ioquake3 checkout.

### Linux x86-64

Install Odin on PATH, the native C development and linker tools, and the
SDL3 development package (including the unversioned `libSDL3.so`).
From the repository root in a shell, run

```sh
odin version
./build.sh
./build.sh test
GAME="/path/to/Quake 3 Arena"
./build/iodinquake3 +set fs_basepath "$GAME"
```

### Windows x64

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
.\build\iodinquake3.exe +set fs_basepath "$Game"
```

Both build scripts optimize for speed by default (`-o:speed`). For a debug
build, run `odin build src -debug -thread-count:2 -out:build/iodinquake3`
after creating the build directory. On Windows use
`-out:build/iodinquake3.exe`. Both test commands use SDL's dummy audio
driver and two test threads.

## Running a game

Launch without a map to open the menu. Append any of these arguments
after the base path.

| Action | Arguments |
| --- | --- |
| Start a single-player arena | `+spmap q3dm1` |
| Host a local match with a bot | `+map q3dm1 +addbot sarge 4` |
| Join a protocol 71 server | `+connect 127.0.0.1:27960` |
| Start a dedicated server | `+set dedicated 1 +set net_port 27960 +map q3dm1` |
| Play a recorded demo | `+demo walk` |

The dedicated example listens on loopback (127.0.0.1). Only the same
machine can connect. To accept other players, select a listening interface
with [net_ip](tools/reference-server/README.md). Dedicated startup reads
`default.cfg`, `q3config.cfg` and `autoexec.cfg` in order, then reapplies
command-line settings. `+safe` or `+cvar_restart` skips `q3config.cfg`.
Set `+set fs_homepath` to a writable profile directory to load its configs
and allow home writes such as `baseq3/games.log`. Without it, the server
reads the installation and disables home writes.

The client stores settings in `~/.local/share/iodinquake3` on Linux and
`%APPDATA%\iodinquake3` on Windows. Use `+set fs_homepath` with a separate
writable directory to isolate a profile or give a dedicated server a home.
In the console, `record walk` and `stoprecord` create a protocol 71 demo.
Use `status` and `kick allbots` on the server.

Enter `padsetup` in the game console to enable a controller and analog sticks.
It fills only empty pad bindings. The left stick moves and the right stick
looks. RT fires, LT zooms, A jumps, B crouches, X uses an item, and the
shoulders cycle weapons. Back shows scores and Start toggles the menu.
It adjusts default forward and side sensitivity for full stick travel,
keeps custom values and saves the setup in your profile.

### Frame pacing

A fresh profile defaults to `r_swapInterval 0` (vsync off). A saved value
overrides the default. In the game console, enter `r_swapInterval 1` to
enable vsync or `r_swapInterval 0` to disable it. The change takes effect
without a restart. `com_maxfps` limits the frame rate separately. With
vsync on, a higher cap can still leave presentation limited by the display
refresh rate. See [recording frame times](tools/render-check/README.md#recording-client-frame-times).

## Verification and scope

- [Supported features and omissions](docs/scope.md)
- [Engine source and dependency check](docs/verification.md)
- [Client, controls and interactive checks](tools/reference-play/README.md)
- [Server checks](tools/reference-server/README.md) and [bot matches](tools/reference-bots/README.md)
- [Optional C reference build](docs/reference.md) and [engineering roadmap](docs/roadmap.md)

The engine is licensed under [GPL-2.0-or-later](LICENSE).
See [source and library notices](NOTICE.md).
