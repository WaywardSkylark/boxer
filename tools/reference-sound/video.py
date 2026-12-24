# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare decoded data in pipes. No frame, sample or game file is saved."""
import os
from pathlib import Path
import subprocess as sp
import sys
import zipfile

root = Path(sys.argv[1])
videos = {}
for pak in sorted((root / "baseq3").glob("pak[0-9].pk3")):
    with zipfile.ZipFile(pak) as z:
        for name in z.namelist():
            if name.lower().endswith(".roq"):
                videos[name] = pak
assert videos
failed = 0
for name in sorted(sys.argv[2:] or videos):
    print(name, flush=True)
    # Give each decoder an independent cursor over the same anonymous file.
    with zipfile.ZipFile(videos[name]) as z, os.fdopen(os.memfd_create("roq"), "wb") as f:
        size = z.getinfo(name).file_size
        with z.open(name) as source:
            while block := source.read(65536):
                f.write(block)
        f.flush()
        path = f"/dev/fd/{f.fileno()}"
        with open(path,"rb") as a, open(path,"rb") as b, \
             sp.Popen(["build/sound/c-video",str(size)],stdin=a,stdout=sp.PIPE) as c, \
             sp.Popen(["build/sound/odin-video"],stdin=b,stdout=sp.PIPE) as odin:
            x,y=c.stdout.fileno(),odin.stdout.fileno()
            with sp.Popen(["cmp",f"/dev/fd/{x}",f"/dev/fd/{y}"],pass_fds=(x,y)) as cmp:
                c.stdout.close()
                odin.stdout.close()
                status = cmp.wait(),c.wait(),odin.wait()
                if any(status):
                    print("failed",name,status,flush=True)
                    failed+=1
print(f"{len(sys.argv[2:] or videos)} videos, {failed} failures")
sys.exit(bool(failed))
