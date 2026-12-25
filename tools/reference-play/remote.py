# SPDX-License-Identifier: GPL-2.0-or-later
"""Run the browser and client against a local protocol 71 reference server."""
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

game, server = sys.argv[1:]
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp) / "client"
    home.mkdir()
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    env = dict(os.environ, HOME=tmp, SDL_AUDIO_DRIVER="dummy")
    args = [server, "+set", "fs_basepath", game, "+set", "fs_homepath", tmp,
            "+set", "net_ip", "127.0.0.1", "+set", "net_port", port,
            "+set", "net_enabled", "1", "+set", "dedicated", "1",
            "+set", "sv_pure", "1", "+set", "sv_reconnectlimit", "0",
            "+set", "bot_enable", "0", "+map", "q3dm1"]
    with subprocess.Popen(args, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as proc:
        try:
            time.sleep(2)
            assert proc.poll() is None
            subprocess.run(["build/play-test", game, home, home / "trace",
                            "remote", "127.0.0.1:" + port], check=True, env=env, timeout=60)
            assert b'seta test_saved "yes"' in (home / "baseq3/q3config.cfg").read_bytes()
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
