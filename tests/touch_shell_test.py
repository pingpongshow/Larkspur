#!/usr/bin/env python3
"""Fingers on what the system shows, and two fingers that pinch.
Expects the menu bar (SHELL_BAR=1) and the Gallery's scrolling page."""
from rig import *
from touchscreen import Touchscreen

screen = Touchscreen(WIDTH, HEIGHT)
def popups(): time.sleep(0.3); return int(mdbg.send("popups"))
X, Y, W, H = windows()[-1][:4]

# --- Two fingers spreading apart zoom in, as on a trackpad.
screen.pinch((X + 120, Y + 200), 80, 200)
zoom = float(value("Line zoom: ") or 0)
check("spreading two fingers zooms in", 1.6 < zoom < 3.2, zoom)
screen.pinch((X + 120, Y + 200), 200, 80)
check("and pinching them zooms out again", 0.8 < float(value("Line zoom: ") or 0) < 1.3, value("Line zoom: "))

# --- The menu bar
screen.tap(136, 12)
check("a tap on a menu in the menu bar opens it", popups() == 1); shot("1-menu")
screen.tap(WIDTH / 2, HEIGHT / 2 - 40)
check("a tap elsewhere closes it", popups() == 0)

# --- The Dock: a tap on the app's icon brings it back from behind the desktop.
def key_window(): return mdbg.send("focus").splitlines()[0]
screen.tap(WIDTH - 200, HEIGHT / 2 - 40); time.sleep(0.6)
check("a tap on the desktop gives it the keyboard", key_window() == "key=none", key_window())
# The Dock of the tests holds six apps, then the line, a document and the Trash, in the middle of
# the screen; Gallery's icon is the last of the apps, 53 points apart, at the bottom of the screen.
screen.tap(WIDTH / 2 + 71, HEIGHT - 38); time.sleep(0.6)
check("a tap on its icon in the Dock brings the app forward", key_window() == "key=Scrolling", key_window()); shot("2-dock")
finish()
