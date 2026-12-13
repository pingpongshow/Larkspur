#!/usr/bin/env python3
"""End-to-end test: a virtual mouse and keyboard drive a real session.

Expects the server to be running with LARKSPUR_DEBUG=1 and the Hello app as its
only window, logging to /tmp/hello.log. Screenshots go to the directory given
as the first argument.
"""
import os, subprocess
from rig import *

KIT = (460, 350)  # The Hello window, with its title bar.

def the_window(): return windows()[-1]
def buttons(w): return {n: (w[0] + 20 + 20 * i, w[1] + 19) for i, n in enumerate(("close", "minimize", "zoom"))}
def expect_name(label, want): got = value("name: "); check(label, got == want, got)
def drawn(): return int(mdbg.send("stats").splitlines()[1].split("n=")[1].split()[0])

# --- The window opens
w = windows()
check("one window, right size", len(w) == 1 and w[0][2:5] == (*KIT, "normal"), w)
x, y, width, height = home = the_window()[:4]
spring = (x + width / 2, y + 309)
name = (x + 130, y + 154)
print("      " + log()[0])
check("drawing on the GPU unless told otherwise", ("software" in log()[0]) == (os.environ.get("EXPECT") == "software"), log()[0])
move(*spring); time.sleep(0.2); shot("01-open")

# --- Springs, interrupted while still moving
mdbg.send("reset")
click(*spring); time.sleep(0.08); shot("02-spring")
for _ in range(6): click(*spring); time.sleep(0.12)
time.sleep(1.5); stats("app animation")

# --- Typing
click(*name); settle()
type_text("Hello World"); expect_name("typing", "Hello World")
check("typing hides the pointer", cursor() == "None", cursor())
move(name[0] + 20, name[1]); time.sleep(0.05)
check("moving shows it again, as a text cursor", cursor() == "Some(Text)", cursor())
time.sleep(0.3); shot("03-typing")
key(e.KEY_BACKSPACE); expect_name("backspace", "Hello Worl")
key(ALT, e.KEY_BACKSPACE); expect_name("delete a word", "Hello ")
key(CMD, e.KEY_Z); expect_name("undo", "Hello Worl")
key(CMD, SHIFT, e.KEY_Z); expect_name("redo", "Hello ")
key(CMD, e.KEY_BACKSPACE); expect_name("delete to the start", "")
type_text("one two three")
key(ALT, e.KEY_LEFT); type_text("x"); expect_name("move by word", "one two xthree")
key(CMD, e.KEY_LEFT); type_text("y"); expect_name("move to the start", "yone two xthree")
key(CTRL, e.KEY_E); type_text("z"); expect_name("Control-E", "yone two xthreez")
key(CTRL, e.KEY_A); key(CTRL, e.KEY_K); expect_name("Control-K", "")
key(CTRL, e.KEY_Y); expect_name("Control-Y", "yone two xthreez")

# --- Selection and clipboard
click(x + 88, y + 154, times=2); time.sleep(0.2); shot("04-word-selected")
key(CMD, e.KEY_C); key(CMD, e.KEY_RIGHT); type_text(" "); key(CMD, e.KEY_V)
expect_name("double-click, copy, paste", "yone two xthreez yone")
key(CMD, e.KEY_A); key(CMD, e.KEY_X); expect_name("cut", "")
key(CMD, e.KEY_V); expect_name("paste what was cut", "yone two xthreez yone")
time.sleep(0.45); click(*name, times=3); type_text("a"); expect_name("triple-click selects all", "a")
key(CMD, e.KEY_A); type_text("the quick brown fox jumps over the lazy dog and runs far away")
time.sleep(0.2); shot("05-scrolled")
drag((x + 300, y + 154), (x + 60, y + 154), release=False); time.sleep(1.6); press(False)
time.sleep(0.2); shot("06-drag-select")
key(e.KEY_DELETE); left = value("name: ")
check("dragging past the edge scrolls", left and len(left) < 25 and "the lazy dog and runs far away".endswith(left[-8:]), left)

