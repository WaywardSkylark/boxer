# iOdinquake3

An Odin engine project for running unmodified Quake III Arena game modules.
The first milestone establishes a reproducible C reference build. There is
no Odin implementation yet.

See [the reference build](docs/reference.md) for the pinned upstream source,
build options and headless check. Game data is required separately and is
never distributed here.

The project is licensed under [GPL-2.0-or-later](LICENSE). The reference
checkout remains separate and retains its own notices.

## Source graph

Run `odin-graph-refresh .` from the root after adding or changing source files.
Use `graphify query "symbol"` to trace a definition. The index covers the
implementation in this repository. The reference tree, generated builds
and runtime data are excluded. There is no Odin source to index in stage 1.1.
