#!/usr/bin/env python3
"""The lock screen on several screens, one of which comes and goes meanwhile, and from right to left.
Needs what lock_test needs."""
import subprocess
from status_rig import *
def lock(): return dict(p.split("=") for p in mdbg.send("lock").split())
def locked(): return lock()["locked"] == "true"
def ready(): return wait(lambda: lock()["connected"] == "true" and lock()["shown"] == "1.00" and lock()["cover"] == "1.00", 8)
def screens(): return [l.split() for l in mdbg.send("screens").splitlines()]
def picture(screen, name=None):
    ppm = f"{os.environ['XDG_RUNTIME_DIR']}/screen.ppm"; os.path.exists(ppm) and os.remove(ppm); mdbg.send(f"screenshot {ppm} {screen}")
    if not wait(lambda: os.path.exists(ppm) and os.path.getsize(ppm) > 1000, 5): return None
    time.sleep(0.2); data = open(ppm, "rb").read()
    if name: subprocess.run(["python3", "-c", "import sys; from PIL import Image; Image.open(sys.argv[1]).save(sys.argv[2])", ppm, f"{OUT}/{name}.png"])
    _, size, _, rgb = data.split(b"\n", 3); return (*map(int, size.split()), rgb)
def plain(p):
    """How much looks like a window. The clock has the same colour in places."""
    w, h, rgb = p; clock = lambda i: i // w < 280 and abs(i % w - w / 2) < 150
    return sum(rgb[3 * i:3 * i + 3] == b"\xf6\xf6\xf8" and not clock(i) for i in range(0, w * h, 41))
def lock_now(): key(e.KEY_LEFTCTRL, e.KEY_LEFTMETA, e.KEY_Q); return wait(locked) and ready()
def unlock(): type_text("larkspur"); key(e.KEY_ENTER); return wait(lambda: not locked() and lock()["cover"] == "0.00", 6)
def start(*command, **env):
    p = subprocess.Popen(command, env={**os.environ, "WAYLAND_DISPLAY": mdbg.display(), **env}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); atexit.register(p.kill); return p

wait(lambda: part(CLOCK)); calm(); mdbg.send("screen-add 1600 1000 1"); calm(); time.sleep(1); second = screens()[1]
gallery = os.path.expanduser("~/larkspur/apps/Gallery/.build/release/Gallery"); count = len(windows())
start(gallery); wait(lambda: len(windows()) > count, 8); calm()
check("there are two screens", len(screens()) == 2, screens()); seen = [plain(picture(s[0])) for s in screens()]; check("windows can be seen before", max(seen) > 1000, seen)
check("it locks", lock_now(), lock()); time.sleep(0.6); seen = [plain(picture(s[0], f"1-screen-{i + 1}")) for i, s in enumerate(screens())]; check("nothing of them is left on any", max(seen) == 0, seen)
mdbg.send(f"screen-remove {second[0]}"); calm(); check("unplugging one leaves it locked", locked() and plain(picture(screens()[0][0])) == 0, lock())
mdbg.send("screen-add 1280 720 1"); seen = []
for _ in range(12): seen += [plain(p) for p in [picture(screens()[-1][0])] if p]
check("a new one never shows the desktop", seen and max(seen) == 0 and locked(), seen); time.sleep(0.5); picture(screens()[-1][0], "2-new-screen"); check("the password still opens it", unlock(), lock())
first = screens()[0][0]; mdbg.send(f"screen-remove {first}"); calm(); check("without the main screen it locks as well", lock_now(), lock()); time.sleep(0.4); check("and opens", unlock(), lock())
finish()
