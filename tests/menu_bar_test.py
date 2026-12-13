#!/usr/bin/env python3
"""The menu bar with an app made with LarkspurKit: the Gallery's page "menus".
Needs SHELL_BAR=1."""
import os, signal, subprocess
from rig import *

BAR = 24
TITLES = {"flower": 27, "app": 79, "File": 133, "Edit": 176, "Format": 230, "View": 287, "Window": 348, "Help": 408}
def shell():
    out = dict(l.split("=", 1) for l in mdbg.send("shell").splitlines())
    return {**out, "hidden": [x for x in out["hidden"].split("|") if x], "bars": [int(x) for x in out["bars"].split()]}
def menus(): return [tuple(map(int, l.split())) for l in mdbg.send("popup-frames").splitlines()]
def wait(condition, timeout=4):
    end = time.time() + timeout
    while time.time() < end:
        if condition(): return True
        time.sleep(0.02)
    return bool(condition())
def title(name): move(TITLES[name], 12)
def open_menu(name):
    click(TITLES[name], 12); wait(lambda: len(menus()) == 1); time.sleep(0.1)
def choose(name, downs):
    open_menu(name)
    for _ in range(downs): key(e.KEY_DOWN); time.sleep(0.03)
    key(e.KEY_ENTER); wait(lambda: not menus()); time.sleep(0.1)
def lines(text): time.sleep(0.15); return log().count(text)
def app_key(): return next((l[4:] for l in mdbg.send("focus").splitlines() if l.startswith("key=")), None)

check("the bar takes its place", wait(lambda: shell()["bars"] == [BAR]), shell())
check("the app is in front", wait(lambda: shell()["front"] == "Gallery"), shell())
check("its window is clear of the bar", windows()[-1][1] >= BAR, windows())

# --- With the mouse
open_menu("File"); shot("01-file"); m = menus()
check("a click opens a menu below its title", len(m) == 1 and m[0][1] == BAR and abs(m[0][0] - 112) <= 2, m)
check("the window still looks in use", app_key() in ("none", "Menus"), app_key())
title("Edit"); ok = wait(lambda: menus() and menus()[0][0] > m[0][0]); time.sleep(0.1); shot("02-edit")
check("the mouse goes on to the next menu", ok and len(menus()) == 1, menus())
seen = []
for name in ("Format", "View", "Window", "Help", "Window", "View", "Format", "Edit", "File"):
    title(name); wait(lambda: len(menus()) == 1 and abs(menus()[0][0] - TITLES[name]) < 45, 1); seen.append(len(menus()))
check("back and forth, always one menu", seen == [1] * 9, seen)
click(TITLES["File"], 12); check("a click on the open title closes it", wait(lambda: not menus()), menus())
check("the window has the keyboard again", wait(lambda: app_key() == "Menus"), app_key())
type_text("ab"); check("and typing goes on", value("field: ") == "ab", log()[-3:])
open_menu("File"); click(800, 500); check("a click elsewhere closes it", wait(lambda: not menus()))
move(TITLES["File"], 12); time.sleep(0.05); press(True); wait(lambda: menus()); time.sleep(0.1)
m = menus()[0]
for y in range(14, 42, 2): move(TITLES["File"], y)
press(False); check("press, drag and release chooses", wait(lambda: log().count("new") == 1) and not menus(), (log()[-3:], m))

# --- With the keyboard
key(CTRL, e.KEY_F2); check("Control-F2 opens the first menu", wait(lambda: len(menus()) == 1)); time.sleep(0.1); shot("03-system")
key(e.KEY_RIGHT); wait(lambda: menus()[0][0] > 40); key(e.KEY_RIGHT); ok = wait(lambda: menus() and menus()[0][0] > 100); time.sleep(0.1)
check("the arrow keys go along the bar", ok, menus())
key(e.KEY_DOWN); key(e.KEY_RIGHT); ok = wait(lambda: len(menus()) == 2); time.sleep(0.1); shot("04-submenu")
check("and into a submenu", ok, menus())
key(e.KEY_DOWN); key(e.KEY_ENTER); check("its item is chosen", wait(lambda: value("recent: ") == "2"), log()[-3:])
open_menu("File"); key(e.KEY_ESC); check("Escape closes it", wait(lambda: not menus()))

# --- What the app says
choose("View", 1); check("an item with a check mark", value("sidebar: ") == "on", log()[-3:])
open_menu("View"); shot("05-checked"); key(e.KEY_ESC); wait(lambda: not menus())
key(CMD, CTRL, e.KEY_S); check("its shortcut does the same", value("sidebar: ") == "off", log()[-3:])
key(CMD, e.KEY_N); check("shortcuts of the main menu work", lines("new") == 2, log()[-3:])
open_menu("Format"); shot("06-format")
key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_ENTER); wait(lambda: not menus())
check("what is not available is passed over", lines("impossible") == 0 and (value("count: ") or "0") != "0", log()[-3:])

# --- The Edit menu
type_text("cd"); choose("Edit", 6); time.sleep(0.1); type_text("x")
check("Select All acts on the field", value("field: ") == "x", log()[-3:])
choose("Edit", 1); check("and Undo", value("field: ") == "abcd", log()[-3:])

