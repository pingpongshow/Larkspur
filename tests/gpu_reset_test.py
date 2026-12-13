#!/usr/bin/env python3
"""Everything on the GPU is lost; the same picture must come back."""
from rig import *
from PIL import Image, ImageChops
move(5, HEIGHT - 5); settle(); time.sleep(0.4); shot("before")
for i in range(5): check(f"reset {i + 1}", mdbg.send("gpu-reset").strip() == "ok"); time.sleep(0.15)
time.sleep(0.4); settle(); shot("after")
a, b = (Image.open(f"{OUT}/{n}.png").convert("RGB") for n in ("before", "after"))
check("the picture is the same", ImageChops.difference(a, b).getbbox() is None, ImageChops.difference(a, b).getbbox())
x, y, w, h = windows()[-1][:4]
drag((x + w / 2, y + 15), (x + w / 2 + 100, y + 45)); settle()
check("and windows still move", near(windows()[-1][:2], (x + 100, y + 30)), windows()[-1])
finish()
