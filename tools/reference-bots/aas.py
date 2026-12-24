"""Feed only trusted stock maps to the unmodified upstream reader."""
import os
from pathlib import Path
import struct
import subprocess
import sys
import zipfile

files = {}
for path in sorted((Path(sys.argv[1]) / "baseq3").glob("pak*.pk3")):
    z = zipfile.ZipFile(path)
    for name in z.namelist():
        if name.endswith((".aas", ".bsp")):
            files[name] = z
count = int(sys.argv[2]) if len(sys.argv)>2 else 512
assert 0 <= count <= 100000
failed = total = areas = 0
for name in sorted(files):
    if not name.endswith(".aas"):
        continue
    total += 1
    aas = files[name].read(name)
    bspname = name[:-4]+".bsp"
    if bspname not in files:
        # Some releases also ship an orphan copy of another map's AAS.
        matches = [other[:-4]+".bsp" for other in files if other.endswith(".aas")
                   and other[:-4]+".bsp" in files
                   and files[other].getinfo(other).file_size == len(aas)
                   and files[other].read(other) == aas]
        if len(matches) != 1:
            raise ValueError(f"No matching BSP for {name}")
        bspname = matches[0]
        print(name, "identical AAS, using", bspname, flush=True)
    bsp = files[bspname].read(bspname)
    off,size = struct.unpack_from("<ii",bsp,8)
    text = bsp[off:off+size]
    ver = struct.unpack_from("<i",aas,4)[0]
    checksum = struct.unpack("<i",bytes(x ^ (i*119 & 255 if ver==5 else 0)
                                        for i,x in enumerate(aas[8:12])))[0]
    args = list(map(str,(len(aas),checksum,len(text),count)))
    def run(exe,data):
        return subprocess.run(["build/bots/"+exe]+args, input=data, stdout=subprocess.PIPE, timeout=45)
    print(name,flush=True)
    port = run("odin-aas",text+aas+bsp)
    if port.returncode:
        failed += 1
        continue
    ref = run("c-aas",text+aas)
    if ref.returncode:
        print("reference failed",ref.returncode)
        failed += 1
        continue
    areas += ref.stdout.count(b"\np ")
    with os.fdopen(os.memfd_create("aas"),"w+b") as expected:
        expected.write(ref.stdout)
        expected.seek(0)
        fd = expected.fileno()
        if subprocess.run(["cmp",f"/dev/fd/{fd}","-"],pass_fds=(fd,),input=port.stdout).returncode:
            failed += 1
            for a,b in zip(ref.stdout.splitlines(),port.stdout.splitlines()):
                if a!=b:
                    i = next((i for i,(x,y) in enumerate(zip(a,b)) if x!=y),min(len(a),len(b)))
                    print("C/Odin",a[max(0,i-32):i+65],b[max(0,i-32):i+65])
                    break
if os.getenv("COMPARE_ROUTES"):
    print(total, "maps,", total*count, "route pairs and movements,", total*(count//16),
          "predictions,", total*min(2,count//16), "alternative sets,", failed, "failures")
else:
    print(total, "maps,", areas, "centers,", total*count, "segments,", failed, "failures")
sys.exit(int(not total or failed>0))
