# iOdinquake3

An Odin engine project for running unmodified Quake III Arena game modules.
So far it has the protocol, console, file system, game bytecode runner, maps
and collision, network and server, each compared with the C engine. The client
side can join a server and record and play demos, without showing anything
yet, and a Vulkan renderer draws Quake III's maps in a
[map viewer](tools/map-viewer/README.md). The program is a
dedicated server (see [its notes](tools/reference-server/README.md)). It
cannot be played yet.

See [the reference build](docs/reference.md) for the pinned upstream source,
build options and headless check. Game data is required separately and is
never distributed here.

The project is licensed under [GPL-2.0-or-later](LICENSE). The reference
checkout remains separate and retains its own notices.

## Source graph

Run `odin-graph-refresh .` from the root after adding or changing source files.
Use `graphify query "symbol"` to trace a definition. The index covers the
implementation in this repository. The reference tree, generated builds
and runtime data are excluded.
