#!/usr/bin/env python3
"""Several screens: each with its own scale, plugged in and removed while in use.

Expects the server with LARKSPUR_DEBUG=1 and the Gallery app on its first page.
The second screen exists in memory only; the first is the real one.
"""
from rig import *

rel = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_REL: [e.REL_X, e.REL_Y]}, name="larkspur-test-relative")
time.sleep(0.6)

def screens():
    out = {}
    for line in mdbg.send("screens").splitlines():
        name, x, y, w, h, scale, hz, kind = line.split()[:8]
        out[name] = (int(x), int(y), int(w), int(h), float(scale), int(hz), kind)
    return out
def pointer(): return tuple(map(float, mdbg.send("pointer").split()[:2]))
def go(x, y):
    """The absolute mouse only reaches the main screen."""
    for _ in range(400):
        px, py = pointer(); dx, dy = x - px, y - py
        if abs(dx) < 1 and abs(dy) < 1: return True
        step = lambda d: max(-60, min(60, int(d * 0.7) or (d > 0) - (d < 0)))
        rel.write(e.EV_REL, e.REL_X, step(dx)); rel.write(e.EV_REL, e.REL_Y, step(dy)); rel.syn(); time.sleep(0.008)
    return False
def hold(down): rel.write(e.EV_KEY, e.BTN_LEFT, int(down)); rel.syn(); time.sleep(0.05)
def rel_drag(a, b): go(*a); hold(True); go(*b); hold(False); settle()
def frame(size):
    found = [w for w in windows() if near(w[2:4], size)]
    return found[-1] if found else None
