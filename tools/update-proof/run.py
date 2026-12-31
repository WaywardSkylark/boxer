# SPDX-License-Identifier: GPL-2.0-or-later
"""Create ephemeral fixtures. Keep secrets out of arguments and logs."""
from pathlib import Path
import os
import subprocess as sp
import sys
import tempfile
import zipfile

client = Path(__file__).resolve().parent
builder = Path(sys.argv[1]).resolve()
platform = "windows" if os.name == "nt" else "linux"
ext = ".exe" if os.name == "nt" else ""
with tempfile.TemporaryDirectory() as folder:
    def run(*args):
        return sp.check_output(args, cwd=folder, text=True).strip()

    root = Path(folder)
    pub = run(builder, "key", "secret")
    run(builder, "key", "other")
    for label, opts in [("stub", ["-define:UPDATE_KEY="+pub]), ("unkeyed", [])]:
        run("odin", "build", client, "-thread-count:2", "-define:UPDATE_TIMEOUT_MS=2500",
            "-out:"+label+ext, *opts)
    with zipfile.ZipFile(root/"data.pk3", "w") as z:
        z.writestr("unchanged", "data")
    (root/"notice").write_text("Test fixture")
    for v in ("1", "2"):
        (root/"project").write_text(
            f"name = Example\nversion = {v}\nsource = fixture\nlicense = notice\n"
            f"pack = data.pk3\n{platform} = stub{ext}\noutput = game{v}\n")
        run(builder, "build", "project")
    for name, opts in [("v"+ext+".update", ["--key","secret"]),
                       ("wrong", ["--key","other"]), ("unsigned", [])]:
        run(builder, "update", "game1"+ext, "game2"+ext, name, *opts)
    sp.run([sys.executable, client/"check.py"], cwd=root, check=True)
