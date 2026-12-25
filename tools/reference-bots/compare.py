"""Compare each installed bot script with the includes visible in its pak."""
import os
from pathlib import Path
import subprocess
import sys
import zipfile


def run(exe, data):
    return subprocess.run(["build/bots/" + exe], input=data, stdout=subprocess.PIPE,
                          check=True, timeout=60).stdout


def compare(label, files, targets):
    # Reference lookup needs the full overlay. Emit only the new versions.
    names = sorted(targets) + sorted(files.keys() - targets)
    data = f"{len(targets)}\n".encode() + b"".join(
        f"{name} {len(files[name])}\n".encode() + files[name] for name in names)
    ai = os.getenv("BOT_AI")
    ref = run("c-ai" if ai else "reference", data)
    port = run("odin-ai" if ai else "port", data)
    records = ref.count(b"\n") - (0 if ai else 4 * len(targets))
    if not ai:
        print(label, len(targets), "scripts,", records, "tokens,",
              ref.count(b"\nerror\n"), "errors", flush=True)
    if ref != port:
        current = b"first record"
        for a, b in zip(ref.splitlines(), port.splitlines()):
            if a.startswith((b"pc ", b"raw ", b"char ", b"weights ", b"chat ")):
                current = a
            if a != b:
                print("First mismatch in", current, "reference", a[:80], "port", b[:80])
                break
    with os.fdopen(os.memfd_create("bot-tokens"), "w+b") as expected:
        expected.write(ref)
        expected.seek(0)
        fd = expected.fileno()
        subprocess.run(["cmp", f"/dev/fd/{fd}", "-"], pass_fds=(fd,), input=port, check=True)
    return records


files = {}
total = versions = 0
for archive in sorted((Path(sys.argv[1]) / "baseq3").glob("pak*.pk3")):
    targets = set()
    with zipfile.ZipFile(archive) as z:
        for path in z.namelist():
            name = path.lower()
            if name.startswith("botfiles/") and name.endswith((".c", ".h")):
                files[name[9:]] = z.read(path)
                targets.add(name[9:])
    if targets and not os.getenv("BOT_AI"):
        last = targets
        total += compare(archive.name, files, targets)
        versions += len(targets)
assert files
if os.getenv("BOT_AI"):
    print(compare("ai", files, files.keys()), "AI records matched")
    sys.exit(0)
if last != files.keys():
    compare("active", files, files.keys())
print(versions, "installed versions,", total, "tokens matched")
