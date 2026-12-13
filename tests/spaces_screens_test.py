#!/usr/bin/env python3
"""Desktops of several screens. Needs SHELL_BAR=1; the app is the Gallery's page "menus"."""
import os, subprocess
from dock_rig import *
rel = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_REL: [e.REL_X, e.REL_Y]}, name="larkspur-test-relative"); time.sleep(0.6)
def start(*command):
    env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
    p = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); atexit.register(p.kill); return p
def pointer(): return tuple(map(float, mdbg.send("pointer").split()[:2]))
def to(x, y):
    """The absolute mouse only reaches the main screen."""
    for _ in range(400):
        px, py = pointer(); dx, dy = x - px, y - py
        if abs(dx) < 1 and abs(dy) < 1: return
        s = lambda d: max(-60, min(60, int(d * 0.7) or (d > 0) - (d < 0)))
        rel.write(e.EV_REL, e.REL_X, s(dx)); rel.write(e.EV_REL, e.REL_Y, s(dy)); rel.syn(); time.sleep(0.008)
def hold(down): rel.write(e.EV_KEY, e.BTN_LEFT, int(down)); rel.syn(); time.sleep(0.05)
def carry(a, b): to(*a); hold(True); to(*b); time.sleep(0.2); hold(False); calm()
def calm(): settle(); time.sleep(0.15); settle()
def rows():
    out = []
    for line in mdbg.send("spaces").splitlines():
        head, *desks = line.split(" | "); parts = [d.split(":", 1) for d in desks]
        out.append((int(head.split("current=")[1].split()[0]), [set(filter(None, t.split(","))) if k == "desktop" else t for k, t in parts]))
    return out
def middle_of(title):
    for l in mdbg.send("overview").splitlines()[1:]:
        x, y, w, h, _, name = l.split(" ", 5)
        if name == title: return float(x) + float(w) / 2, float(y) + float(h) / 2
def is_open(): return "open=true" in mdbg.send("overview")
def window(app): return [w for w in windows() if w[5] == app]
def key_window(): return dict(l.split("=", 1) for l in mdbg.send("focus").splitlines() if "=" in l).get("key", "")

wait(lambda: len(windows()) == 1, 8); start("foot", "-T", "One"); wait(lambda: len(windows()) == 2, 8); calm(); MENUS = "Menus"
mdbg.send("screen-add 1600 1000 1"); calm(); time.sleep(1)
other = [l.split() for l in mdbg.send("screens").splitlines()][1]; X = int(other[1])
check("every screen has its own desktops", rows() == [(0, [{MENUS, "One"}]), (0, [set()])], rows())
key(CTRL, e.KEY_UP); calm(); time.sleep(0.5)
carry(middle_of("One"), (X + 800, 500)); check("a window can be taken to another screen", rows() == [(0, [{MENUS}]), (0, [{"One"}])] and is_open(), rows())
x, y = middle_of("One"); check("and is shown there", x > X, (x, y))
to(X + 800, 10); time.sleep(0.5); calm(); to(X + 1600 - 42, 75); hold(True); hold(False); calm(); check("a desktop is added where the button is", [len(r[1]) for r in rows()] == [1, 2], rows())
carry(middle_of(MENUS), (X + 1600 - 42, 75)); time.sleep(0.3); check("to a new desktop of the other screen", rows() == [(0, [set()]), (0, [{"One"}, set(), {MENUS}])], rows())
key(e.KEY_ESC); calm(); to(X + 800, 900); key(CTRL, e.KEY_RIGHT); calm(); check("the keys are for the screen with the mouse", [r[0] for r in rows()] == [0, 1], rows())
key(CTRL, e.KEY_RIGHT); calm(); check("its window is in use", key_window() == MENUS, key_window()); w = window("Gallery")[0]; check("and on that screen", w[0] >= X, w)

# --- A screen is unplugged and comes back
mdbg.send(f"screen-remove {other[0]}"); calm(); time.sleep(0.4)
r = rows(); check("what was seen joins the screen that is left, and other desktops its row", len(r) == 1 and {MENUS} in [s & {MENUS} for s in r[0][1]] and {"One"} in r[0][1], r)
check("every window can be reached", set().union(*r[0][1]) == {MENUS, "One"}, r); check("and is in the screen", all(0 <= w[0] < WIDTH for w in windows()), windows())
mdbg.send("screen-add 1600 1000 1"); calm(); time.sleep(0.8); check("the new screen works", len(rows()) == 2 and set().union(*[s for r in rows() for s in r[1]]) == {MENUS, "One"}, rows())
key(CTRL, e.KEY_UP); calm(); check("also in Mission Control", is_open()); key(e.KEY_ESC); calm()

# --- The shell ends while it is open
key(CTRL, e.KEY_UP); calm(); subprocess.run(["pkill", "-9", "-x", "larkspur-shell"]); time.sleep(0.5); check("without the shell it closes", not is_open(), mdbg.send("overview"))
check("the shell returns", wait(lambda: "Trash" in names(), 10)); calm(); key(CTRL, e.KEY_UP); calm(); time.sleep(0.4); check("and so does it", is_open() and "parts=true" in mdbg.send("overview"), mdbg.send("overview")); key(e.KEY_ESC); calm()
finish()
