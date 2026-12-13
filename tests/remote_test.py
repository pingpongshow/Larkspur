#!/usr/bin/env python3
"""Uses the session through the remote desktop, as someone at another computer.

Expects the Hello app as the only window and the server started with
LARKSPUR_REMOTE_DESKTOP. CONFIG names the remote desktop's settings.
"""
import os, subprocess
from rig import *
from rfb import Viewer

CONFIG = os.environ.get("CONFIG", os.path.expanduser("~/.local/share/larkspur-test/remote/config"))
settings = dict(line.split("=", 1) for line in open(CONFIG).read().split())
port = int(settings["port"])
SHIFT_L, ALT_L, SUPER_L = 0xffe1, 0xffe9, 0xffeb

def connect(password=settings["password"]): return Viewer("127.0.0.1", port, settings["username"], password)
def name(): return value("name: ")
def at_server(): return tuple(map(float, mdbg.send("pointer").split()[:2]))
def command(symbol):
    v.key(SUPER_L, 1); v.key(ord(symbol), 1); v.key(ord(symbol), 0); v.key(SUPER_L, 0); time.sleep(0.15)
def catch_up():
    """Takes updates until the picture has stayed the same for a while."""
    while v.update(timeout=1.5): pass

# --- Who gets in
lines = subprocess.run(["ss", "-Hltn", f"sport = :{port}"], capture_output=True, text=True).stdout.splitlines()
listening = [line.split()[3] for line in lines]
check("listens on this computer only", listening == [f"127.0.0.1:{port}"], listening)
try: connect("wrong"); refused = False
except (PermissionError, ConnectionError): refused = True
check("a wrong password is refused", refused)
seen = subprocess.run(["wayland-info"], capture_output=True, text=True, env=os.environ | {"WAYLAND_DISPLAY": mdbg.display()}).stdout
private = [n for n in ("screencopy", "virtual_pointer", "virtual_keyboard", "data_control") if n in seen]
check("ordinary apps cannot watch, click, type or read the clipboard", "wl_compositor" in seen and not private, private)

# --- The picture
v = connect()
check("the size is right", (v.width, v.height) == (round(WIDTH * SCALE), round(HEIGHT * SCALE)), (v.width, v.height))
check("a picture arrives", v.update(changes_only=False))
w = windows()[-1]
v.pointer((w[0] + w[2] / 2) * SCALE, (w[1] + 250) * SCALE); time.sleep(0.2)
check("the pointer follows", near(at_server(), (w[0] + w[2] / 2, w[1] + 250)), at_server())
catch_up()

def same(label):
    """Compares with the screen. The caret may blink in between."""
    _, _, real = shot(label.replace(" ", "-"))
    wrong = sum(abs(v.picture[i * 4 + c] - real[i * 3 + c]) > 3 for i in range(0, v.width * v.height, 7) for c in range(3))
    check(f"the picture matches the screen: {label}", wrong < 60, wrong)
same("remote at first")

# --- Mouse and keyboard
field = ((w[0] + 130) * SCALE, (w[1] + 154) * SCALE)
def click_remote(x, y):
    v.pointer(x, y); time.sleep(0.05); v.pointer(x, y, 1); time.sleep(0.05); v.pointer(x, y); time.sleep(0.1)
click_remote(*field)
v.type("hello"); check("typing", name() == "hello", name())
v.type(" World!?"); check("capitals and signs without Shift", name() == "hello World!?", name())
v.key(SHIFT_L, 1); v.type("AB"); v.key(SHIFT_L, 0); v.type("c")
check("and with Shift", name() == "hello World!?ABc", name())
command("a"); command("x"); check("Command-A, Command-X", name() == "", name())
command("v"); check("Command-V", name() == "hello World!?ABc", name())
v.key(ord("x"), 1); time.sleep(0.7); v.key(ord("x"), 0); held = name(); time.sleep(0.2)
check("a held key repeats, and stops", held.count("x") > 5 and name() == held, (held, name()))

# --- Clipboard, both ways
command("a"); v.copy("from afar"); time.sleep(0.4); command("v")
check("text copied at the viewer can be pasted", name() == "from afar", name())
command("a"); v.type("from here"); command("a"); command("c"); catch_up()
check("text copied here reaches the viewer", v.clipboard == b"from here", v.clipboard)

# --- Moving a window
x, y = (w[0] + 250) * SCALE, (w[1] + 18) * SCALE
v.pointer(x, y); v.pointer(x, y, 1)
started, frames = time.time(), 0
for i in range(1, 41):
    v.pointer(x + 4 * i * SCALE, y + 2 * i * SCALE, 1)
    frames += bool(v.update(timeout=1))
seconds = time.time() - started
v.pointer(x + 160 * SCALE, y + 80 * SCALE); settle()
moved = windows()[-1]
check("dragging a window", near(moved[:2], (w[0] + 160, w[1] + 80)), moved)
print(f"      {frames} pictures in {seconds:.2f} s while dragging: {frames / seconds:.0f} a second")
check("pictures keep coming meanwhile", frames >= 35 and frames / seconds > 10, (frames, seconds))
catch_up(); same("remote after dragging")

# --- Little work when nothing happens
click_remote(*((moved[0] + moved[2] - 12) * SCALE, (moved[1] + moved[3] - 12) * SCALE)); catch_up()
mdbg.send("reset"); v.update(timeout=3)
n = int(mdbg.send("stats").splitlines()[1].split("n=")[1].split()[0])
check("waiting for news costs no drawing", n <= 10, n)

# --- The connection breaks off in the middle
click_remote((moved[0] + 130) * SCALE, (moved[1] + 154) * SCALE); command("a")
v.key(SHIFT_L, 1); v.key(ord("Z"), 1); v.pointer(field[0], field[1], 1); time.sleep(0.1); v.close(); time.sleep(1)
before = name(); time.sleep(0.5)
check("keys and buttons are let go", name() == before and "held=false" in mdbg.send("pointer"), (before, name(), mdbg.send("pointer")))
v = connect(); v.update(changes_only=False)
check("and the next viewer can connect", v.width > 0)
click_remote((moved[0] + 130) * SCALE, (moved[1] + 154) * SCALE); command("a"); v.type("ok")
check("with nothing left held", name() == "ok", name())
v.close()
finish()
