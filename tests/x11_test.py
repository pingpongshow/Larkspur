#!/usr/bin/env python3
"""Old X11 apps. Expects an empty session and xwayland-satellite."""
import os, signal, subprocess
from rig import *
import glob
name = next((":" + os.path.basename(p)[1:] for p in sorted(glob.glob("/tmp/.X11-unix/X*"))), None)
check("there is an X display", name is not None)
ENV = {**os.environ, "DISPLAY": name or ":0"}; ENV.pop("WAYLAND_DISPLAY", None)
def start(*command, **more): return subprocess.Popen(command, env={**ENV, **more}, stdout=subprocess.DEVNULL, stderr=open("/tmp/x11.log", "a"))
def wait(f, seconds=15):
    end = time.time() + seconds
    while time.time() < end:
        if f(): return True
        time.sleep(0.1)
    return False
def top(): return windows()[-1]
def helper(): return subprocess.run(["pgrep", "-x", "xwayland-satell"], capture_output=True, text=True).stdout.split()

check("the helper waits until it is needed", not helper())
OUT = "/tmp/x11-typed"; subprocess.run(["rm", "-f", OUT])
xterm = start("xterm", "-e", f"cat > {OUT}")
check("a first app starts it and opens", wait(lambda: len(windows()) == 1), windows()); settle(); time.sleep(0.5); shot("1-xterm"); print(windows(), mdbg.send("bar"))
X, Y, W, H = top()[:4]
click(X + W // 2, Y + H // 2); type_text("hello x"); key(e.KEY_ENTER); time.sleep(0.4)
check("typing reaches it", os.path.exists(OUT) and open(OUT).read() == "hello x\n", os.path.exists(OUT) and open(OUT).read())
drag((X + W // 2, Y + 15), (X + W // 2 + 150, Y + 75)); settle(); check("its title bar moves it", near(top()[:2], (X + 150, Y + 60)), top()); X, Y = top()[:2]
drag((X + W + 1, Y + H + 1), (X + W + 120, Y + H + 90)); settle(); time.sleep(0.4); check("a corner resizes it", near(top()[2:4], (W + 120, H + 90), 24), top()); shot("2-resized")
click(X + W // 2, Y + 15, 2); settle(); time.sleep(0.5); check("a double click zooms", top()[4] == "zoomed", top()); shot("3-zoomed")
click(60, 19); settle(); time.sleep(0.5); check("and back", top()[4] == "normal", top()); shot("3b-back"); type_text("more"); time.sleep(0.3); shot("3c-more")
clock = start("xclock"); check("a second app", wait(lambda: len(windows()) == 2), windows()); settle(); time.sleep(0.4); shot("4-two")

def paste(): return subprocess.run(["wl-paste", "-n"], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display()}, capture_output=True, text=True, timeout=5).stdout
clock.terminate(); check("it goes when it ends", wait(lambda: len(windows()) == 1), windows()); settle()

# --- Menus: xterm has one on Control and the mouse button.
X, Y, W, H = top()[:4]; n = len(open("/tmp/x11.log").read())
keyboard.write(e.EV_KEY, CTRL, 1); keyboard.syn(); move(X + 200, Y + 150); time.sleep(0.1); press(True); time.sleep(0.6); shot("5-menu")
menu = [w for w in windows()]; press(False); keyboard.write(e.EV_KEY, CTRL, 0); keyboard.syn(); time.sleep(0.3); shot("6-menu-gone")
check("its menu is not a window of its own", len(menu) == 1, menu)
xterm.terminate(); wait(lambda: not windows())

# --- A toolkit app: the clipboard both ways, and Command-key shortcuts.
text = "/tmp/x11-note.txt"; open(text, "w").write("from x11")
editor = start("gnome-text-editor", "--standalone", text, GDK_BACKEND="x11")
check("a GTK app opens", wait(lambda: len(windows()) == 1, 25), windows()); settle(); time.sleep(2); shot("7-gtk")
X, Y, W, H = top()[:4]; click(X + W / 2, Y + H / 2); time.sleep(0.3)
key(CMD, e.KEY_A); key(CMD, e.KEY_C); time.sleep(0.5); check("Cmd-A and Cmd-C copy out of it", paste() == "from x11", paste())
copy = subprocess.Popen(["wl-copy", "-f", "into x11"], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display()}); time.sleep(0.5)
key(CMD, e.KEY_V); time.sleep(0.5); key(CMD, e.KEY_S); time.sleep(1); check("Cmd-V pastes into it, Cmd-S saves", open(text).read().strip() == "into x11", open(text).read()); copy.terminate()
move(X + W / 2, Y + H / 2); mouse.write(e.EV_KEY, e.BTN_RIGHT, 1); mouse.syn(); time.sleep(0.05); mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); mouse.syn(); time.sleep(0.7); shot("8-context"); key(e.KEY_ESC); time.sleep(0.3)
key(CTRL, CMD, e.KEY_F); settle(); time.sleep(0.8); shot("9-fullscreen"); check("full screen", top()[4] == "fullscreen" and near(top()[:4], (0, 0, WIDTH, HEIGHT)), top())
key(CTRL, CMD, e.KEY_F); settle(); time.sleep(0.8); check("and back", top()[4] == "normal" and near(top()[:4], (X, Y, W, H)), top()); shot("10-back")

# --- Two apps share the helper, but Cmd-Q ends only one.
clock = start("xclock"); wait(lambda: len(windows()) == 2); settle(); key(CMD, e.KEY_Q); time.sleep(1)
check("Cmd-Q quits one app and not the other", [w[5] for w in windows()] != [] and len(windows()) == 1 and "clock" not in top()[5].lower(), windows())

# --- A crash of the helper.
old = helper(); os.kill(int(old[0]), signal.SIGSEGV); check("if the helper crashes, its windows go", wait(lambda: not windows()), windows())
time.sleep(1); clock = start("xclock"); check("and the next app starts it again", wait(lambda: len(windows()) == 1, 12) and helper() != old, windows())
clock.terminate(); editor.kill()
finish()
