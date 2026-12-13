#!/usr/bin/env python3
"""Windows on the move: into the Dock and back, opening, closing, full screen, sheets,
menus, and a drag that nothing takes. Needs SHELL_BAR=1 and the Gallery on its first page."""
import contextlib
from PIL import Image, ImageChops
from dock_rig import *
HERE = os.path.dirname(os.path.abspath(__file__))
CALM = os.environ.get("APP_KIND") == "calm"
DOC, SECOND, SHEET = (420, 368), (300, 198), (320, 136)

def own(size): return next((w for w in reversed(windows()) if near(w[2:4], size) and w[4] in ("normal", "fullscreen")), None)
def at(size, was): w = own(size); return bool(w) and w[:4] == was[:4]
def docked(): return [w for w in windows() if w[4] == "minimized"]
def button(w, i): return w[0] + 20 + 20 * i, w[1] + 19
def row(w, n): return w[0] + w[2] / 2, w[1] + 58 + sum(h + 10 for h in [20, 28, 30, 30, 30][:n]) + 14
def differ(a, b, box=None):
    """The part of the screen that is not the same in two pictures."""
    a, b = (Image.open(f"{OUT}/{n}.png").convert("RGB") for n in (a, b))
    if box: box = [round(v * SCALE) for v in (box[0], box[1], box[0] + box[2], box[1] + box[3])]; a, b = a.crop(box), b.crop(box)
    return ImageChops.difference(a, b).point(lambda v: 255 if v > 3 else 0).getbbox()
@contextlib.contextmanager
def slowly(factor):
    mdbg.send(f"tempo {factor}")
    try: yield
    finally: mdbg.send("tempo 1")
def film(name, times):
    begun = time.time()
    for i, t in enumerate(times): time.sleep(max(0, begun + t - time.time())); shot(f"{name}-{i}")

check("two documents open", wait(lambda: own(DOC) and own(SECOND)), windows()); settle(); away()
w = own(SECOND); drag((w[0] + 150, w[1] + 19), (WIDTH - 260, 160)); settle(); second = own(SECOND)
click(second[0] + 150, second[1] + 170); away(); settle(); time.sleep(0.7); shot("00-before")

# --- Into the Dock and back
with slowly(0.1):
    click(*button(second, 1)); film("01-genie", [0.4, 1.2, 2, 2.8, 3.6, 4.4])
settle(8); away(); still(); shot("02-docked")
check("it is in the Dock", len(docked()) == 1, windows())
name = next(n for n in names() if "minimized" in note(n))
go(name)
with slowly(0.1): click(*middle(name)); away(); film("03-back", [0.2, 1, 2, 3, 4])
settle(8); check("it comes back to its place", at(SECOND, second), (second, own(SECOND)))
click(second[0] + 150, second[1] + 170); away(); still(); time.sleep(0.7); shot("04-after")
check("and looks as before", differ("00-before", "04-after", (second[0] - 30, second[1] - 10, 330, 250)) is None, differ("00-before", "04-after"))
mdbg.send("reset"); click(*button(second, 1)); check("settles", settle()); stats("into the Dock"); away(); still()
name = next(n for n in names() if "minimized" in note(n)); go(name); settle(); mdbg.send("reset"); click(*middle(name)); check("settles again", settle()); stats("out of it")

# --- Changing one's mind half way
with slowly(0.25):
    key(CMD, e.KEY_M); time.sleep(0.8); shot("05-half"); half = docked()
    doc = own(DOC); check("half way it is neither here nor there", CALM or half and half[0][2] < 290 and half[0][1] > second[1] + 10, half)
    pump(0.3); n = next((n for n in names() if "minimized" in note(n)), None)
    next(b for b in buttons() if b.get_name() == n).do_action(0); time.sleep(0.15); shot("06-turned")
settle(); check("it turns around and comes home", wait(lambda: at(SECOND, second)), windows())

# --- With a sheet, and at the other edges
doc = own(DOC); click(doc[0] + 210, doc[1] + 19); click(*row(doc, 2)); wait(lambda: own(SHEET)); settle()
with slowly(0.1): key(CMD, e.KEY_M); film("07-with-sheet", [0.5, 2])
settle(8); check("the sheet goes along", len(docked()) == 1 and not own(SHEET), windows()); still()
n = next(n for n in names() if "minimized" in note(n)); go(n)
with slowly(0.1): click(*middle(n)); film("08-sheet-back", [2.5, 3.8])
settle(8); check("and comes back", own(SHEET) and own(DOC), windows()); away()
for edge, i in (("left", 0), ("right", 1)):
    s = settings(); s["edge"] = edge; open(SETTINGS + ".new", "w").write(json.dumps(s)); os.rename(SETTINGS + ".new", SETTINGS)
    wait(lambda: 65 <= int(dock()["rooms"].split(",")[i]) <= 110); time.sleep(0.6); settle()
    with slowly(0.1): key(CMD, e.KEY_M); film(f"09-{edge}", [1, 2.5])
    settle(8); check(f"into a Dock at the {edge}", len(docked()) == 1, windows()); still()
    n = next(n for n in names() if "minimized" in note(n)); go(n); click(*middle(n)); settle(); away()
