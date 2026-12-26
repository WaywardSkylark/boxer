# iOdinquake3

iOdinquake3 is an engine for Quake III Arena, written in Odin with a
Vulkan renderer. It follows ioquake3 and runs the original game files:
single player, bots, network games and dedicated servers.

**You need your own copy of Quake III Arena, updated to 1.32**
(`pak0.pk3` to `pak8.pk3` in `baseq3`). No game data is included.

## Play

1. Download the package for your system from [Releases](../../releases).
2. Copy its files into your Quake III Arena folder, the one which holds
   `baseq3`. Your game files are not changed.
3. Start `iodinquake3.exe` on Windows or `./iodinquake3` on Linux.

The first start asks for your CD key, as the original does.
Settings are kept apart from other Quake III programs. To leave the game
folder alone, unpack anywhere and start the program with
`+set fs_basepath "/path/to/Quake 3 Arena"`.

You need a 64-bit x86 system and a graphics driver with Vulkan 1.2. Linux
also needs glibc 2.34 or newer and SDL3 from your distribution (the package
is usually called `sdl3`, `SDL3` or `libsdl3-0`). The Windows package
includes SDL3. On Windows a console window stays open beside the game.

For a controller, open the console with the `~` key and enter `padsetup`.

## Good to know

- It joins servers which speak protocol 71, such as ioquake3's. Servers for
  the original 1.32 client alone (protocol 68) and their demos don't work.
- It doesn't download maps or mods from servers. Install them first.
- Some mods run, but only the original game is supported.
- The server has no bans, which matters if you want to run a public one.

The full list is in [what is supported and what is left out](docs/scope.md).

## More

- [Starting maps, servers and demos, controls and frame rate](docs/playing.md)
- [Build from source](docs/building.md)
- [How it is checked against ioquake3](docs/verification.md)
- [How it is built and what comes next](docs/roadmap.md)

The engine is licensed under [GPL-2.0-or-later](LICENSE).
See [source and library notices](NOTICE.md).
Quake III Arena is a trademark of id Software. This project is not
affiliated with or endorsed by id Software.
