#!/usr/bin/env python3
"""Pictures and films with several screens of different sharpness. Expects SHELL_BAR=1 PREVIEW_HOME=1 CAPTURE=1 ARGS=Pictures/Scene.png."""
from PIL import Image, ImageChops
from app_rig import *
HOME = "/tmp/preview-home"; DESK = HOME + "/Desktop"; CHOICES = HOME + "/.config/larkspur/screenshot.json"
app = App("Preview", "Preview", HOME); tool = App("Screenshot", "Screenshot", HOME); tool.log = "/tmp/Screenshot.log"; env = app.env
def files(): return sorted((f for f in os.listdir(DESK) if not f.startswith(".")), key=lambda f: os.path.getmtime(f"{DESK}/{f}"))
def choices(**k):
    old = json.load(open(CHOICES)) if os.path.exists(CHOICES) else {}; open(CHOICES, "w").write(json.dumps({**old, **k})); time.sleep(0.3)
def newest(): return Image.open(f"{DESK}/{files()[-1]}")
def after(act, timeout=10):
    """The picture that comes of it."""
    old = set(files()); act(); ok = wait(lambda: set(files()) - old, timeout); time.sleep(0.15); return newest() if ok else None
def cover(): return tool.has("Close", BUTTON) or any(n.get_name().startswith(("Capture ", "Record ")) for n in tool.nodes(None, ("panel", "grouping", "group")))
def alike(a, b): return max(x[1] for x in ImageChops.difference(a.convert("RGB"), b.convert("RGB")).getextrema())
def cross(): return "crosshair" in cursor().lower()
def thumb(): return [n for n in tool.nodes("Screenshot", BUTTON) + tool.nodes("Screen Recording", BUTTON) if n.get_description()]
P = int(WIDTH * SCALE), int(HEIGHT * SCALE)
def px(v): return round(v * SCALE)
check("the app is there", wait(lambda: app.title() == "Scene.png", 10), app.titles()); settle(); pump(0.5)


def screens(): return [l.split() for l in mdbg.send("screens").splitlines()]
# --- Nowhere to put it
choices(folder="/usr"); key(CMD, SHIFT, e.KEY_3); check("it says that there is no place", wait(lambda: tool.has("The screenshot can’t be saved."), 10), tool.said()); settle(); shot("01-problem"); tool.press("OK"); check("and no more", wait(lambda: not tool.has("OK", BUTTON)))
subprocess.run(["pkill", "-x", "Screenshot"]); time.sleep(0.5); choices(folder=None)

mdbg.send("screen-add 1600 1000 2"); check("there are two screens", wait(lambda: len(screens()) == 2)); settle(); pump(1.5); two = screens()[1]; print("     ", screens())
X, Y, W2, H2, S2 = map(float, two[1:6])
WHOLE = max(float(s[1]) + float(s[3]) for s in screens()), max(float(s[2]) + float(s[4]) for s in screens())
def go(x, y): mdbg.send(f"pointer {X + x} {Y + y}")
Q = round(W2 * S2), round(H2 * S2)

# --- All of them
old = set(files()); key(CMD, SHIFT, e.KEY_3); check("a picture of each", wait(lambda: len(set(files()) - old) == 2, 10), files()); pump(0.5)
new = sorted(set(files()) - old, key=len); check("the second one has a number", new[1] == new[0].replace(".png", " (2).png"), new)
sizes = [Image.open(f"{DESK}/{f}").size for f in new]; check("each in full", sizes == [P, Q], (sizes, P, Q))

# --- The bar is on both, and only one has a selection
key(CMD, SHIFT, e.KEY_5); check("a bar on each", wait(lambda: len(tool.nodes("Capture", BUTTON)) == 2), tool.said()); settle()
tool.nodes("Capture Selected Area", BUTTON + ("toggle button", "radio button", "check box"))[-1].do_action(0); pump(0.4)
def chosen(): return [n for n in tool.nodes("Capture Selected Area") if "pixels" in (n.get_description() or "")]
check("selections", wait(lambda: chosen()), tool.said()); key(e.KEY_RIGHT); pump(0.2)
got = after(lambda: key(e.KEY_ENTER)); check("a picture of one of them", got and near(got.size, (P[0] / 2, P[1] / 2), 3) or near(got.size, (Q[0] / 2, Q[1] / 2), 3), got and got.size); wait(lambda: not tool.has("Capture", BUTTON))

# --- A film of a screen that goes away
wait(lambda: not thumb(), 9); n = len(files()); key(CMD, SHIFT, e.KEY_5); wait(lambda: len(tool.nodes("Capture", BUTTON)) == 2); settle()
tool.nodes("Record Entire Screen", BUTTON + ("toggle button", "radio button", "check box"))[0].do_action(0); wait(lambda: len(tool.nodes("Record", BUTTON)) == 2); settle(); tool.nodes("Record", BUTTON)[0].do_action(0)
stop = lambda: [n for n in everything(shell()) if n.get_name() == "Stop Screen Recording"]; check("it records", wait(stop, 6)); time.sleep(1.0); mdbg.send("screen-remove " + two[0]); check("one screen is left", wait(lambda: len(screens()) == 1, 5)); time.sleep(1.0)
check("a film of the other goes on", stop()); stop()[0].do_action(0); check("until it is ended", wait(lambda: not stop() and len(files()) == n + 1, 10), files())
key(CMD, SHIFT, e.KEY_4); check("selecting works as before", wait(cross)); mdbg.send("screen-add 1200 800 1"); wait(lambda: len(screens()) == 2); check("another screen ends it", wait(lambda: not cover(), 4), tool.said())
check("nothing crashed", not tool.crashed(), tool.crashed()); finish()
