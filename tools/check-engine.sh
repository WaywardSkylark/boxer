#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Linux. The temporary source tree contains no tools, reference or existing build.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R src "$work/"
(
    cd "$work"
    mkdir build
    ${CC:-cc} -O2 -w -c "$(odin root)/vendor/stb/src/stb_vorbis.c" -o build/stb_vorbis.o
    odin build src -o:speed -thread-count:2 -out:engine -export-dependencies:json -export-dependencies-file:deps.json
    python3 - "$(odin root)" <<'PY'
from pathlib import Path
import json
import sys

src = Path("src").resolve()
odin = Path(sys.argv[1]).resolve()
deps = json.loads(Path("deps.json").read_text())
local = 0
for path in src.rglob("*"):
    if path.is_symlink() or (path.is_file() and path.suffix not in {".odin", ".sh", ".vert", ".frag", ".spv"}):
        raise SystemExit(f"Unexpected source tree entry: {path}")
for name in deps["source_files"]:
    path = Path(name).resolve()
    if path.suffix != ".odin" or not (path.is_relative_to(src) or path.is_relative_to(odin)):
        raise SystemExit(f"Unexpected compiler input: {path}")
    local += path.is_relative_to(src)
for name in deps["load_files"]:
    path = Path(name).resolve()
    if path != Path("build/stb_vorbis.o").resolve() and (path.parent != src / "render/shaders" or path.suffix != ".spv"):
        raise SystemExit(f"Unexpected embedded input: {path}")
print(local, "engine files,", len(deps["source_files"]) - local, "toolchain files,", len(deps["load_files"]), "embedded files")
PY
    readelf -d engine | grep NEEDED
)
