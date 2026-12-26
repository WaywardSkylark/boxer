# SPDX-License-Identifier: GPL-2.0-or-later
"""Two clients talk in turn on one server. Tones stand in for the voices.

voice.py GAME SERVER CLIENT CLIENT
SERVER and CLIENT are programs of either engine. ioquake3's client needs a
display and its renderer beside it. SDL's disk driver plays the microphone
from a file and writes what a client hears to another."""
import array
import math
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time

game, server, *clients = sys.argv[1:]
TONES = 500, 800
TIME = 60

def level(pcm, rate, hz):
    a = 2 * math.pi * hz / rate
    re_ = sum(v * math.cos(a * i) for i, v in enumerate(pcm))
    im = sum(v * math.sin(a * i) for i, v in enumerate(pcm))
    return 2 * math.hypot(re_, im) / len(pcm)

with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    common = ["+set", "fs_basepath", game, "+set", "net_ip", "127.0.0.1", "+set", "com_introplayed", "1"]
    procs = []
    logs = []
    def run(name, args, **env):
        home = tmp / name
        (home / "baseq3").mkdir(parents=True)
        for lib in Path(args[0]).parent.glob("renderer_*.so"):
            (home / lib.name).symlink_to(lib.resolve())
        log = open(tmp / (name + ".txt"), "w+")
        logs.append(log)
        procs.append(subprocess.Popen([str(a) for a in args], cwd=home, env=dict(os.environ, HOME=str(home), **env),
                                      stdin=subprocess.DEVNULL, stdout=log, stderr=log))
        return home
    def seen(text, count):
        end = time.time() + 30
        while (tmp / "server.txt").read_text(errors="replace").count(text) < count:
            if time.time() > end:
                raise SystemExit(f"The server never printed {text}")
            time.sleep(0.1)
    try:
        run("server", [server, *common, "+set", "fs_homepath", tmp / "server", "+set", "net_port", port,
                       "+set", "net_enabled", "1", "+set", "dedicated", "1", "+set", "sv_pure", "1",
                       "+set", "bot_enable", "0", "+map", "q3dm1"])
        seen("InitGame", 1)
        for i, client in enumerate(clients):
            pcm = array.array("h", (int(8000 * math.sin(2 * math.pi * TONES[i] * n / 48000)) for n in range(48000 * TIME)))
            (tmp / f"mic{i}").write_bytes(pcm.tobytes())
            ours = "voice-client" in client
            # Speak for three seconds, the second client first. Two waits
            # pass in a frame.
            second = 120
            talk = f"set cl_voipSendTarget 0,1;wait {second * (11 - 9 * i)};+voiprecord;wait {second * 3};-voiprecord"
            args = [client] + ([game, tmp / f"client{i}", TIME] if ours else ["+set", "fs_homepath", tmp / f"client{i}"])
            args += [*common, "+set", "net_port", "0", "+set", "s_volume", "1", "+set", "s_musicvolume", "0",
                     # ioquake3 loses the part of a voice packet that its mixer
                     # is already past. Keep that short.
                     "+set", "s_mixPreStep", "0", "+set", "s_mixahead", "0.03",
                     "+set", "com_maxfps", "60", "+set", "com_maxfpsUnfocused", "0", "+set", "com_maxfpsMinimized", "0",
                     "+set", "r_fullscreen", "0", "+set", "r_mode", "-1", "+set", "r_customwidth", "96", "+set", "r_customheight", "72", "+set", "r_picmip", "5", "+set", "s_useOpenAL", "0",
                     "+set", "cl_renderer", "opengl1", "+set", "cl_voipGainDuringCapture", "1", "+set", "name", f"player{i}",
                     "+set", "activeAction", talk, "+connect", "127.0.0.1:" + port]
            run(f"client{i}", args, SDL_AUDIO_DRIVER="disk", SDL_AUDIODRIVER="disk",
                SDL_AUDIO_DISK_INPUT_FILE=str(tmp / f"mic{i}"), SDL_AUDIO_DISK_OUTPUT_FILE=str(tmp / f"heard{i}"))
            seen("ClientBegin", i + 1)
        time.sleep(13)
    finally:
        for proc in procs:
            proc.terminate()
        for proc in procs:
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
    good = True
    for i in range(len(clients)):
        raw = (tmp / f"heard{i}").read_bytes()
        logs[1 + i].seek(0)
        found = re.search(r"Writing to file .*format=S16LE channels=2 freq=(\d+)", logs[1 + i].read())
        rate = int(found.group(1))
        pcm = array.array("h", raw[:len(raw) // 4 * 4])[::8]
        rate //= 4  # enough for the tones
        step = rate // 10
        def turn(hz):
            return [level(pcm[at:at + step], rate, hz) for at in range(0, len(pcm) - step, step)]
        other, own = turn(TONES[1 - i]), turn(TONES[i])
        loud = [v for v in other if v > 4000]
        ok = 20 <= len(loud) <= 40 and max(own) < 2000
        good &= ok
        print(f"client {i} ({Path(clients[i]).name}): hears the other for {len(loud) / 10:.1f} s at {sum(loud) / max(1, len(loud)):.0f}, "
              f"itself at most {max(own):.0f}, {'good' if ok else 'BAD'}")
    if not good or os.environ.get("VERBOSE"):
        for log in logs:
            log.seek(0)
            text = log.read()
            print("----", log.name)
            print("\n".join(line for line in text.splitlines()[-400:] if re.search("voi|micro|error|capture|codec|connect|sound", line, re.I))[-2500:])
    sys.exit(not good)
