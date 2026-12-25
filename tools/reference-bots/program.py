# SPDX-License-Identifier: GPL-2.0-or-later
"""Exercise the dedicated process through the same stdin commands an operator uses."""
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(sys.argv[1]).resolve()
exe = Path(sys.argv[2] if len(sys.argv)>2 else "build/iodinquake3").resolve()
with tempfile.TemporaryDirectory() as home:
    args = [exe, "+set", "dedicated", "1", "+set", "fs_basepath", root, "+set", "fs_homepath", home,
            "+set", "net_ip", "127.0.0.1", "+set", "net_port", "0",
            "+set", "g_log", "", "+map", "q3dm1", "+addbot", "sarge", "4"]
    commands = "status\nkick allbots\nstatus\nquit\n"
    result = subprocess.run(args, input=commands, text=True, errors="replace", cwd=home,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    before, sep, after = result.stdout.partition("map: q3dm1")
    first, sep2, second = after.partition("map: q3dm1")
    if (result.returncode or not sep or not sep2 or "Sarge" not in first or "bot " not in first
            or "Sarge" in second or "Server dropped" in result.stdout or "Shutting down" not in second):
        print(result.stdout[-1200:])
        raise SystemExit("dedicated bot command check failed")
    print("dedicated addbot, status and kick allbots passed")
