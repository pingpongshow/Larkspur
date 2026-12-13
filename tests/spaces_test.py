#!/usr/bin/env python3
"""Mission Control and Spaces. Needs SHELL_BAR=1; the app is the Gallery's page "menus"."""
import os, subprocess
from dock_rig import *
from trackpad import Trackpad

def start(*command):
    env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
    p = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); atexit.register(p.kill); return p
def row(screen=0):
    """Which desktop is in use, and what is on each: a set of titles, or a title for what fills the screen."""
    head, *desks = mdbg.send("spaces").splitlines()[screen].split(" | ")
    parts = [d.split(":", 1) for d in desks]
    return int(head.split("current=")[1].split()[0]), [set(filter(None, t.split(","))) if k == "desktop" else t for k, t in parts]
def place(): return float(mdbg.send("spaces").split("place=")[1].split()[0])
def overview():
    """What is open, how far, and where each window is drawn: x, y, width, height, opacity."""
    head, *rest = mdbg.send("overview").splitlines()
    kind, is_open, progress, _ = head.split()
    rest = [l.split(" ", 5) for l in rest]
    return kind if is_open == "open=true" else "none", float(progress.split("=")[1]), {l[5]: tuple(map(float, l[:5])) for l in rest}
def front(): return dict(l.split("=", 1) for l in mdbg.send("shell").splitlines())["front"]
def focus(): return dict(l.split("=", 1) for l in mdbg.send("focus").splitlines() if "=" in l).get("key", "")
def visible(): return [w[5] for w in windows() if w[4] != "hidden"]
def parts():
    """What assistive software sees in Mission Control."""
    for n in everything(shell()):
        if n.get_name() == "Mission Control" and n.get_role_name() not in ("frame", "window"):
            return {c.get_name(): c for c in everything(n) if c.get_name() and c is not n}
    return {}
def box(name): r = parts()[name].get_extents(Atspi.CoordType.WINDOW); return r.x, r.y, r.width, r.height
def center(name):
    """Once it no longer moves."""
    last = None; wait(lambda: name in parts())
    while (now := box(name)) != last: last = now; pump(0.2)
    x, y, w, h = last; return x + w / 2, y + h / 2
CALM = os.environ.get("APP_KIND") == "calm"
def at(title): x, y, w, h, _ = overview()[2][title]; return x + w / 2, y + h / 2
def calm(): settle(); time.sleep(0.12); settle()
def up(): key(CTRL, e.KEY_UP); calm()
def esc(): key(e.KEY_ESC); calm()
def step(k): key(CTRL, k); calm()
LEFT, RIGHT = e.KEY_LEFT, e.KEY_RIGHT

wait(lambda: front() == "Gallery", 8); MENUS = focus()
one = start("foot", "-T", "One"); wait(lambda: focus() == "One", 8)
two = start("foot", "-T", "Two"); wait(lambda: focus() == "Two", 8); calm(); move(WIDTH / 2, HEIGHT - 120)
check("one desktop to begin with", row() == (0, [{MENUS, "One", "Two"}]), row())
before = {w[:4] for w in windows()}

