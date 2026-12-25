# SPDX-License-Identifier: GPL-2.0-or-later
"""Relink the local CMake GL1 build with simulated fullscreen gamma support."""
from pathlib import Path
import os
import shlex
import subprocess
import sys

src = Path(os.environ["REF"]).resolve() / "code/renderergl1"
build = Path(os.environ["IOQ_BIN"]).resolve().parent
target = build / "CMakeFiles/renderer_opengl1.dir"
out = Path(sys.argv[1]).resolve()
image = (src / "tr_image.c").read_text()
# Keep R_SetColorMappings and RB_TakeVideoFrameCmd's R_GammaCorrect intact.
# The latter applies the table once, before the AVI callback sees the pixels.
for old, new in (
    ("tr.overbrightBits = r_overBrightBits->integer;", """
    glConfig.isFullscreen = qtrue;
    glConfig.deviceSupportsGamma = qtrue;
    tr.overbrightBits = r_overBrightBits->integer;"""),
    ("GLimp_SetGamma( s_gammatable, s_gammatable, s_gammatable );",
     'ri.Printf(PRINT_ALL, "Capture gamma %d %d %d overbright %d\\n", '
     's_gammatable[0], s_gammatable[64], s_gammatable[255], tr.overbrightBits);'),
):
    if image.count(old) != 1:
        raise SystemExit("Unexpected GL1 color mapping source")
    image = image.replace(old, new)
(out / "tr_image.c").write_text(image)
flags = []
for line in (target / "flags.make").read_text().splitlines():
    if line.startswith(("C_DEFINES =", "C_INCLUDES =", "C_FLAGS =")):
        flags.extend(shlex.split(line.split("=", 1)[1]))
link = shlex.split((target / "link.txt").read_text())
link = [s.replace("-flto=auto", "-flto=2") for s in link
        if not s.startswith("-Wl,--dependency-file=")]
obj = str(out / "tr_image.o")
link[link.index("CMakeFiles/renderer_opengl1.dir/code/renderergl1/tr_image.c.o")] = obj
link[link.index("-o")+1] = str(out / "fullscreen.so")
subprocess.run([link[0], *flags, "-I", str(src), "-c", str(out / "tr_image.c"), "-o", obj],
               cwd=build, check=True)
subprocess.run(link, cwd=build, check=True)
