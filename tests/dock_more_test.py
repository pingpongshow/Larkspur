#!/usr/bin/env python3
"""The Dock with files from other apps, full screen, more screens, and after a crash.
Needs SHELL_BAR=1; the app is the Gallery's page "menus"."""
from dock_rig import *
HERE = os.path.dirname(os.path.abspath(__file__))
ENV = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
wait(lambda: "Gallery" in names(), 10); time.sleep(0.8); away()

# --- Files from another app
open("/tmp/shell/files/ToTrash.txt", "w").close(); os.makedirs("/tmp/shell/More", exist_ok=True)
def source(*files):
    app = subprocess.Popen(["python3", f"{HERE}/apps/drag_source.py", *files], env=ENV); atexit.register(app.kill)
    wait(lambda: any("drag" in w[5] for w in windows()), 10); settle(); time.sleep(0.3); return app
def pick():
    w = next(w for w in windows() if "drag" in w[5]); x, y = w[0] + w[2] / 2, w[1] + w[3] / 2 + 10
    move(x, y); time.sleep(0.1); press(True)
    for i in range(12): move(x + i * 3, y + i * 3)
    time.sleep(0.15); return x + 33, y + 33
def carry(a, b, steps=40):
    for i in range(1, steps + 1): move(a[0] + (b[0] - a[0]) * i / steps, a[1] + (b[1] - a[1]) * i / steps)
    time.sleep(0.5)
app = source("/tmp/shell/files/ToTrash.txt"); a = pick(); shot("01-carry"); carry(a, middle("Trash")); shot("02-over-trash"); press(False)
check("a file dropped on the trash goes there", wait(lambda: os.path.exists(TRASH + "/files/ToTrash.txt") and os.path.exists(TRASH + "/info/ToTrash.txt.trashinfo")), os.listdir("/tmp/shell/files"))
info = open(TRASH + "/info/ToTrash.txt.trashinfo").read(); check("with a note of where it was", "Path=/tmp/shell/files/ToTrash.txt\n" in info and "DeletionDate=20" in info, info)
app.kill(); wait(lambda: not any("drag" in w[5] for w in windows()))
app = source("/tmp/shell/More"); a = pick(); x, y, w, h = frame("Trash"); carry(a, (x - 4, y + 25)); shot("03-gap"); before = names(); press(False)
check("a folder dropped beside it stays in the Dock", saved(lambda s: [p["path"] for p in s["stacks"]] == ["/tmp/shell/files", "/tmp/shell/More"]) and wait(lambda: "More" in names()), (settings()["stacks"], names())); away()
check("no gap is left", wait(lambda: "" not in [n.get_name() for n in children(toolbar())] and frame("Trash")[0] - frame("More")[0] < 70), frame("Trash"))
app.kill(); wait(lambda: not any("drag" in w[5] for w in windows()))
app = source("/tmp/shell/data/applications/slow-app.desktop"); right("Slow"); choose("Options", "Remove from Dock"); wait(lambda: "Slow" not in names()); away(); still()
a = pick(); x, y, w, h = frame("Foot"); carry(a, (x - 3, y + 25)); shot("03-app-gap"); press(False)
check("an app dropped between others is kept there", saved(lambda s: s["apps"].index("slow-app") == s["apps"].index("foot") - 1), settings()["apps"]); away()
app.kill(); wait(lambda: not any("drag" in w[5] for w in windows()))
app = source("/tmp/shell/files/Alpha.txt"); a = pick(); carry(a, middle("Text Editor")); shot("04-open-with"); press(False)
check("a file dropped on an app opens in it", wait(lambda: any("TextEditor" in (w[5] or "") for w in windows()), 12), windows()); settle(); time.sleep(0.5); shot("05-opened")
check("no file was moved", os.path.exists("/tmp/shell/files/Alpha.txt")); app.kill(); settle()
key(CMD, e.KEY_W); settle(); away()
shared = source("/tmp/shell/files/Alpha.txt"); a = pick(); carry(a, (WIDTH / 2, 300)); press(False); time.sleep(0.3)
check("a drop on nothing does nothing", os.path.exists("/tmp/shell/files/Alpha.txt") and not popups()); shared.kill(); settle()

