#!/usr/bin/env python3
"""Fingers on rows, menus, the divider, the toolbar and the title bar.
Expects the Gallery's browser page."""
from rig import *
from touchscreen import Touchscreen

screen = Touchscreen(WIDTH, HEIGHT)
def last(prefix): time.sleep(0.15); return value(prefix) or ""
def popups(): time.sleep(0.3); return int(mdbg.send("popups"))
X, Y, W, H = windows()[-1][:4]
def at(x, y): return (X + x, Y + y)
def row(n): return at(300, 89 + 24 * n)

# --- Taps
screen.tap(*row(2)); check("a tap selects a row", last("files: ") == "1 File 3", last("files: "))
screen.double_tap(*row(1)); check("two taps open it", last("open: ") == "File 2", last("open: "))
screen.tap(*at(582, 26)); check("a tap on a button in the title bar", last("tool: ") == "icons", last("tool: "))

# --- Holding a finger asks for the menu, as a right click does
screen.hold(*row(3)); check("a finger held on a row opens its menu", popups() == 1); shot("1-held")
check("and selects the row", last("files: ") == "1 File 4", last("files: "))
x, y = row(3); screen.tap(x + 30, y + 14)
check("a tap chooses from the menu", popups() == 0 and last("menu: ") == "open 1", (popups(), last("menu: ")))
screen.hold(*row(4)); time.sleep(0.2); screen.tap(*at(W - 60, H - 30))
check("a tap elsewhere only closes the menu", popups() == 0 and last("menu: ") == "open 1", last("menu: "))
screen.two_finger_tap(*row(5)); check("two fingers tapping open it too", popups() == 1)
key(e.KEY_ESC); time.sleep(0.2)

# --- Moving fingers
n = len(log())
screen.swipe(row(8), row(1), seconds=0.5, rest=0.2)
check("a finger scrolls the list instead of selecting", not any(l.startswith("files:") for l in log()[n:]), log()[n:])
screen.swipe(at(180, 300), at(260, 300), seconds=0.5)
check("the line between the parts follows a finger", last("split: ") in ("259", "260", "261"), last("split: ")); shot("2-split")
screen.swipe(at(260, 300), at(180, 300), seconds=0.5)

# --- The window server's own: the title bar
before = windows()[-1][:2]
screen.swipe(at(400, 14), at(300, 74), seconds=0.5)
after = windows()[-1][:2]
check("a finger drags the window by its title bar", near(after, (before[0] - 100, before[1] + 60), 3), (before, after))
X, Y = after
screen.double_tap(*at(400, 14)); time.sleep(0.6)
check("two taps on it zoom the window", windows()[-1][2] > W + 100, windows()[-1]); shot("3-zoomed")
finish()
