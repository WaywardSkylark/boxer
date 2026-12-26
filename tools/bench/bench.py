# SPDX-License-Identifier: GPL-2.0-or-later
"""Launch the fixed workloads, or compare complete launches of two builds."""
import argparse
import contextlib
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import re
import shutil
from statistics import median
import subprocess as sp
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "build" / "bench"
WIN = os.name == "nt"
EXT = ".exe" if WIN else ""
MAPS = ("q3dm17", "q3dm8", "q3tourney6")
BOTS = "sarge visor major grunt bones doom keel anarki".split()
PARTS = "interval events server cgame picture submit wait other".split()
SETTINGS = dict(com_introplayed=1, net_ip="127.0.0.1", net_port=0, com_maxfps=0,
                r_mode=-1, r_customwidth=1600, r_customheight=900, r_fullscreen=1,
                r_swapInterval=0, r_picmip=0, r_ext_compressed_textures=0,
                r_subdivisions=1, r_lodbias=-2, r_textureMode="GL_LINEAR_MIPMAP_LINEAR",
                r_simpleMipMaps=0, r_detailtextures=1, r_dynamiclight=1, r_vertexLight=0,
                r_fastsky=0, r_texturebits=32, r_colorbits=32, r_intensity=1,
                r_overBrightBits=1, r_mapOverBrightBits=2, r_gamma=1, r_flares=0,
                cg_shadows=1, sv_maxclients=12, sv_fps=20, g_log="", fraglimit=0,
                timelimit=0, g_doWarmup=0)
CASES = [f"{clock}-{m}" for clock in ("fixed", "wall") for m in MAPS]
CASES += [f"server-{n}" for n in (0, 8, 16, 24)]


def check(ok, message):
    if not ok:
        raise ValueError(message)


def command(*args):
    return sp.check_output(args, cwd=ROOT, text=True).strip()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build():
    toolchain = Path(command("odin", "root"))
    if WIN:
        shutil.copy(toolchain / "vendor/stb/lib/stb_vorbis.lib", ROOT / "build")
    else:
        sp.run([os.getenv("CC", "cc"), "-O2", "-w", "-c",
                toolchain / "vendor/stb/src/stb_vorbis.c", "-o", "build/stb_vorbis.o"],
               cwd=ROOT, check=True)
    for name, src, extra in (("game", "src", ["-define:FRAME_RECORD=2400", "-define:BENCH=true"]),
                             ("server", "tools/bench/server", [])):
        sp.run(["odin", "build", src, "-thread-count:2", "-o:speed",
                "-out:" + str(OUT / (name + EXT)), *extra], cwd=ROOT, check=True)
    manifest()


def manifest():
    version = command("odin", "version")
    record = dict(commit=command("git", "rev-parse", "HEAD"), compiler=version,
                  dirty=bool(command("git", "status", "--porcelain", "--", "src", "tools/bench")),
                  binaries={n: digest(OUT / (n + EXT)) for n in ("game", "server")})
    (OUT / "build.json").write_text(json.dumps(record))


@contextlib.contextmanager
def display(env, home):
    # Give the compositor its own socket directory, including on an existing desktop.
    if WIN:
        yield
        return
    config = home / "sway.conf"
    config.write_text("xwayland disable\noutput HEADLESS-1 resolution 1600x900\ndefault_border none\n")
    for key in ("WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK", "HYPRLAND_INSTANCE_SIGNATURE"):
        env.pop(key, None)
    env.update(XDG_RUNTIME_DIR=str(home), SDL_VIDEODRIVER="wayland")
    child = dict(env, WLR_BACKENDS="headless", WLR_LIBINPUT_NO_DEVICES="1", WLR_RENDERER="gles2")
    if Path("/dev/dri/renderD128").exists():
        child.setdefault("WLR_RENDER_DRM_DEVICE", "/dev/dri/renderD128")
    with (home / "sway.log").open("w") as log:
        proc = sp.Popen(["sway", "-c", str(config)], env=child, stdout=log, stderr=log,
                        start_new_session=True)
        try:
            for _ in range(500):
                sockets = [s for s in home.glob("wayland-*") if s.is_socket()]
                if sockets or proc.poll() is not None:
                    break
                time.sleep(.05)
            check(sockets, (home / "sway.log").read_text()[-700:])
            env["WAYLAND_DISPLAY"] = sockets[0].name
            yield
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(3)
                except sp.TimeoutExpired:
                    proc.kill()
                    proc.wait()


