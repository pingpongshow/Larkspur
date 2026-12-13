#!/usr/bin/env python3
"""Measures the pointer as drawn on screen; it must be whole and the same size at every scale."""
from rig import *

x, y, *_ = windows()[-1]

def drawn_at(px, py, reach=40):
    """The box of dark pixels the pointer adds around its tip, in points."""
    move(WIDTH - 20, HEIGHT - 20); time.sleep(0.3); w, h, before = mdbg.pixels()
    move(px, py); time.sleep(0.3); _, _, after = mdbg.pixels()
    hits = []
    for row in range(max(0, int((py - reach) * SCALE)), min(h, int((py + reach) * SCALE))):
        for col in range(max(0, int((px - reach) * SCALE)), min(w, int((px + reach) * SCALE))):
            i = (row * w + col) * 3
            if before[i] - after[i] > 100: hits.append((col / SCALE - px, row / SCALE - py))
    if not hits: return (0, 0, 0, 0)
    xs, ys = zip(*hits); one = 1 / SCALE
    return tuple(round(v, 1) for v in (min(xs), min(ys), max(xs) + one, max(ys) + one))

got = drawn_at(x + 60, y + 288)
check("the arrow is whole", near(got, (0.5, 0.5, 13.2, 20.6), 1.2), got)
got = drawn_at(x + 230, y + 154)
check("the text cursor is whole", near(got, (-3.6, -9.1, 3.6, 9.1), 1.2), got)
shot("text-cursor")
finish()
