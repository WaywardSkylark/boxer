# Boxer

Boxer 0.1.0 is a game engine in early development, written in Odin with a
Vulkan renderer. It is a fork of iOdinquake3 and does two things.

- **It runs its own maps.** Large maps load around you while you move, with
  crates, lifts and four [walking machines](docs/machines.md) you can ride. Their
  legs, motors, engine and oil run on a physics library. In
  [Blast Hall](docs/playing.md#blast-hall) you fire rockets, grab and throw
  things, and lead a walking human, dog or spider. No Quake III files are
  needed.
- **It plays Quake III Arena and Team Arena** with your original game files:
  single player, bots, network games and dedicated servers.

No Quake III data is included.

## Try the machines

1. [Build Boxer](docs/building.md).
2. On Linux, make the [test packages](assets/README.md) and the
   [proving ground](tools/valley/README.md#proving-ground). This needs
   [OdinRay](https://github.com/WaywardSkylark/odinray) built from source. The
   last command there starts the map.
3. Press **E** or **X** on a controller next to the machine to get on.

[Boxer without Quake III](docs/standalone.md) covers the menu, walking and
saving a moment.

## Play Quake III

You need your own copy of Quake III Arena, updated to 1.32 (`pak0.pk3` to
`pak8.pk3` in `baseq3`). Team Arena also needs its `missionpack` folder.

1. [Build Boxer](docs/building.md). There is no ready-made download yet.
2. Copy the program and its runtime libraries into the Quake III Arena
   folder that contains `baseq3`. Your game files are not changed.
3. Start `boxer.exe` on Windows or `./boxer` on Linux.

The first start asks for your CD key, as the original does.
Boxer starts with a separate [settings folder](docs/playing.md).
To leave the game folder alone, keep the program elsewhere and start it with
`+set fs_basepath "/path/to/Quake 3 Arena"`.

For a controller, open the console with the `~` key and enter `padsetup`.

## What you need

You need a 64-bit x86 system and a graphics driver with Vulkan 1.2. Linux
also needs glibc 2.34 or newer and SDL3 from your distribution (the package
is usually called `sdl3`, `SDL3` or `libsdl3-0`). Voice chat on Linux
needs the Opus library too (`libopus.so.0`). On Windows `SDL3.dll` and, for
voice chat, `opus.dll` go beside the program. A console window stays open
beside the game.

## Good to know

- The machines are blocked out in plain shapes, and all of this still changes.
- It joins protocol 68 and 71 servers and plays their demos.
- [Voice chat](docs/playing.md#voice-chat) works with ioquake3 players. By
  default the microphone is open only while you hold your voice key.
- [Package downloads](docs/playing.md#package-downloads) are off by default.
- Some Quake III mods run, but only Quake III Arena and Team Arena are supported.

The full list is in [what is supported and what is left out](docs/scope.md).

## More

- [The walking machines and how to ride them](docs/machines.md)
- [Boxer without Quake III](docs/standalone.md)
- [Starting maps, servers and demos, controls and frame rate](docs/playing.md)
- [Build from source](docs/building.md)
- [How it is checked against ioquake3](docs/verification.md)
- [How it is built](docs/roadmap.md)
- [What belongs to the libraries, the engine and the game](docs/layers.md)

The engine is licensed under [GPL-2.0-or-later](LICENSE).
See [source and library notices](NOTICE.md).
Quake III Arena is a trademark of id Software. This project is not
affiliated with or endorsed by id Software.