def execute(cmd, env, home):
    log = home / "stdout"
    with log.open("wb") as out, sp.Popen(cmd, stdout=out, stderr=sp.STDOUT, env=env,
                                       stdin=sp.DEVNULL, cwd=home) as proc:
        try:
            if WIN:
                import ctypes as ct
                from ctypes import wintypes as wt
                proc.wait(59)
                class Counters(ct.Structure):
                    _fields_ = [("size", wt.DWORD), ("faults", wt.DWORD),
                                ("peak", ct.c_size_t), ("rest", ct.c_size_t * 7)]
                mem = Counters()
                mem.size = ct.sizeof(mem)
                check(ct.windll.psapi.GetProcessMemoryInfo(wt.HANDLE(proc._handle),
                      ct.byref(mem), mem.size), "GetProcessMemoryInfo failed")
                peak = mem.peak
            else:
                deadline = time.monotonic() + 59
                while True:
                    pid, status, usage = os.wait4(proc.pid, os.WNOHANG)
                    if pid:
                        proc.returncode = os.waitstatus_to_exitcode(status)
                        peak = usage.ru_maxrss * 1024
                        break
                    check(time.monotonic() < deadline, "launch exceeded 59 seconds")
                    time.sleep(.1)
        finally:
            if proc.returncode is None:
                proc.kill()
                proc.wait()
    text = log.read_text(errors="replace")
    check(proc.returncode == 0, text[-800:])
    return text, peak


def launch(exe, root, case):
    mode, name = case.split("-")
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        home = Path(tmp)
        env = dict(os.environ, SDL_AUDIO_DRIVER="dummy", SDL_AUDIODRIVER="dummy",
                   TMPDIR=tmp, TEMP=tmp, TMP=tmp)
        if mode == "server":
            return execute([exe, root, name], env, home)
        cmd = [exe, "+set", "fs_basepath", root, "+set", "fs_homepath", tmp]
        for k, v in dict(SETTINGS, bench_step=10 if mode == "fixed" else 0).items():
            cmd.extend(["+set", k, str(v)])
        cmd.extend(["+map", name])
        for bot in BOTS:
            cmd.extend(["+addbot", bot, "4"])
        with display(env, home):
            return execute(cmd, env, home)


def stats(values):
    values = sorted(values)
    check(len(values) >= 30, "too few observations")
    return dict(n=len(values), median=median(values), p99=values[math.ceil(.99*len(values))-1])


def parse(case, text, peak):
    mode, name = case.split("-")
    bots = int(name) if mode == "server" else 8
    data = {}
    for line in text.splitlines():
        if line.startswith("BENCH "):
            _, key, row = line.split(" ", 2)
            data.setdefault(key, []).append(row)
    status = re.sub(r"\^[0-9]", "", text)
    check("map: "+("q3dm17" if mode == "server" else name)+"\n" in status, "wrong map")
    for address, expected in (("bot", bots), ("loopback", int(mode != "server"))):
        pattern = rf"(?m)^ *\d+ +-?\d+ +\d+ +.*?{address} +\d+ *$"
        check(len(re.findall(pattern, status)) == expected, "status disagrees on "+address)
    metrics = {}
    if mode == "server":
        seed, count, load, checksum = map(int, data["SERVER"][0].split())
        check(count == bots and len(data["CPU"]) == 30, "wrong server workload")
        metrics["tick_ms"] = stats(int(x)/20e6 for x in data["CPU"])
        settings = dict(map="q3dm17", slots=24, tick_ms=50, ticks=600, batch_gap_ticks=30)
        gpu = None
    else:
        gpu = data["GPU"][0]
        w, h, seed, step, load, checksum = map(int, data["META"][0].split())
        check((w,h) == (1600,900) and step == (10 if mode == "fixed" else 0), "wrong mode")
        rows = [list(map(int, line.split())) for line in data["FRAME"]]
        check(len(rows) == (3000 if step else 2400) and all(len(r) == 11 and r[-1] == bots for r in rows),
              "missing frame or inactive bot")
        check(all(sum(r[1:8]) == r[0] and min(r) >= 0 for r in rows), "frame accounting")
        for index, part in enumerate(PARTS):
            metrics[part+"_ms"] = stats(r[index]/1e6 for r in rows[:2400])
        settings = dict(SETTINGS, map=name, step=step, frames=2400, warmup=120)
        if step:
            check(all(r[9] == step for r in rows), "step changed")
            metrics["bytes_per_s"] = stats(sum(r[8] for r in rows[i:i+100])
                                           for i in range(0, len(rows), 100))
            check(metrics["bytes_per_s"]["median"] > 0, "no traffic")
    check(seed == (1234 if mode == "server" else 0), "unexpected seed")
    check(peak > 0 and load > 0, "missing memory or load measurement")
    return dict(case=case, seed=seed, gpu=gpu, settings=settings, bots=bots, skill=4,
                names=BOTS, checksum=str(checksum), metrics=metrics,
                load_ms=load/1e6, peak_MiB=peak/1048576)


def machine():
    cpu = platform.processor()
    if not WIN:
        for line in Path("/proc/cpuinfo").read_text().splitlines():
            if line.startswith("model name"):
                cpu = line.partition(":")[2].strip()
                break
    return [platform.system(), platform.release(), platform.machine(), cpu, os.cpu_count()]


