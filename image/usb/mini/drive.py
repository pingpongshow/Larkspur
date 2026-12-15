# drive.py STEP... : mouse and keys on the mini PC. "move X Y", "click X Y", "wheel N", "pad DY STEPS", "type TEXT", "key NAME+NAME", "wait S"
import sys, time
sys.path[:0] = ["/opt/ev", "/opt/larkspur/tests"]
import glob
for p in glob.glob("/opt/ev/**/dist-packages", recursive=True) + glob.glob("/opt/ev/**/site-packages", recursive=True): sys.path.insert(0, p)
from evdev import UInput, AbsInfo, ecodes as e
W, H = 3440, 1440
m = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_ABS: [(e.ABS_X, AbsInfo(0, 0, W, 0, 0, 0)), (e.ABS_Y, AbsInfo(0, 0, H, 0, 0, 0))], e.EV_REL: [e.REL_WHEEL, e.REL_WHEEL_HI_RES]}, name="drive mouse")
k = UInput({e.EV_KEY: list(range(1, 248))}, name="drive keys"); time.sleep(0.8)
def key(*c):
    for x in c: k.write(e.EV_KEY, x, 1); k.syn(); time.sleep(0.01)
    for x in reversed(c): k.write(e.EV_KEY, x, 0); k.syn(); time.sleep(0.01)
PL = {" ": e.KEY_SPACE, ".": e.KEY_DOT, "/": e.KEY_SLASH, "-": e.KEY_MINUS, ",": e.KEY_COMMA, ":": (e.KEY_LEFTSHIFT, e.KEY_SEMICOLON), "?": (e.KEY_LEFTSHIFT, e.KEY_SLASH), "=": e.KEY_EQUAL}
def move(x, y): m.write(e.EV_ABS, e.ABS_X, int(x)); m.write(e.EV_ABS, e.ABS_Y, int(y)); m.syn(); time.sleep(0.03)
def button(b):
    for d in (1, 0): m.write(e.EV_KEY, b, d); m.syn(); time.sleep(0.04)
for s in sys.argv[1:]:
    c, _, a = s.partition(" ")
    if c == "move": move(*map(float, a.split()))
    elif c in ("click", "right", "middle", "double"):
        move(*map(float, a.split())); [button({"right": e.BTN_RIGHT, "middle": e.BTN_MIDDLE}.get(c, e.BTN_LEFT)) for _ in range(2 if c == "double" else 1)]
    elif c == "wheel":
        n, gap = (a.split() + ["0.05"])[:2]; n = int(n)
        for _ in range(abs(n)): m.write(e.EV_REL, e.REL_WHEEL, -1 if n > 0 else 1); m.write(e.EV_REL, e.REL_WHEEL_HI_RES, -120 if n > 0 else 120); m.syn(); time.sleep(float(gap))
    elif c == "type":
        for ch in a:
            x = PL.get(ch) or (getattr(e, "KEY_" + ch.upper()) if ch.islower() or ch.isdigit() else (e.KEY_LEFTSHIFT, getattr(e, "KEY_" + ch.upper()))); key(*(x if isinstance(x, tuple) else (x,))); time.sleep(0.02)
    elif c == "key": key(*[getattr(e, "KEY_" + n) for n in a.split("+")])
    elif c == "wait": time.sleep(float(a))
time.sleep(0.2)
