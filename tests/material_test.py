#!/usr/bin/env python3
"""Blur behind windows: it looks right, follows what is behind, costs nothing
while nothing changes there, and never differs from a picture made afresh.

Expects the Materials app as the only one. COST=1 also measures what a blur costs.
"""
import os
from rig import *

def count(): return int(mdbg.send("blur").split()[2])
def pictures(): return int(mdbg.send("blur").split()[1])
def window(title_width): return next(w for w in windows() if w[2] == title_width)
def title(w): return (w[0] + w[2] * 0.75, w[1] + 19)

def pixel(picture, x, y):
    w, _, data = picture
    i = (round(y * SCALE) * w + round(x * SCALE)) * 3
    return tuple(data[i:i + 3])

def row(picture, x, y, width): return [pixel(picture, x + dx, y) for dx in range(0, width, 2)]
def sidebar_row(picture, w): return row(picture, w[0] + 8, w[1] + 230, 170)
def panel_row(picture, w): return row(picture, w[0] + w[2] - 210, w[1] + 248, 172)  # Below its last item.
def title_row(picture, w): return row(picture, w[0] + 80, w[1] + 6, w[2] - 100)

def spread(row):
    """How much the colour varies along a row, 0 to 255."""
    return max(max(p[c] for p in row) - min(p[c] for p in row) for c in range(3))

def same_when_fresh(name):
    """What the server kept up to date must equal a complete redraw."""
    kept = shot(name)
    mdbg.send("blur-forget"); settle(); time.sleep(0.2)
    fresh = shot(name + "-fresh")
    worst = max(abs(a - b) for a, b in zip(kept[2], fresh[2]))
    return worst, kept

BACK, FRONT = 700, 620
check("two windows", sorted(w[2] for w in windows()) == [FRONT, BACK], windows())
# Put the plain window half over the pattern, then use it.
f, b = window(FRONT), window(BACK)
drag(title(f), (title(f)[0] + 60, title(f)[1] + 70)); settle()
f = window(FRONT)
move(f[0] + 300, f[1] + 300); time.sleep(0.5)

worst, picture = same_when_fresh("01-active")
check("updates equal a fresh picture", worst <= 1, worst)
check("the panel shows the colours behind it", spread(panel_row(picture, f)) > 25, spread(panel_row(picture, f)))
for part, shown in ("sidebar", sidebar_row(picture, f)), ("title bar", title_row(picture, f)):
    check(f"the {part} is solid", spread(shown) <= 2, spread(shown))
dark = os.environ.get("LARKSPUR_APPEARANCE") == "dark"
shades = panel_row(picture, f)
check("text on it stays readable", all(max(p) < 135 if dark else min(p) > 120 for p in shades), shades)
check("only the panel needs a picture", pictures() == 1, mdbg.send("blur"))

n = count(); time.sleep(1.0); check("no work while nothing changes", count() == n, count() - n)
click(f[0] + 400, f[1] + 72); n = count(); type_text("hello there"); time.sleep(0.3)
check("typing on top blurs nothing again", count() == n, count() - n)
key(e.KEY_TAB)  # A blinking text cursor would differ between two pictures.

# --- Dragging it across the pattern
n = count(); mdbg.send("reset")
drag(title(f), (title(f)[0] - 130, title(f)[1] + 45), seconds=1.2); settle(); f = window(FRONT)
moved = count() - n; stats("dragging")
worst, _ = same_when_fresh("02-dragged")
check("correct after dragging", worst <= 1, worst); print(f"      {moved} updates during the drag")

# --- Something moving behind it
button = (f[0] + 300, f[1] + 38 + 79)
n = count(); mdbg.send("reset"); click(*button); time.sleep(2); stats("moving behind"); moving = count() - n
check("follows what moves behind", moving > 60, moving)
click(*button); settle(); time.sleep(0.2)
worst, _ = same_when_fresh("03-moved-behind")
check("correct after that", worst <= 1, worst)

# --- Zoomed, where the window covers the screen, and back
double = lambda: (click(*title(window_now()), times=2), time.sleep(1.0), settle())
window_now = lambda: windows()[-1]
double(); worst, _ = same_when_fresh("04-zoomed"); check("correct when zoomed", worst <= 1, worst)
double(); worst, _ = same_when_fresh("05-zoomed-back"); check("correct when back", worst <= 1, worst)

# --- Minimised: the panel behind the small window is a material too
w = window_now(); click(w[0] + 40, w[1] + 19); time.sleep(1.0); settle()
worst, _ = same_when_fresh("06-minimized"); check("correct in the shelf", worst <= 1, worst)
small = next(w for w in windows() if w[4] == "minimized")
click(small[0] + small[2] / 2, small[1] + small[3] / 2); time.sleep(1.0); settle()

# --- Covered by another window
f, b = window(FRONT), window(BACK)
click(b[0] + b[2] - 8, b[1] + 19); time.sleep(0.6); settle()
shot("07-covered")
check("a covered material keeps no picture", pictures() == 0, mdbg.send("blur"))

if os.environ.get("COST"):
    click(f[0] + 300, f[1] + f[3] - 12); time.sleep(0.6); settle()
    f = window_now(); button = (f[0] + 300, f[1] + 38 + 79)
    mdbg.send("blur-timing on"); click(*button); time.sleep(3)
    print("      " + mdbg.send("blur").splitlines()[1]); click(*button); mdbg.send("blur-timing off")
finish()