# --- A held key repeats
key(CMD, e.KEY_A); key(e.KEY_DELETE); key(e.KEY_K, hold=0.9)
count = len(value("name: "))
check("held key repeats", 12 <= count <= 19, count)
time.sleep(0.3); check("and stops", len(value("name: ")) == count)

# --- Keyboard focus and passwords
key(CMD, e.KEY_A); type_text("Ada")
key(CMD, e.KEY_A); key(CMD, e.KEY_C); key(e.KEY_TAB); type_text("secret")
check("Tab moves to the next field", value("password length: ") == "6", value("password length: "))
key(CMD, e.KEY_A); key(CMD, e.KEY_C); key(SHIFT, e.KEY_TAB); key(CMD, e.KEY_A); type_text("b"); key(CMD, e.KEY_V)
expect_name("passwords cannot be copied", "bAda")
check("no password in the log", not any("secret" in l for l in log()))
key(CMD, e.KEY_A); type_text("Ada"); key(e.KEY_TAB); key(e.KEY_TAB); time.sleep(0.4); shot("07-button-focus")
key(e.KEY_SPACE); time.sleep(0.8)

# --- Clipboard with another app
env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
click(*name); key(CMD, e.KEY_A); key(CMD, e.KEY_C); time.sleep(0.1)
try: got = subprocess.run(["wl-paste", "-n"], env=env, capture_output=True, timeout=5).stdout.decode()
except subprocess.TimeoutExpired: got = "timed out"
check("another app can paste our text", got == "Ada", got)
p = subprocess.Popen(["wl-copy", "-f"], env=env, stdin=subprocess.PIPE)
p.stdin.write("naïve 日本\n".encode()); p.stdin.close()
time.sleep(0.7); click(*name); key(CMD, e.KEY_A); key(CMD, e.KEY_V)
expect_name("we can paste another app's text", "naïve 日本")
p.terminate()

# --- Zoom
key(CMD, e.KEY_A); type_text("Ada")
settle(); mdbg.send("reset")
click(*buttons(home)["zoom"]); time.sleep(0.1); shot("08-zooming")
check("zoom settles", settle()); stats("zoom")
w = the_window()
check("zoom fills the screen", near(w, (0, 0, WIDTH, HEIGHT)) and w[4] == "zoomed", w)
shot("09-zoomed")
click(*buttons(w)["zoom"]); settle()
check("zoom again returns", the_window()[:5] == (*home, "normal"), the_window())
click(x + 300, y + 19, times=2); settle()
check("double-click on the title bar zooms", the_window()[4] == "zoomed", the_window())
time.sleep(0.45); click(WIDTH / 2, 19, times=2); time.sleep(0.05)
half = the_window()
time.sleep(0.35); half2 = the_window(); click(half2[0] + half2[2] - 40, half2[1] + 19, times=2); settle()
check("zoom can be reversed half way", the_window()[4] == "zoomed" and near(the_window(), (0, 0, WIDTH, HEIGHT)), (half, half2, the_window()))
time.sleep(0.45); click(WIDTH / 2, 19, times=2); settle()
check("and still remembers the original frame", the_window()[:4] == home, the_window())

# --- Minimise
mdbg.send("reset")
click(*buttons(home)["minimize"]); time.sleep(0.1); shot("10-minimizing")
check("minimise settles", settle()); stats("minimise")
m = the_window()
check("window is in the shelf", m[4] == "minimized" and m[3] <= 64 and m[1] > HEIGHT - 90, m)
move(WIDTH / 2, HEIGHT / 2); time.sleep(0.1); shot("11-minimized")
type_text("lost"); expect_name("a minimised window gets no keys", "Ada")
middle = (m[0] + m[2] / 2, m[1] + m[3] / 2)
click(*middle); settle()
check("click restores it", the_window()[:5] == (*home, "normal"), the_window())
type_text("b"); expect_name("restored window has the keyboard", "Adab")
key(CMD, e.KEY_M); time.sleep(0.12); part = the_window()
click(*middle); settle()
check("Cmd-M, and restoring half way", part[4] == "minimized" and the_window()[:5] == (*home, "normal"), (part, the_window()))
click(*buttons(home)["zoom"]); settle(); key(CMD, e.KEY_M); settle(); click(*middle); settle()
check("a zoomed window comes back zoomed", near(the_window(), (0, 0, WIDTH, HEIGHT)), the_window())
click(*buttons(the_window())["zoom"]); settle()

