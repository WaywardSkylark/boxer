#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Feed installed maps over stdin and give the two record streams to cmp."""
import os
from pathlib import Path
import subprocess as sp
import sys
import zipfile

root = Path(os.environ["Q3_ROOT"])
mode, count = sys.argv[1:3]
seed = "12345"
maps = {}
for pak in sorted((root / "baseq3").glob("pak*.pk3")):
    with zipfile.ZipFile(pak) as z:
        for name in z.namelist():
            if name.lower().startswith("maps/") and name.lower().endswith(".bsp"):
                maps[name] = pak
assert maps
failures = 0
cpu = [0.,0.]
def finish(proc,index):
    _, status, usage = os.wait4(proc.pid,0)
    cpu[index] += usage.ru_utime + usage.ru_stime
    proc.returncode = os.waitstatus_to_exitcode(status)
    return proc.returncode
for name in sorted(sys.argv[3:] or maps):
    print(name, flush=True)
    if mode == "handle":
        probe = sp.run(["build/reference-world",mode,root,name,seed,count],
                       stdout=sp.DEVNULL,stderr=sp.PIPE)
        if probe.returncode != 1 or b"CM_ClipHandleToModel: bad handle " not in probe.stderr or b" < 254 < 256" not in probe.stderr:
            print("unexpected handle response",name,probe.returncode,flush=True)
            failures += 1
        continue
    with zipfile.ZipFile(maps[name]) as z:
        data = z.read(name)
    with sp.Popen(["build/reference-world",mode,root,name,seed,count], stdout=sp.PIPE,stderr=sp.DEVNULL) as c, \
         sp.Popen(["build/odin-world",mode,seed,count],stdin=sp.PIPE,stdout=sp.PIPE) as odin:
        a,b = c.stdout.fileno(),odin.stdout.fileno()
        with sp.Popen(["cmp",f"/dev/fd/{a}",f"/dev/fd/{b}"],pass_fds=(a,b)) as cmp:
            c.stdout.close()
            odin.stdout.close()
            try:
                odin.stdin.write(data)
                odin.stdin.close()
            except BrokenPipeError:
                pass
            status = cmp.wait(), finish(c,0), finish(odin,1)
            if any(status):
                print("failed",name,status,flush=True)
                failures += 1
print(f"{mode}: {len(sys.argv[3:] or maps)} maps, {failures} failures, CPU seconds C {cpu[0]:.3f} Odin {cpu[1]:.3f}",flush=True)
sys.exit(bool(failures))
