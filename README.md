# Boxer

Boxer 0.1.0 is a fork of iOdinquake3 in early development. It plays
Quake III Arena and Team Arena using the original game files. The engine
is written in Odin with a Vulkan renderer and supports single player,
bots, network games and dedicated servers.

**You need your own copy of Quake III Arena, updated to 1.32**
(`pak0.pk3` to `pak8.pk3` in `baseq3`). Team Arena also needs its
`missionpack` folder. No game data is included.

## Play

1. [Build Boxer](docs/building.md) or unpack a Boxer package for your system.
2. Copy the program and its runtime libraries into the Quake III Arena
   folder that contains `baseq3`. Your game files are not changed.
3. Start `boxer.exe` on Windows or `./boxer` on Linux.

The first start asks for your CD key, as the original does.
Boxer starts with a separate [settings folder](docs/playing.md).
To leave the game folder alone, unpack anywhere and start the program with
`+set fs_basepath "/path/to/Quake 3 Arena"`.

You need a 64-bit x86 system and a graphics driver with Vulkan 1.2. Linux
also needs glibc 2.34 or newer and SDL3 from your distribution (the package
is usually called `sdl3`, `SDL3` or `libsdl3-0`). Voice chat on Linux
needs the Opus library too (`libopus.so.0`). The Windows package includes
both. On Windows a console window stays open beside the game.

For a controller, open the console with the `~` key and enter `padsetup`.

## Good to know

- It joins protocol 68 and 71 servers and plays their demos.
- [Voice chat](docs/playing.md#voice-chat) works with ioquake3 players. By
  default the microphone is open only while you hold your voice key.
- [Package downloads](docs/playing.md#package-downloads) are off by default.
- Some mods run, but only Quake III Arena and Team Arena are supported.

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