def measure(root, case, folder, dest):
    info = json.loads((folder/"build.json").read_text())
    name = "server" if case.startswith("server-") else "game"
    exe = folder/(name+EXT)
    check(info["binaries"][name] == digest(exe), "executable changed, rebuild first")
    started = time.time_ns()
    result = parse(case, *launch(exe, root, case))
    result.update(build=info, machine=machine(), start=started, schema=1)
    dest.mkdir(parents=True, exist_ok=True)
    path = dest/f"{case}-{started}.json"
    path.write_text(json.dumps(result, indent=2)+"\n")
    print(path, result["checksum"], next(iter(result["metrics"].values())), flush=True)


def read(path):
    cases = {}
    for f in sorted(path.glob("*.json")) if path.is_dir() else [path]:
        data = json.loads(f.read_text())
        check(data.get("schema") == 1, f"unexpected report {f}")
        cases.setdefault(data["case"], []).append(data)
    check(cases, f"no reports in {path}")
    return cases


def verdict(a, b):
    if min(a) <= 0 or min(b) <= 0:
        return "no verdict (timer resolution)"
    floor = max(.03, max(a)/min(a)-1) * median(a)
    if median(a)-median(b) > floor:
        return "faster"
    if median(b)-median(a) > floor:
        return "slower"
    return "within noise"


def compare_case(case, a, b):
    for group in (a, b):
        check(all(x["build"] == group[0]["build"] for x in group), "mixed builds")
    for key in ("settings", "machine", "gpu", "bots", "names", "skill", "seed"):
        check(all(x[key] == a[0][key] for x in a+b), key+" differs")
    check(not case.startswith("wall-"), "ordinary clock is not repeatable")
    check(all(x["checksum"] == a[0]["checksum"] for x in a+b), "checksum mismatch")
    order = sorted((r["start"], i) for i, group in enumerate((a,b)) for r in group)
    check(len(a) == len(b) >= 5, "need at least five pairs")
    check(all(x[0] < y[0] and x[1] != y[1] for x,y in zip(order,order[1:])),
          "launches must alternate")
    main = "tick_ms" if case.startswith("server-") else "interval_ms"
    print(case, len(a), "pairs")
    for key in [*a[0]["metrics"], "load_ms", "peak_MiB"]:
        def samples(group, field="median"):
            return [x[key] if key in x else x["metrics"][key][field] for x in group]
        old, new = samples(a), samples(b)
        x, y = median(old), median(new)
        change = f"{100*(y/x-1):+.2f}%" if x else "n/a"
        print(f"  {key} {x:.6g} -> {y:.6g} {change}", end="")
        if key in a[0]["metrics"]:
            print(f"  p99 {median(samples(a,'p99')):.6g} -> {median(samples(b,'p99')):.6g}", end="")
        if key == main:
            if min(old) > 0:
                print(f"  threshold {max(3, 100*(max(old)/min(old)-1)):.2f}%", end="")
            print(f"  range {min(old):.5g}..{max(old):.5g} / {min(new):.5g}..{max(new):.5g}",
                  verdict(old,new), end="")
        print()


def main():
    if sys.argv[1:2] == ["compare"]:
        check(len(sys.argv)==4, "compare OLD NEW")
        old, new = map(read, map(Path, sys.argv[2:]))
        failed = False
        for case in sorted(old.keys() | new.keys()):
            if case.startswith("wall-"):
                print(case, "ordinary clock, no verdict")
                continue
            try:
                check(case in old and case in new, "missing case")
                compare_case(case, old[case], new[case])
            except ValueError as e:
                print(case, "no verdict,", e)
                failed = True
        return int(failed)
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game", type=Path)
    cli.add_argument("--out", type=Path, default=OUT/"results")
    cli.add_argument("--against", type=Path, help="other checkout's built bench directory")
    cli.add_argument("--case", choices=CASES, action="append")
    cli.add_argument("--repeats", type=int, default=5)
    flags = cli.add_mutually_exclusive_group()
    flags.add_argument("--build-only", action="store_true")
    flags.add_argument("--no-build", action="store_true")
    args = cli.parse_args()
    root = args.game.resolve()
    check((root/"baseq3/pak0.pk3").is_file(), "GAME must contain baseq3/pak0.pk3")
    check(args.repeats > 0, "positive repeat count required")
    OUT.mkdir(exist_ok=True, parents=True)
    if not args.no_build:
        build()
    if args.build_only:
        return
    for case in args.case or CASES:
        for _ in range(1 if case.startswith("wall-") else args.repeats):
            if args.against:
                measure(root, case, args.against.resolve(), args.out/"old")
            measure(root, case, OUT, args.out/"new" if args.against else args.out)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, KeyError, sp.SubprocessError) as error:
        sys.exit(f"benchmark failed: {error}")
