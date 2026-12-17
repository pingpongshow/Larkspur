"""Virtual mouse and keyboard, and helpers shared by the end-to-end tests."""
import json, os, subprocess, sys, time
from evdev import AbsInfo, InputDevice, UInput, ecodes as e, list_devices
import mdbg

RANGE = 32767
LOG = "/tmp/hello.log"
others = []
OUT = sys.argv[1]
WIDTH, HEIGHT, SCALE = map(float, mdbg.send("screen").split())

# Ignore the person watching: their mouse and keyboard would disturb the test.
# The devices return to normal when the test ends.
for path in list_devices():
    device = InputDevice(path)
    if e.EV_KEY in device.capabilities():
        device.grab(); others.append(device)

mouse = UInput({
    # libinput delays the clicks of mice without a middle button by 50 ms.
    e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE],
    e.EV_ABS: [(a, AbsInfo(0, 0, RANGE, 0, 0, 0)) for a in (e.ABS_X, e.ABS_Y)],
}, name="larkspur-test-mouse")
keyboard = UInput({e.EV_KEY: list(range(1, 128)) + [e.KEY_BRIGHTNESSUP, e.KEY_BRIGHTNESSDOWN, e.KEY_KBDILLUMUP, e.KEY_KBDILLUMDOWN, e.KEY_MICMUTE, e.KEY_PLAYPAUSE, e.KEY_NEXTSONG, e.KEY_PREVIOUSSONG]}, name="larkspur-test-keyboard")
time.sleep(1)  # Let the server pick up the new devices.

CTRL, ALT, SHIFT, CMD = e.KEY_LEFTCTRL, e.KEY_LEFTALT, e.KEY_LEFTSHIFT, e.KEY_LEFTMETA
failures = 0

def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {name}  {'' if ok else detail}", flush=True)
    return ok

def finish():
    print("ALL PASSED" if not failures else f"{failures} FAILED")
    sys.exit(bool(failures))

# --- Input
def move(x, y):
    mouse.write(e.EV_ABS, e.ABS_X, round(x * RANGE / WIDTH))
    mouse.write(e.EV_ABS, e.ABS_Y, round(y * RANGE / HEIGHT))
    mouse.syn(); time.sleep(0.012)

def press(down):
    mouse.write(e.EV_KEY, e.BTN_LEFT, int(down)); mouse.syn(); time.sleep(0.03)

def click(x, y, times=1):
    move(x, y); time.sleep(0.04)
    for _ in range(times): press(True); press(False)
    time.sleep(0.05)

def drag(a, b, seconds=0.6, hz=120, release=True):
    move(*a); time.sleep(0.04); press(True)
    steps = int(seconds * hz)
    for i in range(1, steps + 1):
        t = i / steps; t = t * t * (3 - 2 * t)
        move(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
    if release: press(False); time.sleep(0.25)

def key(*keys, hold=0.012):
    for k in keys: keyboard.write(e.EV_KEY, k, 1); keyboard.syn(); time.sleep(0.008)
    time.sleep(hold)
    for k in reversed(keys): keyboard.write(e.EV_KEY, k, 0); keyboard.syn(); time.sleep(0.008)

PLAIN = {c.lower(): getattr(e, f"KEY_{c}") for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"}
PLAIN |= {" ": e.KEY_SPACE, ",": e.KEY_COMMA, ".": e.KEY_DOT, "'": e.KEY_APOSTROPHE, "-": e.KEY_MINUS}

SHIFTED = {":": e.KEY_SEMICOLON, "@": e.KEY_2, "+": e.KEY_EQUAL, "(": e.KEY_9, ")": e.KEY_0, "!": e.KEY_1, "#": e.KEY_3, "&": e.KEY_7, "?": e.KEY_SLASH}
def type_text(text):
    for c in text:
        key(*([SHIFT] if c.isupper() or c in SHIFTED else []), SHIFTED.get(c) or PLAIN[c.lower()])
    time.sleep(0.1)

# --- State
def windows():
    """(x, y, width, height, state, app) from back to front."""
    out = []
    for line in mdbg.send("windows").splitlines():
        x, y, w, h, state, app = (line.split() + [""])[:6]
        out.append((int(x), int(y), int(w), int(h), state, app))
    return out

def settle(timeout=4):
    time.sleep(0.05)
    end = time.time() + timeout
    while time.time() < end:
        if mdbg.send("animating").strip() == "false": return True
        time.sleep(0.02)
    return False

def near(a, b, tolerance=2):
    return all(abs(p - q) <= tolerance for p, q in zip(a, b))

def log():
    return open(LOG, encoding="utf-8").read().splitlines()

def value(prefix):
    """The last thing the app reported with this prefix."""
    time.sleep(0.12)
    lines = [l[len(prefix):] for l in log() if l.startswith(prefix)]
    return lines[-1] if lines else None

def shot(name):
    # DOC_SHOTS=1 keeps where the windows were, so pictures for the documentation can be cut to one.
    if os.environ.get("DOC_SHOTS"):
        with open(f"{OUT}/{name}.json", "w") as f: json.dump({"windows": windows(), "screen": mdbg.send("screen").strip()}, f)
    return mdbg.shot(f"{OUT}/{name}.png")
def stats(label):
    print(f"      {label}: " + mdbg.send("stats").strip().replace("\n", f"\n      {' ' * len(label)}  "))
def cursor(): return mdbg.send("cursor").strip()
