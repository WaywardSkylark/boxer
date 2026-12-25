# SPDX-License-Identifier: GPL-2.0-or-later
"""Relink the existing reference server with a fixed clock and a fixed GAME_INIT seed."""
from pathlib import Path
import argparse
import os
import shlex
import subprocess
import sys
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("root", type=Path)
parser.add_argument("map", choices=["q3dm1", "q3dm17"], nargs="?", default="q3dm1")
parser.add_argument("--interpreted", action="store_true")
parser.add_argument("--id-steering", action="store_true")
options = parser.parse_args()
root = options.root.resolve()
server = Path(os.environ.get("REF", "reference")).resolve() / "code/server"
build = Path("build").resolve()
obj = Path("CMakeFiles/ioq3ded.dir")
out = build / "bots"
out.mkdir(exist_ok=True)
recipe = (build / obj / "flags.make").read_text().splitlines()
flags = [v for line in recipe if line.startswith(("C_FLAGS =", "C_DEFINES =", "C_INCLUDES ="))
         for v in shlex.split(line.split("=", 1)[1])]
link = shlex.split((build / obj / "link.txt").read_text())
link = [v.replace("-flto=auto", "-flto=2") for v in link if not v.startswith("-Wl,--dependency-file")]
binary = out / "fixed-ded"
link[link.index("-o")+1] = str(binary)
for unit, before, after in [
    ("sv_game", "GAME_INIT, sv.time, Com_Milliseconds(), restart", "GAME_INIT, sv.time, 1234, restart"),
    ("sv_main", "void SV_Frame( int msec )", "static void SampleFrame( int msec )"),
]:
    src = (server / (unit + ".c")).read_text()
    assert src.count(before) == 1
    src = src.replace(before, after)
    if unit == "sv_main":
        src += "\n" + Path(__file__).with_name("fixed.inc").read_text()
    target = out / (unit + ".o")
    subprocess.run([link[0], *flags, "-I", server, "-x", "c", "-c", "-", "-o", target],
                   text=True, input=src, check=True)
    link[link.index(str(obj / "code/server" / (unit + ".c.o")))] = str(target)
if options.id_steering:
    # Original be_ai_move.c normalizes before both BotCheckBlocked and EA_Move.
    bot = server.parent / "botlib"
    src = (bot / "be_ai_move.c").read_text()
    for name in ("BotTravel_JumpPad", "BotFinishTravel_BarrierJump"):
        start = src.index("bot_moveresult_t " + name + "(")
        end = src.index("//end of the function " + name, start)
        check = "BotCheckBlocked(ms, hordir, qtrue, &result);"
        assert src.count(check, start, end) == 1
        pos = src.index(check, start, end)
        src = src[:pos] + "VectorNormalize(hordir); " + src[pos:]
    # id stops at the first matching exit during jump-pad recovery.
    pad = "if ((reach.traveltype & TRAVELTYPE_MASK) == TRAVEL_JUMPPAD)"
    assert src.count(pad) == 1
    save = "ms->lastareanum = areas[i];"
    pos = src.index(save, src.index(pad)) + len(save)
    src = src[:pos] + " break;" + src[pos:]
    target = out / "be_ai_move.o"
    subprocess.run([link[0], *flags, "-I", bot, "-x", "c", "-c", "-", "-o", target],
                   text=True, input=src, check=True)
    link[link.index(str(obj / "code/botlib/be_ai_move.c.o"))] = str(target)
subprocess.run(link, cwd=build, check=True)
with tempfile.TemporaryDirectory() as home:
    args = [binary, "+set", "fs_basepath", root, "+set", "fs_homepath", home,
            "+set", "net_enabled", "0", "+set", "dedicated", "1", "+set", "sv_maxclients", "8",
            "+set", "g_log", "", "+set", "fraglimit", "0", "+set", "timelimit", "0",
            "+set", "g_doWarmup", "0", "+set", "g_warmup", "0", "+map", options.map]
    if options.interpreted:
        args[1:1] = ["+set", "vm_game", "1"]
    result = subprocess.run(args, cwd=home, stdin=subprocess.DEVNULL, capture_output=True, timeout=180)
    sys.stderr.buffer.write(result.stderr)
    sys.stdout.buffer.write(result.stdout)
    result.check_returncode()