# --- What the system does
n = len(windows())
choose("Window", 1); settle(); check("Minimize", any(w[4] == "minimized" for w in windows()), windows())
check("leaves the app in front", shell()["front"] == "Gallery", shell())
shot("07-minimized")
thumb = next(w for w in windows() if w[4] == "minimized"); click(thumb[0] + thumb[2] / 2, thumb[1] + thumb[3] / 2); settle()
choose("Window", 2); settle(); w = windows()[-1]
check("Zoom fills what the bar leaves", w[4] == "zoomed" and w[1] == BAR and w[0] == 0, w); shot("08-zoomed")
choose("Window", 2); settle(); check("and back", windows()[-1][4] == "normal", windows())
start = windows()[-1]
drag((start[0] + 210, start[1] + 19), (start[0] + 210, 2)); settle()
check("a window cannot go under the bar", windows()[-1][1] == BAR, windows())
drag((windows()[-1][0] + 210, BAR + 19), (start[0] + 210, start[1] + 19)); settle()

key(CMD, CTRL, e.KEY_F); settle(); time.sleep(0.2); shot("09-fullscreen")
check("full screen covers the bar", shell()["bars"] == [0] and windows()[-1][1] == 0, (shell(), windows()))
move(400, 300); move(400, 0); check("which comes to the mouse at the top", wait(lambda: shell()["bars"] == [BAR]), shell()); shot("10-fullscreen-bar")
open_menu("View"); move(400, 300); time.sleep(0.4); check("and stays while a menu is open", shell()["bars"] == [BAR] and len(menus()) == 1, (shell(), menus()))
key(e.KEY_ESC); check("then goes again", wait(lambda: shell()["bars"] == [0]), shell())
key(CMD, CTRL, e.KEY_F); settle(); check("leaving full screen brings it back", wait(lambda: shell()["bars"] == [BAR]), shell())

# --- Hiding
key(CMD, e.KEY_H); ok = wait(lambda: shell()["hidden"] == ["Gallery"]); settle(); shot("11-hidden")
check("Command-H hides the app", ok and all(w[4] == "hidden" for w in windows()) and shell()["front"] == "none", (shell(), windows()))

# --- The apps' list, and a frozen app
import tempfile
env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "LD_LIBRARY_PATH": "/opt/larkspur/lib"}
hello = subprocess.Popen([os.path.expanduser("~/larkspur/apps/Hello/.build/release/Hello")], env=env, stdout=subprocess.DEVNULL)
check("another app comes to the front", wait(lambda: shell()["front"] == "Hello"), shell()); settle(); time.sleep(0.3); shot("12-hello")
hello.send_signal(signal.SIGSTOP); time.sleep(0.3)
click(79, 12); ok = wait(lambda: len(menus()) == 1, 1); time.sleep(0.2); shot("13-frozen")
check("the menu of a frozen app still opens", ok, menus())
key(e.KEY_ESC); wait(lambda: not menus())
key(CMD, ALT, e.KEY_ESC); ok = wait(lambda: any(w[2] == 340 for w in windows())); settle(); time.sleep(3); shot("14-force-quit")
check("the list of apps to force to quit", ok, windows())
key(e.KEY_ENTER); time.sleep(0.5); settle(); shot("15-confirm"); key(e.KEY_ENTER)
try: hello.wait(4)
except subprocess.TimeoutExpired: pass
check("ends the frozen app", hello.returncode is not None, hello.returncode)
key(CMD, e.KEY_W); wait(lambda: not any(w[2] == 340 for w in windows()))
if hello.returncode is None: hello.send_signal(signal.SIGCONT); hello.kill()

# --- The shell crashes
def pid(): return int(subprocess.run(["pgrep", "-x", "larkspur-shell"], capture_output=True, text=True).stdout.split()[0])
key(CMD, ALT, e.KEY_H)
old = pid(); os.kill(old, signal.SIGKILL); time.sleep(0.2)
check("without the shell its space stays", shell()["bars"] == [BAR], shell())
check("it starts again", wait(lambda: subprocess.run(["pgrep", "-x", "larkspur-shell"], capture_output=True).returncode == 0 and pid() != old, 6))
time.sleep(1.5); open_menu("flower"); check("with its menus", len(menus()) == 1, menus()); key(e.KEY_ESC); shot("16-after-crash")

# --- An app without windows
env2 = {**env, "GALLERY": "menus"}
out = open("/tmp/second.log", "w")
second = subprocess.Popen([os.path.expanduser("~/larkspur/apps/Gallery/.build/release/Gallery")], env=env2, stdout=out)
said = lambda text: wait(lambda: text in open("/tmp/second.log").read().splitlines(), 2)
wait(lambda: len([w for w in windows() if w[4] != "hidden"]) == 1); settle()
key(CMD, e.KEY_W); check("the last window closes", said("closed")); settle(); time.sleep(0.2); shot("17-no-window")
check("the app is still in front", shell()["front"] == "Gallery", shell())
key(CMD, e.KEY_N); check("its shortcuts work", said("new"), open("/tmp/second.log").read())
choose("File", 1); check("and its menus", wait(lambda: open("/tmp/second.log").read().count("new") == 2), open("/tmp/second.log").read())
key(CMD, e.KEY_Q); check("Command-Q ends it", said("quit") and wait(lambda: second.poll() is not None))

# --- Another screen
name = mdbg.send("screen-add 1600 900 1").strip()
check("a bar on a second screen", wait(lambda: shell()["bars"] == [BAR, BAR]), shell()); time.sleep(0.6)
mdbg.send(f"screenshot {OUT}/18-second-screen.png {name}")
mdbg.send(f"screen-remove {name}"); check("goes with it", wait(lambda: shell()["bars"] == [BAR]), shell())
finish()
