#!/usr/bin/env python3
"""A pen is the pointer: it moves it while it hovers, its tip clicks, its button opens menus.
Expects the Gallery's browser page."""
from rig import *
from touchscreen import Pen

pen = Pen(WIDTH, HEIGHT)
def last(prefix): time.sleep(0.15); return value(prefix) or ""
def popups(): time.sleep(0.3); return int(mdbg.send("popups"))
def pointer(): return tuple(round(float(v)) for v in mdbg.send("pointer").split()[:2])
X, Y, W, H = windows()[-1][:4]
def row(n): return (X + 300, Y + 89 + 24 * n)

pen.hover(400, 300)
check("hovering moves the pointer", abs(pointer()[0] - 400) <= 1 and abs(pointer()[1] - 300) <= 1, pointer())
pen.tap(*row(2)); check("its tip clicks", last("files: ") == "1 File 3", last("files: "))
pen.press_button(*row(3)); check("its button opens the menu", popups() == 1); shot("1-menu")
key(e.KEY_ESC); time.sleep(0.2)
pen.leave()
finish()
