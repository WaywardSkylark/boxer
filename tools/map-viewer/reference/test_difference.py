# SPDX-License-Identifier: GPL-2.0-or-later
"""Check the exit status used by views.sh and frames.sh."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from PIL import Image

with TemporaryDirectory() as folder:
    base = Path(folder) / "view"
    ref = Path(folder) / "ref.png"
    size = (960, 600)
    Image.new("RGB", size).save(ref)
    # Low mean with too many outliers, uniform bias, and a cropped frame.
    for dims, value, rows, passes in [(size, 0, 600, True), (size, 10, 12, False),
                                       (size, 2, 600, False), ((959, 600), 0, 600, False)]:
        sample = Image.new("RGB", dims)
        sample.paste((value,) * 3, (0, 0, dims[0], rows))
        sample.save(base.with_suffix(".png"))
        result = subprocess.run([sys.executable, Path(__file__).with_name("difference.py"),
                                 base, ref], capture_output=True, text=True)
        if (result.returncode == 0) != passes or (not passes and
                ("comparison failed" if dims == size else "Expected two") not in result.stderr):
            raise SystemExit(f"Unexpected comparison result for {dims}, {value}: {result}")
