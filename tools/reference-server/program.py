# SPDX-License-Identifier: GPL-2.0-or-later
"""Run from the repository root with an already built dedicated executable."""
import os
import signal
import subprocess
import tempfile
import time

with tempfile.TemporaryDirectory(prefix="empty game ") as root:
    cmd = ["build/iodinquake3", "+set", "fs_basepath", root,
           "+set", "net_ip", "127.0.0.1", "+set", "net_port", "0"]
    def start(*tail):
        return subprocess.Popen(cmd + list(tail), stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    with start() as p:
        out = p.communicate(b"echo last", timeout=15)[0]
        assert p.returncode == 0 and b"last" in out and b"Shutting down" in out, out

    with start("+map", "missing") as p:
        try:
            assert b"127.0.0.1" in p.stdout.readline()
            p.stdin.write(b"echo par")
            p.stdin.flush()
            time.sleep(0.15)
            p.stdin.write(b"tial\nquit\n")
            p.stdin.flush()
            p.wait(timeout=15)
            out = p.stdout.read()
            assert p.returncode == 0 and b"partial" in out and b"Shutting down" in out, out
        finally:
            if p.poll() is None:
                p.kill()

    with start("+set", "net_port", "65536") as p:
        out = p.communicate(timeout=15)[0]
        assert p.returncode != 0 and b"Cannot bind" in out, out

    if os.name == "posix":
        with start() as p:
            try:
                assert b"Listening" in p.stdout.readline()
                time.sleep(0.3)
                p.send_signal(signal.SIGINT)
                p.wait(timeout=10)
                assert p.returncode == 0 and b"Shutting down" in p.stdout.read()
            finally:
                if p.poll() is None:
                    p.kill()
print("program\tterminal\tok")