# --- Holding the button opens the menu
go("Foot"); press(True); ok = wait(lambda: menus(), 2); pump(0.3); shot("06-hold"); press(False); time.sleep(0.2)
check("holding opens the menu, which stays", ok and popups() and "foot" not in apps(), (popups(), apps())); key(e.KEY_ESC); wait(lambda: not popups()); away()

# --- Full screen
w = titled("Gallery"); click(w[0] + 200, w[1] + 15); key(CMD, CTRL, e.KEY_F); settle(); check("full screen sends it away", wait(lambda: float(dock()["shown"]) == 0), dock()); time.sleep(0.2); shot("07-full")
move(WIDTH / 2, HEIGHT - 1); check("the mouse at the edge brings it", wait(lambda: float(dock()["shown"]) == 1), dock()); time.sleep(0.3); shot("08-full-dock")
away(); wait(lambda: float(dock()["shown"]) == 0); key(CMD, CTRL, e.KEY_F); settle(); check("and back", wait(lambda: float(dock()["shown"]) == 1), dock())

# --- The shell crashes while a window is minimized
w = titled("Gallery"); click(w[0] + 200, w[1] + 15); key(CMD, e.KEY_M); wait(lambda: any("minimized" in note(n) for n in names())); settle()
before, kept = names(), dock()["rooms"]; pid = subprocess.run(["pgrep", "-x", "larkspur-shell"], capture_output=True, text=True).stdout.split()[0]
os.kill(int(pid), 11); time.sleep(0.3); check("windows do not jump meanwhile", dock()["rooms"] == kept, (dock(), kept))
check("the Dock comes back as it was", wait(lambda: names() == before, 10), (before, names())); settle(); time.sleep(0.5); shot("09-after-crash")
name = next(n for n in names() if "minimized" in note(n)); go(name); click(*middle(name)); check("and works", wait(lambda: "Gallery" in apps()), apps()); settle()

# --- Another screen
mdbg.send("screen-add 1600 1000 1"); settle(); time.sleep(0.5); main = dock()["screen"]
screens = [l.split() for l in mdbg.send("screens").splitlines()]; other = next(s for s in screens if s[0] != main)
check("it stays on its screen", dock()["screen"] == main, dock()); 
rel = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_REL: [e.REL_X, e.REL_Y]}, name="larkspur-test-relative"); time.sleep(0.8)
def push(screen):
    """Moves against the lower edge of a screen and stays there."""
    x, y = int(screen[1]) + int(screen[3]) / 2, int(screen[2]) + int(screen[4]) + 40
    for _ in range(300):
        px, py = map(float, mdbg.send("pointer").split()[:2]); dx, dy = x - px, y - py
        if abs(dx) < 2 and py > y - 43: break
        rel.write(e.EV_REL, e.REL_X, max(-50, min(50, int(dx * 0.7)))); rel.write(e.EV_REL, e.REL_Y, max(-50, min(50, int(dy)))); rel.syn(); time.sleep(0.01)
push(other); check("pushing against the edge of another brings it there", wait(lambda: dock()["screen"] == other[0] and float(dock()["shown"]) == 1), dock())
check("with all that is on it", wait(lambda: "Trash" in names() and len(buttons()) >= 8), names())
push(next(s for s in screens if s[0] == main)); check("and back", wait(lambda: dock()["screen"] == main and float(dock()["shown"]) == 1), dock())
push(other); wait(lambda: dock()["screen"] == other[0]); mdbg.send(f"screen-remove {other[0]}"); check("it comes back when its screen is unplugged", wait(lambda: dock()["screen"] == main and "Trash" in names(), 8), dock())
finish()