# --- Full screen
key(CTRL, CMD, e.KEY_F); settle()
check("full screen", near(the_window(), (0, 0, WIDTH, HEIGHT)) and the_window()[4] == "fullscreen", the_window())
time.sleep(0.2); shot("12-fullscreen")
key(e.KEY_ESC); settle(); check("Escape leaves full screen", the_window()[:5] == (*home, "normal"), the_window())

# --- Move and resize
mdbg.send("reset")
drag((x + 300, y + 18), (x + 300 + 150, y + 18 + 90))
moved = the_window()[:4]
check("title bar drag", near(moved, (x + 150, y + 90, width, height)), moved); stats("dragging")
mdbg.send("reset")
l, t = moved[:2]; r, b = l + width, t + height
for label, at, by, want in [
    ("right", (r - 2, t + 180), (60, 0), (l, t, width + 60, height)),
    ("bottom", (l + 200, b - 2), (0, 40), (l, t, width + 60, height + 40)),
    ("left", (l + 2, t + 180), (-50, 0), (l - 50, t, width + 110, height + 40)),
    ("top", (l + 200, t + 1), (0, -30), (l - 50, t - 30, width + 110, height + 70)),
    ("top left", (l - 48, t - 28), (50, 30), (l, t, width + 60, height + 40)),
    ("bottom right", (r + 57, b + 37), (-60, -40), (l, t, width, height)),
    ("just outside the right", (r + 3, t + 180), (40, 0), (l, t, width + 40, height)),
]:
    move(*at); time.sleep(0.05); shape = cursor(); where = mdbg.send('pointer').strip()
    drag(at, (at[0] + by[0], at[1] + by[1]), seconds=0.4)
    got = the_window()[:4]
    check(f"resize: {label}", near(got, want) and "Resize" in shape, (got, want, at, where))
stats("resizing"); shot("13-resized")
w = the_window()[:4]
drag((w[0] + 2, w[1] + 180), (w[0] + 700, w[1] + 180), release=False); time.sleep(0.1); got = the_window()[:4]; press(False)
check("minimum size holds, far edge stays", got[2] == 320 and near((got[0] + got[2],), (w[0] + w[2],)), got)

# --- Idle means idle
click(got[0] + 60, got[1] + 154); time.sleep(0.5); mdbg.send("reset"); time.sleep(2); n = drawn()
check("only the caret blinks while idle", 2 <= n <= 5, n)
key(CMD, e.KEY_M); settle(); time.sleep(0.5); mdbg.send("reset"); time.sleep(2); n = drawn()
check("nothing is drawn while minimised", n == 0, n)
m = the_window(); click(m[0] + m[2] / 2, m[1] + m[3] / 2); settle()

# --- Close, then quit
click(*buttons(the_window())["close"]); time.sleep(0.5)
check("close button closes the window", windows() == [], windows())
check("app exited", subprocess.run(["pgrep", "-x", "Hello"], capture_output=True).returncode == 1)
def server(): return subprocess.run(["pgrep", "-x", "larkspur-server"], capture_output=True, text=True).stdout.split()
before = server(); key(CTRL, ALT, e.KEY_BACKSPACE); time.sleep(1)
# An installed system starts a new one, so look for this one.
check("Ctrl+Alt+Backspace quits the server", before and not set(before) & set(server()), (before, server()))
finish()
