#!/usr/bin/env python3
"""Title bars that the server draws. Expects the terminal foot."""
from rig import *
def top(): return windows()[-1]
def near_frame(f): return near(top()[:4], f, 12)   # a terminal resizes by whole letters

X, Y, W, H = top()[:4]
check("the terminal has a title bar", mdbg.send("bar").strip() == "38", mdbg.send("bar")); shot("1-open")
move(X + 20, Y + 19); time.sleep(0.2); shot("2-hovered")
drag((X + W // 2, Y + 15), (X + W // 2 + 150, Y + 75)); settle(); check("dragging the bar moves the window", near(top()[:2], (X + 150, Y + 60)), top())
X, Y = X + 150, Y + 60
click(X + W // 2, Y + 15, 2); settle(); time.sleep(0.4); check("a double click zooms", top()[4] == "zoomed", top()); shot("3-zoomed")
check("to the whole screen, bar included", near(top()[:4], (0, 0, WIDTH, HEIGHT), 16), top())
click(60, 19); settle(); time.sleep(0.4); check("the green button brings it back", top()[4] == "normal" and near_frame((X, Y, W, H)), top())
X, Y, W, H = top()[:4]
press(False); move(X + 20, Y + 19); press(True); move(X + 200, Y + 200); press(False); time.sleep(0.3)
check("leaving the red button before letting go does nothing", len(windows()) == 1)
drag((X + W + 1, Y + H + 1), (X + W + 120, Y + H + 90)); settle(); time.sleep(0.3)
check("a corner resizes it", near_frame((X, Y, W + 120, H + 90)), top()); shot("4-resized")
key(CTRL, CMD, e.KEY_F); settle(); time.sleep(0.5); check("full screen has no bar", mdbg.send("bar").strip() == "0" and top()[4] == "fullscreen", top()); shot("5-fullscreen")
key(CTRL, CMD, e.KEY_F); settle(); time.sleep(0.5); check("and back", mdbg.send("bar").strip() == "38" and near_frame((X, Y, W + 120, H + 90)), top())
type_text("echo typed"); time.sleep(0.2); shot("6-typed")
click(X + 40, Y + 19); settle(); time.sleep(0.5); check("the yellow button minimises", top()[4] == "minimized", top()); shot("7-minimised")
click(WIDTH / 2, HEIGHT - 45); settle(); time.sleep(0.4); check("and it comes back", top()[4] == "normal", top())
click(X + 20, Y + 19); time.sleep(0.8); check("the red one closes", len(windows()) == 0, windows())
stats("title bar")
finish()
