#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Does each layer know only those below it? See docs/layers.md. Builds nothing, takes a second.
#   tools/check-layers.sh [FOLDER]      this checkout, or a copy of it elsewhere
# Files that still name parts of the game are in tools/layers-left.txt, until that is empty.
set -eu
cd "${1:-$(dirname "$0")/..}"
python3 -I - <<'PY'
from pathlib import Path
import os
import re
import sys

FROM = re.compile(r'^\s*(?:foreign\s+)?import\s+(?:\w+\s+)?"([^"]+)"', re.M)
LOAD = re.compile(r'#load(?:_directory|_string)?\(\s*"([^"]+)"')
# The game's names in any text, and what the parts that will move are called in code. An ordinary "ride" is free.
NAMES = re.compile(r'(?i:\bhares?\b|\bhare_|\bfinch\b|\bmules?\b|wild ?lines|rabbit|\bgauge_|cg_gauges|draw_gauges)|\bRide\b|\.ride\b|\bride_(?:button|before|after|eye|sound)\b|\b(?:drop|copy|draw)_ride|\briding\(|"ride"|\bride\(s,|rideRange')
QUICK = re.compile(r'(?i)hare|finch|mule|wild|rabbit|gaug|ride|riding')
MAY = {"docs/layers.md", "tools/check-layers.sh", "tools/check-layers-test.sh", "tools/layers-left.txt"}
TEXT = {".odin", ".sh", ".ps1", ".py", ".md", ".cfg", ".shader", ".odinray", ".c", ".txt"}

if not Path("src/lib").is_dir():
    sys.exit("check-layers: no src/lib here")
bad, named = [], {}
for top in ("src", "tools", "assets", "docs"):
    for path in sorted(Path(top).rglob("*")):
        name = path.as_posix()
        if path.suffix not in TEXT or name in MAY or not path.is_file():
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        hit = NAMES.search(text) if QUICK.search(text) else None
        if hit:
            named[name] = f"{name}:{text.count(chr(10), 0, hit.start()) + 1}: names a part of the game: {hit.group().strip()}"
        if path.suffix != ".odin" or top != "src":
            continue
        library = name.startswith("src/lib/")
        home = "src/lib" if library else "src"
        for what in FROM.findall(text) + LOAD.findall(text):
            if re.match(r"\w+:", what):
                if library and not what.startswith(("core:", "base:")):
                    bad.append(f"{name}: a library uses {what}")
            elif not os.path.normpath(path.parent / what).replace(os.sep, "/").startswith(home + "/"):
                bad.append(f"{name}: {what} is outside {home}")

left = Path("tools/layers-left.txt")
lines = left.read_text(encoding="utf-8").splitlines() if left.is_file() else []
known = {l.split()[0] for l in lines if l.strip() and not l.startswith("#")}
bad += [text for name, text in named.items() if name not in known]
bad += [f"{name}: is clean or gone, take it out of tools/layers-left.txt" for name in sorted(known - named.keys())]
print("\n".join(bad + [f"check-layers: {len(bad)} wrong, {len(known)} files left to move"]))
sys.exit(1 if bad else 0)
PY
