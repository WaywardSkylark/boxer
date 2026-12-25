# SPDX-License-Identifier: GPL-2.0-or-later
"""Compare 8-bit display RGB at matching pixel coordinates."""
from pathlib import Path
import os
import sys
from PIL import Image, ImageChops, ImageStat

SIZE = (1920, 1080) if os.getenv("VIEW_HD") else (960, 600)
PIXELS = SIZE[0] * SIZE[1]
base = Path(sys.argv[1])
if len(sys.argv) > 2:
    ref = Image.open(sys.argv[2]).convert("RGB")
else:
    raw = base.with_suffix(".bgr")
    if raw.stat().st_size != PIXELS * 3:
        raise SystemExit(f"Expected a {SIZE} BGR capture")
    ref = Image.frombytes("RGB", SIZE, raw.read_bytes(), "raw", "BGR", 0, -1)
    raw.unlink()
ref.save(base.with_suffix(".gl.png"))
viewer = Image.open(base.with_suffix(".png")).convert("RGB")
if ref.size != SIZE or viewer.size != SIZE:
    raise SystemExit(f"Expected two {SIZE} captures, got {ref.size} and {viewer.size}")
diff = ImageChops.difference(ref, viewer)
diff.save(base.with_suffix(".diff.png"))
stats = ImageStat.Stat(diff)
r, g, b = diff.split()
counts = ImageChops.lighter(ImageChops.lighter(r, g), b).histogram()
mae = sum(stats.mean) / 3
within = sum(counts[:9]) / PIXELS
print(f"{base.name} MAE={mae:.3f} RMSE={(sum(stats.sum2)/(PIXELS*3))**0.5:.3f} "
      f"within8={within:.2%} max={max(c[1] for c in stats.extrema)}")
# The 4:2:0 lava texture fills this view. See the decoder comparison
# in the fullscreen quality notes. Keep the per-channel tolerance at 8.
lava = SIZE == (1920, 1080) and base.name in {
    "menu-best-lava", "max-lava", "max-aniso-lava",
}
coverage, limit = (0.965, 1.4) if lava else (0.985, 1.0)
if within < coverage or mae > limit:
    raise SystemExit(f"Image comparison failed (requires within8 >= {coverage:.1%} and MAE <= {limit:.1f})")
