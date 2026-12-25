# SPDX-License-Identifier: GPL-2.0-or-later
"""Check the pixels affected by a graphics setting on either renderer."""
import sys
from PIL import Image, ImageChops


def read(path, suffix):
    return Image.open(path + suffix).convert("RGB")


def error(a, b):
    r, g, b = ImageChops.difference(a, b).split()
    return ImageChops.lighter(ImageChops.lighter(r, g), b)


def changed(base, variant, suffix):
    return error(read(base, suffix), read(variant, suffix)).point([0] + [255] * 255)


def compare(base, variant):
    vk = changed(base, variant, ".png")
    gl = changed(base, variant, ".gl.png")
    mask = ImageChops.lighter(vk, gl)
    diff = error(read(variant, ".png"), read(variant, ".gl.png"))
    counts = diff.histogram(mask)
    total, bad = sum(counts), sum(counts[9:])
    print(f"{variant} changed Vulkan={vk.histogram()[255]} GL1={gl.histogram()[255]} "
          f"over8={bad}/{total} ({bad/max(total, 1):.2%})")
    if not vk.getbbox() or not gl.getbbox():
        raise SystemExit("Setting had no visible effect")
    if bad > total * 0.03:
        raise SystemExit("More than 3% of changed pixels differ by over 8")


if __name__ == "__main__":
    if sys.argv[1] == "--gamma":
        # With hardware gamma disabled GL1 only brightens textures. Apply
        # display gamma to the fully composed control at unit gamma instead.
        lut = [round(255 * (i / 255) ** (1 / 1.6)) for i in range(256)]
        read(sys.argv[2], ".gl.png").point(lut * 3).save(sys.argv[3])
    else:
        compare(*sys.argv[1:])
