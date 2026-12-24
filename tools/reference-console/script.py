#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Emit input only. No console semantics or expected answers live here."""
import random
import sys

rng = random.Random(int(sys.argv[1], 0))
pick = rng.choice


def emit(op, name="", flags=0, value=""):
    print(op, name, flags, value, sep="\t")


def run(s=""):
    emit("run", value=s)


run("echo hello;cmdlist;set;toggle;print;execq;exec;vstr;reset;unset;toggle foo 1")
run("print unknown;seta letter abc;print letter;letter xyz;letter;cvarlist;cvar_modified")
run('record one"two words" "" "quoted;//"; record three // comment; wait~record four')
run('record head /*;~block*/record tail;record "unclosed;~record next')
run('record "a/*b*/c" // "quote~record /*x*/ record y')
run('record "a\\"b";record after')
emit("add", value="record tail")
emit("insert", value="record start;exec a;record middle")
run()
run()
run()
run('set action "record inner; wait; record later";vstr action;record outer')
run()
run('wait -3;record negative;wait 0;record zero;wait bad;record done')
run()
run("wait 2")
run()
run("record delayed")
run()
run()
run("record " + "x"*1016 + ";record split")
run("record " + "x"*1017 + ";record split-again")
run("seta cl_cdkey synthetic;seta CaseName first;SETA upper value;sets empty \"\"")
run("setu disallowed \"a;b\";set bad\\name value;toggle fresh;unset fresh")
emit("info", flags=14)
emit("archive")
emit("get", "caseNAME", 64, "factory")
emit("get", "owned", 8193, "secret-free")
emit("vm", "owned", 65535, "ignored")
emit("safe", "owned", value="refused")
emit("vm", "vm_only", 0xc00028c1, "initial")
emit("safe", "vm_only", value="overwritten")
emit("get", "pending", 33, "old")
run("pending next; pending old; pending new")
emit("archive")
emit("get", "pending", 0, "old")
emit("describe","letter",0,"A description")
run("print letter")
emit("numeric","letter",0,"1.25")
emit("numeric","letter",0,"-12")
emit("vm","too_long",0,"x"*256)
emit("restart",flags=1)
emit("range", "whole", 1, "3")
emit("range", "real", 0, "0.125")
for s in ["5.7","-1.9","02","1e-1","junk","9.0","-12","3.0000","0.125","4x",""]:
    run(f'set whole "{s}";set real "{s}"')
emit("get", "skill", 545, "3")
run("skill 5")
emit("set", "sv_cheats", value="0")
emit("cheats")
run("skill 6")
emit("get", "net", 2048, "from-server")
emit("get", "net", 4, "engine")
emit("restart", flags=1)
for n in (1009,1010):
    emit("get","wide",3,"w"*n)
    emit("set","wide",value="w"*n)
    emit("archive")
    emit("info",flags=2)
emit("set","wide",value="")
for i in range(14):
    emit("get",f"flag{i}",1<<i,"1")
    run(f"seta flag{i} 2")
emit("archive")
emit("info",flags=15)

names = ["slot"+str(i) for i in range(9)] + ["real","whole","pending","skill","net"]
values = ["","0","1","-3","12.5","001","0.25","1e2","off","two words","a;b","x\\y","-0","4x"]
masks = [0,1,2,4,8,16,32,64,128,256,512,1024,2048,4096,8192,33,65,545,7,14]
for i in range(12000):
    name, value = pick(names), pick(values)
    if rng.randrange(5)==0:
        name = name.upper()
    choice = rng.randrange(20)
    if choice < 7:
        run(f'{pick(["set","seta","setu","sets"])} {name} "{value}"')
    elif choice < 11:
        run(pick([f"toggle {name}",f"reset {name}",f"unset {name}",f"toggle {name} off 1 2",
                  f'{name} "{value}"',f'record {i};wait 1;record "{value}"']))
    elif choice < 14:
        emit(pick(["get","vm"]), name, pick(masks), value)
    elif choice < 17:
        emit(pick(["set","safe"]), name, 0, value)
    elif choice == 17:
        emit("info",flags=pick([2,4,8,14]))
    elif choice == 18:
        emit(pick(["restart","cheats","archive"]),flags=rng.randrange(2))
    else:
        run(pick(["exec a","exec missing","wait 2;record waiting","cvar_restart","record a/**/record b"]))
for _ in range(100):
    run()
emit("archive")
