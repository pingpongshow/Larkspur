#!/usr/bin/env python3
"""The input method dies while in use. Typing must go on, and it must come back."""
import subprocess
from rig import *
def pid():
    r = subprocess.run(["pgrep", "-n", "-x", "fcitx5"], capture_output=True, text=True); return r.stdout.strip()
def kill(): subprocess.run(["kill", "-SEGV", pid()])
def wait(f, s=8):
    end = time.time() + s
    while time.time() < end and not f(): time.sleep(0.1)
    return f()
wait(pid); time.sleep(5)
x, y, *_ = windows()[-1]
click(x + 130, y + 154); time.sleep(0.3); key(CTRL, e.KEY_SPACE); time.sleep(0.3); type_text("ni"); time.sleep(0.4); shot("1-composing")
first = pid(); kill(); time.sleep(0.4)
check("the window stays", len(windows()) == 1)
key(CMD, e.KEY_A); type_text("plain"); time.sleep(0.2)
check("typing works without it", value("name: ") == "plain", value("name: ")); shot("2-without")
check("it starts again", wait(lambda: pid() not in ("", first)), pid())
time.sleep(5); key(CMD, e.KEY_A); key(e.KEY_BACKSPACE); key(CTRL, e.KEY_SPACE); time.sleep(0.3); type_text("nihao"); time.sleep(0.5); key(e.KEY_SPACE); time.sleep(0.3)
check("and works", value("name: ") == "你好", value("name: ")); shot("3-again")
finish()