s = settings(); s["edge"] = "bottom"; open(SETTINGS + ".new", "w").write(json.dumps(s)); os.rename(SETTINGS + ".new", SETTINGS); wait(lambda: int(dock()["rooms"].split(",")[2]) >= 65); time.sleep(0.6)

# --- Scale instead of genie
def effect(name): s = settings(); s["minimizeEffect"] = name; open(SETTINGS + ".new", "w").write(json.dumps(s)); os.rename(SETTINGS + ".new", SETTINGS); time.sleep(0.5)
effect("scale"); home = own(DOC)
with slowly(0.1): key(CMD, e.KEY_M); film("09-scale", [1, 2.5])
settle(8); check("shrinks into the Dock", len(docked()) == 1, windows()); still(); n = next(n for n in names() if "minimized" in note(n)); go(n); click(*middle(n)); settle(); away()
check("and comes back from there", at(DOC, home), (home, windows())); effect("genie")

# --- A sheet goes away, and comes
with slowly(0.1):
    key(e.KEY_ENTER); film("10-sheet-leaves", [0.2, 0.6])
    settle(8); click(*row(own(DOC), 2)); wait(lambda: own(SHEET)); film("11-sheet-comes", [0.2, 0.8])
settle(8); key(e.KEY_ENTER); wait(lambda: not own(SHEET)); settle()

# --- Opening and closing
w = own(SECOND); away(); time.sleep(0.5)
with slowly(0.1):
    click(*button(w, 0)); film("12-closing", [0.2, 0.6, 1.2])
check("nothing is left of a closed window", settle(8) and not own(SECOND), windows())
go("Foot")
with slowly(0.1): click(*middle("Foot")); away(); wait(lambda: titled("foot"), 10); film("13-opening", [0.1, 0.5, 1, 2])
settle(8); foot = titled("foot"); click(foot[0] + 200, foot[1] + 60); away(); settle(); time.sleep(0.5); shot("14-open")
mdbg.send("reset"); key(CMD, e.KEY_W); wait(lambda: not titled("foot")); settle(); stats("closing")

# --- Full screen
doc = own(DOC); click(doc[0] + 210, doc[1] + 19); away(); time.sleep(0.5)
with slowly(0.1): key(CTRL, CMD, e.KEY_F); film("15-fills", [0.3, 1, 2, 3.5])
check("it fills the screen", settle(8) and wait(lambda: any(w[4] == "fullscreen" and near(w[:4], (0, 0, WIDTH, HEIGHT), 0) for w in windows())), windows()); shot("16-full")
with slowly(0.1): key(CTRL, CMD, e.KEY_F); film("17-leaves", [0.3, 1, 2, 3.5])
settle(8); check("and goes back", at(DOC, doc), (doc, windows()))
mdbg.send("reset"); key(CTRL, CMD, e.KEY_F); settle(); stats("full screen"); key(CTRL, CMD, e.KEY_F); settle()

# --- Menus
move(70, 12); time.sleep(0.2); press(True); press(False); wait(popups); time.sleep(0.3); shot("18-menu")
with slowly(0.1): key(e.KEY_ESC); film("19-menu-leaves", [0.1, 0.6])
settle(8); check("no menu is left", not popups()); away(); shot("20-no-menu")

# --- A drag that nothing takes
app = subprocess.Popen(["python3", f"{HERE}/apps/drag_source.py", "/tmp/shell/files/Alpha.txt"], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display()}); atexit.register(app.kill)
check("a source", wait(lambda: any("drag" in w[5] for w in windows()), 10)); settle(); time.sleep(0.3)
w = next(w for w in windows() if "drag" in w[5]); a = (w[0] + w[2] / 2, w[1] + w[3] / 2 + 10)
move(*a); time.sleep(0.1); press(True)
b = (WIDTH - 200, HEIGHT - 250)
for i in range(1, 60): move(a[0] + (b[0] - a[0]) * i / 59, a[1] + (b[1] - a[1]) * i / 59)
time.sleep(0.3); shot("21-dragged")
with slowly(0.1): press(False); film("22-flies-back", [0.2, 1, 2.5])
check("it is gone at last", settle(8)); shot("23-landed"); app.kill(); settle()
finish()