# --- All windows side by side
key(CTRL, e.KEY_UP); time.sleep(0.12); shot("01-opening"); calm(); shot("02-open")
kind, _, seen = overview(); check("Control-Up shows Mission Control", kind == "windows" and len(seen) == 3, overview())
boxes = [v[:4] for v in seen.values()]
apart = all(a[0] + a[2] <= b[0] or b[0] + b[2] <= a[0] or a[1] + a[3] <= b[1] or b[1] + b[3] <= a[1] for i, a in enumerate(boxes) for b in boxes[i + 1:])
check("no window covers another", apart, boxes); check("all are in the screen", all(x >= 0 and y >= 34 and x + w <= WIDTH and y + h <= HEIGHT for x, y, w, h in boxes), boxes)
check("assistive software sees windows and desktops", wait(lambda: {"One", "Two", MENUS, "Desktop 1", "Add Desktop"} <= set(parts())), list(parts()))
check("a window is where it is drawn", near(box("One"), overview()[2]["One"][:4], 2), (box("One"), overview()[2]["One"]))
key(CTRL, e.KEY_UP); calm(); check("the same keys close it", overview()[0] == "none"); check("and all windows are back", {w[:4] for w in windows()} == before, windows()); check("with the same one in use", focus() == "Two", focus())
up(); move(*at("One")); time.sleep(0.35); shot("03-hover"); click(*at("One")); calm()
check("a click goes to a window", overview()[0] == "none" and focus() == "One" and visible()[-1] == "foot", (overview()[0], focus()))
up(); esc(); check("Escape closes it", overview()[0] == "none" and focus() == "One", focus())
up(); click(8, HEIGHT / 2); calm(); check("a click beside the windows too", overview()[0] == "none" and focus() == "One", focus())

# --- With the keyboard
up(); key(e.KEY_TAB); time.sleep(0.2); chosen = [n for n, p in parts().items() if p.get_state_set().contains(Atspi.StateType.FOCUSED)]
check("Tab chooses a window, and screen readers know", len(chosen) == 1 and chosen[0] in seen, chosen)
for _ in range(3): key(RIGHT); key(e.KEY_DOWN)
for _ in range(3): key(LEFT); key(e.KEY_UP)
time.sleep(0.3); chosen = [n for n, p in parts().items() if p.get_state_set().contains(Atspi.StateType.FOCUSED)]
check("arrows lead up to the desktops", chosen == ["Desktop 1"], chosen); calm(); shot("04-keyboard")
key(e.KEY_DOWN); time.sleep(0.2); chosen = [n for n, p in parts().items() if p.get_state_set().contains(Atspi.StateType.FOCUSED)]
key(e.KEY_ENTER); calm(); check("and down again; Return goes there", chosen and focus() == chosen[0] and overview()[0] == "none", (chosen, focus()))

# --- More desktops
up(); move(WIDTH / 2, 10); calm(); time.sleep(0.2)
check("the row opens under the mouse", wait(lambda: box("Desktop 1")[3] > 70), box("Desktop 1")); check("and makes room", min(v[1] for v in overview()[2].values()) > box("Desktop 1")[3], overview())
click(*center("Add Desktop")); calm(); check("the button adds a desktop", row()[1][1:] == [set()] and wait(lambda: "Desktop 2" in parts()), row())
drag(at("Two"), center("Desktop 2"), release=False); time.sleep(0.3); shot("05-drag")
check("a dragged window is small and at the mouse", 90 < overview()[2]["Two"][2] < 100, overview()[2]["Two"])
press(False); calm(); time.sleep(0.2); shot("06-dropped"); check("dropped there it changes desktops", row() == (0, [{MENUS, "One"}, {"Two"}]), row())
check("Mission Control stays open", overview()[0] == "windows" and "Two" not in parts(), list(parts()))
drag(at("One"), center("Add Desktop")); calm(); check("dropped on the plus it gets one of its own", row() == (0, [{MENUS}, {"Two"}, {"One"}]), row())
drag(at(MENUS), (WIDTH - 30, HEIGHT / 2)); calm(); check("dropped elsewhere it returns", row()[1][0] == {MENUS} and MENUS in parts(), row())
drag(at(MENUS), (WIDTH / 2, HEIGHT / 2), release=False); key(e.KEY_ESC); calm(); ok = overview()[0] == "windows" and overview()[2][MENUS][2] > 230; press(False); calm()
check("Escape gives back what is dragged", ok and overview()[0] == "windows" and row()[1][0] == {MENUS}, overview())
move(*center("Desktop 2")); time.sleep(0.3); shot("07-close"); click(*center("Desktop 2")); calm(); time.sleep(0.2)
check("a click on a desktop goes there", row()[0] == 1 and overview()[0] == "none" and focus() == "Two", (row(), focus())); shot("08-second")
check("the others are out of sight", visible() == ["foot"], windows())

