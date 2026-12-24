# SPDX-License-Identifier: GPL-2.0-or-later
"""Relink a Linux CMake build with a recorder, without touching the build tree."""
import shlex
import subprocess
import sys
from pathlib import Path

src, build = [Path(a).resolve() for a in sys.argv[1:]]
obj = build / "CMakeFiles/ioquake3.dir"
out = Path("build/shell").resolve()
out.mkdir(parents=True,exist_ok=True)
flags = (obj/"flags.make").read_text().splitlines()
opts = [arg for line in flags if line.startswith(("C_DEFINES =", "C_INCLUDES ="))
        for arg in shlex.split(line.split("=",1)[1])]
link = shlex.split((obj/"link.txt").read_text())
link = ["-flto=2" if x.startswith("-flto=") else x for x in link if "dependency-file" not in x]
link[link.index("-o")+1]=str(out/"reference")
for unit in ["client/cl_cgame.c","client/cl_ui.c","qcommon/vm.c","record.c"]:
    path=src/"code"/unit
    if unit=="record.c":
        path=Path(__file__).resolve().parent/unit
    text=path.read_text()
    if unit=="qcommon/vm.c":
        at=text.index("va_end(ap);",text.index("a.callnum = callnum;"))+len("va_end(ap);")
        text=text[:at]+"""
        extern void enter_module(const char *,int,int *);
        enter_module(vm->name,callnum,a.args);
        """+text[at:]
    elif unit.startswith("client/"):
        ui=int("ui.c" in unit)
        at=text.index("{",text.index("SystemCalls( intptr_t *args )"))+1
        text=text[:at]+f"""
        extern int record_media(int,intptr_t *);
        int recorded=record_media({ui},args);
        if(recorded>=0) return recorded;
        """+text[at:]
    dest=out/path.name
    dest.write_text(text)
    target=str(dest)+".o"
    subprocess.run([link[0],*opts,"-I"+str(src/"code/client"),"-I"+str(path.parent),
                    "-O2","-DNDEBUG","-c",str(dest),"-o",target],check=True)
    if unit=="record.c":
        link.append(target)
    else:
        link[link.index("CMakeFiles/ioquake3.dir/code/"+unit+".o")]=target
subprocess.run(link,cwd=build,check=True)
