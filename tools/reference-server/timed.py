# SPDX-License-Identifier: GPL-2.0-or-later
"""Hold a pure loopback server open for a stock client, then send quit."""
import argparse
from pathlib import Path
import subprocess
import threading
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("root", help="installation containing baseq3")
parser.add_argument("seconds", type=int, help="running time after map startup")
parser.add_argument("--port", type=int, default=27960)
args = parser.parse_args()
if args.seconds <= 0 or not 1 <= args.port <= 65535:
    parser.error("expected positive seconds and a port from 1 to 65535")

binary = Path(__file__).resolve().parents[2] / "build" / "iodinquake3"
cmd = [binary, "+set", "dedicated", "1", "+set", "fs_basepath", args.root, "+set", "net_ip", "127.0.0.1",
       "+set", "net_port", str(args.port), "+set", "sv_pure", "1",
       "+set", "g_log", "", "+map", "q3dm17"]
ready = threading.Event()
failed = threading.Event()


def relay():
    for line in server.stdout:
        print(line, end="", flush=True)
        if "Running map q3dm17" in line:
            ready.set()
        if "Server dropped" in line or "Can't find map" in line:
            failed.set()
            ready.set()
    if not ready.is_set():
        failed.set()
        ready.set()


with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                      stderr=subprocess.STDOUT, text=True, errors="replace") as server:
    reader = threading.Thread(target=relay)
    reader.start()
    try:
        if not ready.wait(60) or failed.is_set():
            raise SystemExit("map did not start")
        end = time.monotonic() + args.seconds
        while time.monotonic() < end:
            print("status", file=server.stdin, flush=True)
            if failed.wait(max(0, min(3, end - time.monotonic()))) or server.poll() is not None:
                raise SystemExit("server stopped early")
    finally:
        if server.poll() is None:
            print("quit", file=server.stdin, flush=True)
        code = server.wait()
        reader.join()
    raise SystemExit(code)
