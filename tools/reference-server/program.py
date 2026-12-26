# SPDX-License-Identifier: GPL-2.0-or-later
"""Run from the repository root with an already built dedicated executable."""
import os
from pathlib import Path
import sys
import signal
import subprocess
import tempfile
import time

with tempfile.TemporaryDirectory(prefix="empty game ") as root:
    cmd = ["build/iodinquake3", "+set", "dedicated", "1", "+set", "fs_basepath", root,
           "+set", "net_ip", "127.0.0.1", "+set", "net_port", "0"]
    def start(*tail):
        return subprocess.Popen(cmd + list(tail), stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    broken = Path(root, "baseq3", "maps", "broken.bsp")
    broken.parent.mkdir(parents=True)
    broken.write_bytes(b"bad")
    # Each file can change the same value. Startup settings win last.
    with tempfile.TemporaryDirectory() as profile:
        home = Path(profile, "baseq3")
        home.mkdir()
        for directory, name, marker in ((broken.parent.parent, "default", "defaults"),
                                        (home, "q3config", "saved"), (home, "autoexec", "auto")):
            (directory / (name + ".cfg")).write_text(f"echo marker-{marker}\nset limit {marker}\n")
        for mode in ([], ["+safe"], ["+cvar_restart"]):
            with start("+set", "fs_homepath", profile, "+set", "limit", "override",
                       *mode, "+limit", "+quit") as p:
                out = p.communicate(timeout=15)[0]
                expected = [b"marker-defaults", b"marker-auto"]
                if not mode:
                    expected.insert(1, b"marker-saved")
                assert [line.strip() for line in out.splitlines() if line.startswith(b"marker-")] == expected, out
                assert p.returncode == 0 and b"override" in out, out
    (broken.parent.parent / "default.cfg").unlink()
    with start("+map", "broken") as p:
        try:
            assert b"127.0.0.1" in p.stdout.readline()
            p.stdin.write(b"echo par")
            p.stdin.flush()
            time.sleep(0.15)
            p.stdin.write(b"tial\nquit\n")
            p.stdin.flush()
            p.wait(timeout=15)
            out = p.stdout.read()
            assert b"Server dropped" in out, out
            assert p.returncode == 0 and b"partial" in out and b"Shutting down" in out, out
        finally:
            if p.poll() is None:
                p.kill()

    with start("+set", "net_port", "65536") as p:
        out = p.communicate(timeout=15)[0]
        assert p.returncode != 0 and b"Cannot bind" in out, out

    if os.name == "posix":
        for sig in (signal.SIGINT, signal.SIGTERM):
            p = start()
            try:
                assert b"Listening" in p.stdout.readline()
                p.stdin.write(b"echo last")
                p.stdin.close()
                assert b"last" in p.stdout.readline()
                p.send_signal(sig)
                p.wait(timeout=10)
                assert p.returncode == 0 and b"Shutting down" in p.stdout.read()
            finally:
                if p.poll() is None:
                    p.kill()
                p.wait()
                p.stdout.close()
print("program\tterminal\tok")

# Optional installed-map test. Use a real socket and keep stdin partially
# filled while checking that the frame loop still services datagrams.
if len(sys.argv) == 2:
    import socket

    def server_endpoint(p):
        # Config scripts can print before the socket opens.
        for line in p.stdout:
            if line.startswith(b"Listening on "):
                assert line.startswith(b"Listening on 127.0.0.1:"), line
                return ("127.0.0.1", int(line.rsplit(b":", 1)[1]))
            assert b"Server dropped" not in line, line
        raise AssertionError("server exited before listening")

    cmd = ["build/iodinquake3", "+set", "dedicated", "1", "+set", "fs_basepath", sys.argv[1],
           "+set", "g_log", "", "+set", "net_ip", "127.0.0.1",
           "+set", "net_port", "0", "+map", "q3dm17"]
    with start() as p, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
        try:
            client.bind(("127.0.0.1", 0))
            client.settimeout(15)
            endpoint = server_endpoint(p)
            p.stdin.write(b"stat")
            p.stdin.flush()
            for name in [b"getinfo", b"getstatus"]:
                client.sendto(b"\xff" * 4 + name + b" test", endpoint)
                data, source = client.recvfrom(16384)
                assert source == endpoint and b"q3dm17" in data and b"test" in data
            p.stdin.write(b"us\nmap_restart 0\n")
            p.stdin.flush()
            time.sleep(0.5)
            out = p.communicate(b"devmap q3dm1\nkillserver\nstatus\nquit\n", timeout=30)[0]
            assert p.returncode == 0 and b"map: q3dm17" in out
            assert b"Restarted map q3dm17" in out and b"Running map q3dm1" in out
            assert b"Server is not running." in out and b"Server dropped" not in out
        finally:
            if p.poll() is None:
                p.kill()
    print("program\tudp\tok")

    with start() as p, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
        try:
            old = server_endpoint(p)
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
                probe.bind(("127.0.0.1", 0))
                dest = probe.getsockname()
            assert old != dest
            p.stdin.write(f"set net_port {dest[1]}\nnet_restart\n".encode())
            p.stdin.flush()
            client.settimeout(0.25)
            for _ in range(60):
                client.sendto(b"\xff"*4+b"getinfo rebound", dest)
                try:
                    data, source = client.recvfrom(16384)
                    break
                except (TimeoutError, ConnectionResetError, socket.timeout):
                    time.sleep(0.05)
            else:
                raise AssertionError("No reply on the new port")
            assert source == dest and b"q3dm17" in data and b"rebound" in data
            p.communicate(b"quit\n", timeout=10)
            assert p.returncode == 0
        finally:
            if p.poll() is None:
                p.kill()
    print("program\tnet_restart\tok")

    if os.name == "posix":
        with start() as p, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as client:
            try:
                client.bind(("127.0.0.1", 0))
                client.settimeout(15)
                endpoint = server_endpoint(p)
                # The final unterminated command only executes once EOF is seen.
                p.stdin.write(b"echo input-ended")
                p.stdin.close()
                for line in p.stdout:
                    if b"input-ended" in line:
                        break
                else:
                    raise AssertionError("server exited at EOF")
                client.sendto(b"\xff" * 4 + b"getinfo after-eof", endpoint)
                data, source = client.recvfrom(16384)
                assert source == endpoint and b"after-eof" in data and b"q3dm17" in data
                p.send_signal(signal.SIGINT)
                p.wait(timeout=15)
                assert p.returncode == 0 and b"Shutting down" in p.stdout.read()
            finally:
                if p.poll() is None:
                    p.kill()
        print("program\teof-udp\tok")
