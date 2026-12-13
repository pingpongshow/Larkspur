#!/usr/bin/env python3
"""Only takes pictures: the menu bar, its menus and Control Center. Needs SHELL_BAR=1 STATUS=1."""
from status_rig import *
def esc(): key(e.KEY_ESC); time.sleep(0.15); key(e.KEY_ESC); calm()
wait(lambda: part("Battery")); move(WIDTH / 2, HEIGHT / 2); calm(); shot("1-bar")
click(27, 12); time.sleep(0.5); shot("2-system-menu"); esc()
for i, x in enumerate((79, 133, 176, 287, 348)): click(x, 12); time.sleep(0.4); shot(f"3-menu-{i}"); esc()
for name in ("Control Center", "Battery", "Wi-Fi"):
    press_part(name); wait(lambda: name in window_names()); calm(); time.sleep(0.6); shot("4-" + name.lower().replace(" ", "-")); esc()
press_part(CLOCK); calm(); time.sleep(0.6); shot("5-clock"); esc()
finish()