def picture(name, screen):
    import os
    ppm = f"{mdbg.RUNTIME}/{name}.ppm"
    if os.path.exists(ppm): os.unlink(ppm)
    mdbg.send(f"screenshot {ppm} {screen}")
    end = time.time() + 4
    while not os.path.exists(ppm) and time.time() < end: time.sleep(0.02)
    _, size, _, rgb = open(ppm, "rb").read().split(b"\n", 3); os.unlink(ppm)
    w, h = map(int, size.split())
    rows = b"".join(b"\0" + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    chunk = lambda t, d: mdbg.struct.pack(">I", len(d)) + t + d + mdbg.struct.pack(">I", mdbg.zlib.crc32(t + d))
    open(f"{OUT}/{name}.png", "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", mdbg.struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", mdbg.zlib.compress(rows, 6)) + chunk(b"IEND", b""))
    return w, h, rgb
def at(p, x, y): i = (y * p[0] + x) * 3; return tuple(p[2][i:i + 3])

DOC, SECOND = (420, 368), (300, 198)
end = time.time() + 5
while not (frame(DOC) and frame(SECOND)) and time.time() < end: time.sleep(0.05)
settle()
main = next(iter(screens())); W, H = screens()[main][2:4]
check("one screen to begin with", len(screens()) == 1, screens())

# --- A second screen at 2x
before = windows()
mdbg.send("screen-add 2560 1600 2"); settle()
s = screens()
check("a second screen lies to the right, in points", s.get("Test-1", ())[:5] == (W, 0, 1280, 800, 2.0), s)
check("and leaves the windows alone", windows() == before, (before, windows()))
check("the mouse can go there", go(W + 400, 300), pointer())
go(W - 200, 300); go(W + 1500, 900)
check("but not beyond it", near(pointer(), (W + 1280, 800)), pointer())

doc = frame(DOC)
rel_drag((doc[0] + 300, doc[1] + 19), (W + 500, 200))
moved = frame(DOC)
check("a window can be dragged over", near(moved[:2], (W + 200, 181), 3), moved)
time.sleep(0.4); p = picture("01-second-screen", "Test-1")
check("the second screen has its own resolution", p[:2] == (2560, 1600), p[:2])
# Sharp there: a button's one-point hairline spans pixels of the real 2x grid.
x, y = (moved[0] - W) * 2, moved[1] * 2
check("the window is drawn on it", at(p, x + 60, y + 600) != at(p, x - 100, y + 600), (at(p, x + 60, y + 600), at(p, x - 100, y + 600)))
glyphs = {at(p, x + i, y + j) for i in range(300, 540) for j in range(24, 52)}
single = sum(at(p, x + 300 + 2 * i, y + j) != at(p, x + 301 + 2 * i, y + j) for i in range(120) for j in range(24, 52))
check("with text at full sharpness", len(glyphs) > 20 and single > 60, (len(glyphs), single))

# --- Zoom and full screen there
go(moved[0] + 300, moved[1] + 19); hold(True); hold(False); hold(True); hold(False); time.sleep(0.3); settle()
check("zooming fills that screen", near(next((w[:4] for w in windows() if w[4] == "zoomed"), ()), (W, 0, 1280, 800)), windows())
go(W + 640, 19); hold(True); hold(False); hold(True); hold(False); time.sleep(0.3); settle()
check("and back", near(frame(DOC)[:2], moved[:2], 3), windows())
key(CTRL, CMD, e.KEY_F); time.sleep(0.3); settle()
check("full screen covers that screen only", near(next((w[:4] for w in windows() if w[4] == "fullscreen"), ()), (W, 0, 1280, 800)), windows())
key(CTRL, CMD, e.KEY_F); time.sleep(0.3); settle()

# --- Unplugged and plugged in again
moved = frame(DOC)
mdbg.send("screen-remove Test-1"); settle(); time.sleep(0.2); settle()
here = frame(DOC)
check("when unplugged its window moves to the other screen", len(screens()) == 1 and near(here[:2], (moved[0] - W, moved[1]), 3), (moved, here))
check("the pointer too", pointer()[0] <= W, pointer())
mdbg.send("screen-add 2560 1600 2"); settle()
check("when plugged in again the window goes back", near(frame(DOC)[:2], moved[:2], 3), (moved, frame(DOC)))
mdbg.send("screen-remove Test-1"); settle()
here = frame(DOC)
drag((here[0] + 300, here[1] + 19), (here[0] + 340, here[1] + 59)); settle()
put = frame(DOC)
mdbg.send("screen-add 2560 1600 2"); settle()
check("unless it was moved in the meantime", frame(DOC)[:2] == put[:2], (put, frame(DOC)))

# --- A smaller screen takes over from the real one
mdbg.send("screen-remove Test-1"); mdbg.send("screen-add 1000 600 1"); settle()
doc, second = frame(DOC), frame(SECOND)
mdbg.send(f"screen-unplug {main}"); settle(); time.sleep(0.2); settle()
s = screens()
check("without the main screen the other becomes the main one", list(s) == ["Test-1"] and s["Test-1"][:2] == (0, 0), s)
check("all windows are on it", all(w[0] >= 0 and w[1] >= 0 and w[0] + w[2] <= 1000 and w[1] + w[3] <= 600 for w in windows()), windows())
picture("02-small-screen", "Test-1")
mdbg.send(f"screen-plug {main}"); settle(); time.sleep(0.3); settle()
check("the real screen comes back as the main one", list(screens())[0] == main and len(screens()) == 2, screens())
check("with the windows where they were", near(frame(DOC)[:2], doc[:2]) and near(frame(SECOND)[:2], second[:2]), (doc, second, windows()))
shot("03-real-screen-again")

# --- No screen at all
mdbg.send("screen-remove Test-1"); mdbg.send(f"screen-unplug {main}"); time.sleep(0.5)
s = screens()
check("with nothing plugged in there is a stand-in", len(s) == 1 and next(iter(s.values()))[6] == "stand-in", s)
key(CMD, e.KEY_M); time.sleep(1.5)
check("where windows still work", any(w[4] == "minimized" for w in windows()), windows())
mdbg.send(f"screen-plug {main}"); settle(); time.sleep(0.3); settle()
check("and the real one takes over again", list(screens()) == [main], screens())
check("with all windows on it", all(0 <= w[0] < W and 0 <= w[1] < H for w in windows()), windows())
thumb = next(w for w in windows() if w[4] == "minimized"); click(thumb[0] + thumb[2] / 2, thumb[1] + thumb[3] / 2); settle()
check("and minimized ones can be restored", not any(w[4] == "minimized" for w in windows()), windows())
for i in range(12): mdbg.send("screen-add 1920 1080 1.5"); mdbg.send("screen-remove Test-1"); mdbg.send(f"screen-unplug {main}"); mdbg.send(f"screen-plug {main}")
settle(); shot("04-after-many-changes")
check("many quick changes do no harm", list(screens()) == [main] and len(windows()) == 2, (screens(), windows()))
type_text("a"); check("apps still answer", settle())
finish()
