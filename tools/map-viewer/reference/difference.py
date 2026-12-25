# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare 8-bit display RGB at matching pixel coordinates."""
from pathlib import Path
import sys
from PIL import Image, ImageChops, ImageStat

base = Path(sys.argv[1])
if len(sys.argv) > 2:
    ref = Image.open(sys.argv[2]).convert("RGB")
else:
    raw = base.with_suffix(".bgr")
    ref = Image.frombytes("RGB", (960, 600), raw.read_bytes(), "raw", "BGR", 0, -1)
    raw.unlink()
ref.save(base.with_suffix(".gl.png"))
viewer = Image.open(base.with_suffix(".png")).convert("RGB")
diff = ImageChops.difference(ref, viewer)
diff.save(base.with_suffix(".diff.png"))
stats = ImageStat.Stat(diff)
r, g, b = diff.split()
counts = ImageChops.lighter(ImageChops.lighter(r, g), b).histogram()
print(f"{base.name} MAE={sum(stats.mean)/3:.3f} RMSE={(sum(stats.sum2)/(960*600*3))**0.5:.3f} "
      f"within8={sum(counts[:9])/(960*600):.2%} max={max(c[1] for c in stats.extrema)}")
