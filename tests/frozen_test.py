#!/usr/bin/env python3
"""An app that hangs must not be in the way. Expects one native window."""
import os, signal, subprocess
from rig import *
def busy(): return mdbg.send("busy").strip() == "true"
def wait(f, seconds=6):
    end = time.time() + seconds
    while time.time() < end:
        if f(): return True
        time.sleep(0.1)
    return False
pid = int(subprocess.check_output(["pgrep", "-n", "-f", "/(Hello|Gallery)$"]))
X, Y, W, H = windows()[-1][:4]
move(X + W / 2, Y + H / 2); time.sleep(1.5)
check("an app that answers is not called busy", not busy())
os.kill(pid, signal.SIGSTOP)
for i in range(20): move(X + W / 2 + i, Y + H / 2); time.sleep(0.05)
check("a hung one is noticed", wait(busy))
check("the mouse says so", "Wait" in mdbg.send("cursor"), mdbg.send("cursor")); shot("1-wait")
drag((X + W / 2, Y + 15), (X + W / 2 + 120, Y + 65)); settle()
check("its window still moves", near(windows()[-1][:2], (X + 120, Y + 50)), windows()[-1]); X, Y = X + 120, Y + 50
before = windows()[-1][:2]
drag((X + W / 2, Y + H / 2), (X + W / 2 + 80, Y + H / 2 + 80)); settle()
check("but only by its title bar", near(windows()[-1][:2], before), windows()[-1])
click(X + 43, Y + 19); settle(); time.sleep(0.5)
check("it can be minimised", windows()[-1][4] == "minimized", windows()[-1])
click(WIDTH / 2, HEIGHT - 45); settle(); time.sleep(0.4)
check("and brought back", windows()[-1][4] == "normal", windows()[-1])
for i in range(4000):
    mouse.write(e.EV_ABS, e.ABS_X, round((X + 50 + i % 200) * RANGE / WIDTH)); mouse.syn()
type_text("lost")
os.kill(pid, signal.SIGCONT)
check("it goes on when it can", wait(lambda: not busy()) and len(windows()) == 1)
move(X + W / 2, Y + H / 2 + 5); time.sleep(0.3)
check("and the mouse is back to normal", "Wait" not in mdbg.send("cursor"), mdbg.send("cursor"))
os.kill(pid, signal.SIGSTOP)
move(X + W / 2, Y + H / 2 + 9); time.sleep(1.2); move(X + W / 2, Y + H / 2 + 12)
wait(busy)
key(CMD, ALT, SHIFT, e.KEY_ESC); time.sleep(0.5)
check("Force Quit ends it", len(windows()) == 0 and not os.path.exists(f"/proc/{pid}/exe"), windows())
finish()