# --- Going from one to another
key(CTRL, LEFT); time.sleep(0.12); shot("09-sliding"); ok = CALM or 0 < place() < 1; calm(); check("Control-Left slides to the first", ok and row()[0] == 0 and focus() == MENUS, (row(), focus()))
step(LEFT); check("there is nothing before it", row()[0] == 0)
key(CTRL, RIGHT); key(CTRL, RIGHT); calm(); check("two in a row", row()[0] == 2 and focus() == "One", (row(), focus()))
key(CMD, e.KEY_TAB); calm(); check("Command-Tab goes where the app is", front() == "Gallery" and row()[0] == 0, (front(), row()))
go("Foot") if "Foot" in names() else go(next(n for n in names() if "foot" in n.lower())); press(True); press(False); calm()
check("so does the Dock", front() == "foot" and row()[0] in (1, 2), (front(), row()))
three = start("foot", "-T", "Three"); wait(lambda: focus() == "Three", 8); calm(); at_ = row()[0]; check("new windows open on the desktop in use", "Three" in row()[1][at_], row())
step(LEFT if at_ == 2 else RIGHT); three.kill(); calm(); check("one that ends elsewhere changes nothing here", row()[0] != at_ and focus() in ("One", "Two"), (row(), focus()))
while row()[0]: step(LEFT)

# --- Closing and ordering them
up(); move(WIDTH / 2, 10); calm(); time.sleep(0.2)
a, b = center("Desktop 1"), center("Desktop 3"); drag(b, (a[0] - 30, a[1])); calm(); time.sleep(0.3)
check("desktops can be put in order", row() == (1, [{"One"}, {MENUS}, {"Two"}]), row()); shot("10-order")
check("names follow their order", wait(lambda: center("Desktop 1")[0] < center("Desktop 2")[0] < center("Desktop 3")[0]))
x, y, w, h = box("Desktop 1"); move(x + w / 2, y + 40); time.sleep(0.2); click(x + 11, y + 11); calm(); time.sleep(0.2)
check("closing one moves its windows over", row() == (0, [{MENUS, "One"}, {"Two"}]), row()); esc()
check("the number of desktops is kept", json.load(open("/tmp/shell/config/larkspur/spaces.json"))["desktops"] and list(json.load(open("/tmp/shell/config/larkspur/spaces.json"))["desktops"].values())[0] == 2)

# --- Windows that fill the screen
click(*[(w[0] + w[2] / 2, w[1] + 12) for w in windows() if w[4] != "hidden" and w[5] == "Gallery"][0]); calm(); key(CTRL, CMD, e.KEY_F); calm(); time.sleep(0.2); shot("11-full")
check("full screen is a place of its own", row() == (1, [{"One"}, MENUS, {"Two"}]), row())
step(LEFT); check("the desktop beside it is free", row()[0] == 0 and focus() == "One", focus()); shot("12-beside"); step(RIGHT); check("and back", row()[0] == 1 and focus() == MENUS, focus())
key(CTRL, RIGHT); time.sleep(0.15); shot("13-from-full"); calm(); check("and on", row()[0] == 2 and focus() == "Two", focus())
up(); move(WIDTH / 2, 10); calm(); time.sleep(0.3); shot("14-row-full"); name = "Gallery"
check("it is in the row by its app's name", name in parts() and "Desktop 2" in parts() and "Desktop 3" not in parts(), list(parts()))
click(*center(name)); calm(); check("a click goes there", row()[0] == 1 and focus() == MENUS, (row(), focus()))
key(CTRL, CMD, e.KEY_F); calm(); time.sleep(0.2); check("leaving full screen returns it to its desktop", row() == (0, [{MENUS, "One"}, {"Two"}]) and focus() == MENUS, (row(), focus())); check("the desktop is as it was", {w[4] for w in windows()} == {"normal", "hidden"}, windows())

