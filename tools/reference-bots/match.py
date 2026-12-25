# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare stock qagame decisions in two fixed-step dedicated servers."""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
level = sys.argv[2] if len(sys.argv)>2 else "q3dm1"
if level not in ("q3dm1", "q3dm17"):
    raise SystemExit("expected q3dm1 or q3dm17")
binary = Path("build/bots/match")
ded = Path(__file__).with_name("ded.py")


def play(label, args):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            text=True, errors="replace", timeout=240)
    lines = result.stdout.splitlines() + result.stderr.splitlines()
    if result.returncode:
        print("\n".join(lines[-30:]))
        result.check_returncode()
    samples = [line.split()[1:] for line in lines if line.startswith("sample ")]
    inputs = [line for line in lines if line.startswith("input ")]
    if len(samples) != 24 or len(inputs) != 24000:
        raise ValueError(f"{label}: received {len(samples)} samples and {len(inputs)} inputs")
    # Only Odin continues into a second map. The reference logs to stderr.
    end = next((i for i, line in enumerate(lines) if line.startswith("port cpu seconds")), len(lines))
    events = {tag: sum(line.startswith(tag) for line in lines[:end])
              for tag in ("Item:", "Kill:", "say:")}
    print(label, "events", events)
    if not all(events.values()):
        raise ValueError(f"{label}: missing match events")
    for row in samples[-4:]:
        if row[0] != "300000" or int(row[3]) < 2 or int(row[4]) == 0 or row[5] != "6000":
            raise ValueError(f"{label}: inactive bot {row}")
        print(label, "score, moving frames, attack frames, inputs", *row[2:6])
    for line in lines:
        if "cpu seconds" in line or line.startswith(("outstanding", "restart,", "q3dm17")):
            print(label, line)
    return samples, inputs


port = play("Odin", [binary, root, "300", "timed", level])
tracked = play("tracked", [binary, root, "300", "tracked", level])
if port != tracked:
    raise ValueError("allocation tracking changed the run")
# Keep the unmodified io botlib on the control map.
steering = ["--id-steering"] if level == "q3dm17" else []
label = "ioq3ded with id jump steering" if steering else "ioq3ded"
ref = play(label, [sys.executable, ded, root, level, *steering])
for actual, expected in zip(port[1], ref[1]):
    if actual != expected:
        raise ValueError(f"{level}: first differing command, Odin {actual}, {label} {expected}")
for actual, expected in zip(port[0], ref[0]):
    if actual != expected:
        raise ValueError(f"{level}: first differing sample, Odin {actual}, {label} {expected}")
print(level, "all 6000 frames of commands and all samples agree")
