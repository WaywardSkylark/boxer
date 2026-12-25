# SPDX-License-Identifier: GPL-2.0-or-later
"""Check the paired frame IDs and summarize milliseconds by renderer."""
import re
import statistics
import sys
from pathlib import Path

prefix = Path(sys.argv[1])


def costs(suffix):
    rows = {}
    for line in prefix.with_suffix(suffix).read_text(errors="replace").splitlines():
        if not line.startswith("cost\t"):
            continue
        _, index, cpu, gpu, wall = line.split()
        if int(index) in rows or float(gpu) <= 0:
            raise ValueError(line)
        rows[int(index)] = tuple(map(float, (cpu, gpu, wall)))
    return rows


gl = costs(".gl")
vk = costs(".timing")
if not gl or gl.keys() != vk.keys():
    raise ValueError("Unpaired timings")
validation = prefix.with_suffix(".validation").read_text(errors="replace")
if re.search(r"validation (error|warning)|VUID-|unreleased|submission buffer full", validation, re.I):
    raise ValueError("Renderer diagnostics in validation log")
summary = re.search(r"Frames (\d+) missing registrations (\d+)", validation)
if not summary or summary[2] != "0":
    raise ValueError("Incomplete replay or missing registrations")
for index in range(5, int(summary[1]) + 1, 10):
    for suffix in (".gl.png", ".png", ".diff.png"):
        if not Path(f"{prefix}-{index:03d}{suffix}").is_file():
            raise ValueError(f"Incomplete image comparison at {index}")
print(prefix.name, len(gl), "paired frames, CPU / GPU / elapsed ms")
for label, data in [("renderergl1", gl), ("Vulkan", vk)]:
    values = list(zip(*data.values()))
    for stat in [statistics.median, statistics.mean]:
        print(label, stat.__name__, " / ".join(f"{stat(v):.3f}" for v in values))