# --- Windows of one app, and none at all
click(*[(w[0] + w[2] - 80, w[1] + 12) for w in windows() if w[4] != "hidden" and w[5] == "foot"][0]); calm(); key(CTRL, e.KEY_DOWN); calm(); time.sleep(0.2); shot("15-app")
kind, _, seen = overview(); check("Control-Down shows the app's windows from all desktops", kind == "app" and seen["One"][4] == 1 and seen["Two"][4] == 1 and seen[MENUS][4] == 0, overview())
click(*at("Two")); calm(); check("a click goes to its desktop", row()[0] == 1 and focus() == "Two", (row(), focus())); step(LEFT)
key(e.KEY_F11); calm(); shot("16-desktop"); kind, _, seen = overview(); check("F11 clears the screen", kind == "desktop" and all(CALM and v[4] == 0 or v[0] + v[2] <= 13 or v[0] >= WIDTH - 13 for n, v in seen.items() if n != "Two"), overview())
key(e.KEY_F11); calm(); check("and brings all back", overview()[0] == "none" and len(visible()) == 2)
key(e.KEY_F11); calm(); go(next(n for n in names() if "foot" in n.lower())); press(True); press(False); calm(); check("the Dock works meanwhile", overview()[0] == "none" and front() == "foot", (overview()[0], front()))
key(e.KEY_F11); calm(); key(CMD, e.KEY_SPACE); time.sleep(0.5); check("search closes it", overview()[0] == "none"); key(e.KEY_ESC); calm()

# --- Dragging a window to the edge
while row()[0]: step(LEFT)
w = next(w for w in windows() if w[4] != "hidden" and w[5] == "Gallery"); grip = (w[0] + w[2] / 2, w[1] + 12)
drag(grip, (WIDTH - 1, 300), release=False); time.sleep(1.0); calm(); ok = row()[0] == 1; press(False); calm()
check("a window held at the edge goes to the next desktop", ok and MENUS in row()[1][1] and focus() == MENUS, (row(), focus()))

# --- Fingers
pad = Trackpad(); move(WIDTH / 2, HEIGHT / 2); step(RIGHT) if row()[0] == 0 else None
pad.swipe(25, 0, 0.25, fingers=3); calm(); check("three fingers to the right: the desktop on the left", row()[0] == 0, (row(), place()))
pad.swipe(-25, 0, 0.25, fingers=3); calm(); check("and to the left", row()[0] == 1, (row(), place()))
pad.swipe(-40, 0, 0.3, fingers=3); calm(); check("nothing comes after the last", row()[0] == 1 and place() == 1, (row(), place()))
pad.swipe(6, 0, 0.5, rest=0.4, lift=False, fingers=3); ok = CALM or 0.5 < place() < 1; shot("17-held"); pad.touch([]); calm(); check("it follows the fingers and goes back", ok and place() == 1 and row()[0] == 1, place())
pad.swipe(25, 0, 0.25, fingers=4); calm(); check("four fingers do the same", row()[0] == 0, row())
pad.swipe(0, -10, 0.4, rest=0.3, lift=False, fingers=3); ok = 0.05 < overview()[1] < 1; pad.touch([]); calm(); pad.swipe(0, -30, 0.25, fingers=3); calm()
check("up: Mission Control, with the fingers", ok and overview()[0] == "windows", (ok, overview()[0]))
pad.swipe(0, 30, 0.25, fingers=3); calm(); check("down closes it", overview()[0] == "none", overview()[0])
pad.swipe(0, 30, 0.25, fingers=3); calm(); check("down: the app's windows", overview()[0] == "app", overview()[0]); pad.swipe(0, -30, 0.25, fingers=3); calm(); check("up closes them", overview()[0] == "none", overview()[0])
pad.spread(8, 26, 0.35); calm(); check("spreading four fingers clears the screen", overview()[0] == "desktop", overview()); pad.spread(26, 8, 0.35); calm(); check("and back", overview()[0] == "none", overview()[0])
mdbg.send("reset"); up(); esc(); stats("opening and closing")
finish()
