#!/usr/bin/env python3
"""Menus of an app we did not write (weston-terminal)."""
from rig import *

def popups(): time.sleep(0.25); return int(mdbg.send("popups"))
def right_click(x, y):
    move(x, y); time.sleep(0.05)
    for down in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, down); mouse.syn(); time.sleep(0.05)

w = windows()
check("the app opened", len(w) == 1, w)
x, y, width, height = w[0][:4]
right_click(x + 200, y + 150); check("right-click opens a menu", popups() == 1, popups())
shot("1-menu")
click(WIDTH - 30, HEIGHT - 30); check("a click on the desktop closes it", popups() == 0, popups())
click(x + 200, y + 12)
right_click(x + 200, y + 150); check("and it opens again", popups() == 1, popups())
click(x + 40, y + height - 40); check("a click elsewhere in the app closes it", popups() == 0, popups())
right_click(x + 200, y + 150); popups(); key(CMD, e.KEY_M); settle()
check("minimising closes the menu", popups() == 0 and windows()[-1][4] == "minimized", windows())
m = windows()[-1]; time.sleep(0.2); shot("2-minimized"); click(m[0] + m[2] / 2, m[1] + m[3] / 2); settle()
check("restored", windows()[-1][4] == "normal" and near(windows()[-1][:4], w[0][:4]), windows())
right_click(x + 200, y + 150); popups(); key(CTRL, CMD, e.KEY_F); settle()
check("full screen closes the menu", popups() == 0 and windows()[-1][4] == "fullscreen", windows())
key(CTRL, CMD, e.KEY_F); settle(); check("and back", near(windows()[-1][:4], w[0][:4]), windows())
# The app closes this one itself; the pointer has not moved when we click again.
right_click(x + 200, y + 150); popups(); key(e.KEY_ESC); closed = popups()
if closed: move(x + 230, y + 183); time.sleep(0.1); press(True); time.sleep(0.05); press(False); closed = popups()
check("choosing an item closes the menu", closed == 0, closed)
drag((x + 200, y + 12), (x + 260, y + 60)); check("its own title bar drags it", near(windows()[-1][:2], (x + 60, y + 48)), windows())
finish()
