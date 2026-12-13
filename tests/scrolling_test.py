#!/usr/bin/env python3
"""Scrolling with a trackpad, a wheel, the scroll bar and the keyboard.

Expects the Gallery app on its scrolling page, logging to /tmp/hello.log.
"""
import re
from rig import *
from trackpad import Trackpad

pad = Trackpad()
wheel = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL, e.REL_HWHEEL]}, name="larkspur-test-wheel")
time.sleep(0.6)
def trace(name): return [tuple(map(float, l.split()[1:])) for l in log() if l.startswith(name + ":")]
def offset(name): return (trace(name) or [(0, 0)])[-1]
def still(name, timeout=5):
    end = time.time() + timeout; last = None
    while time.time() < end:
        now = len(log())
        if now == last: return True
        last = now; time.sleep(0.15)
    return False
def turn(clicks, pause=0.15, code=e.REL_WHEEL):
    """Positive moves on through the content: natural scrolling, so a click away."""
    for _ in range(abs(clicks)):
        wheel.write(e.EV_REL, code, 1 if clicks > 0 else -1); wheel.syn(); time.sleep(pause)
    still("outer")

window = windows()[-1]; X, Y, W, H = window[:4]; TOP = Y + 38
left, right = (X + 60, TOP + 200), (X + W - 120, TOP + 200)
move(*left); time.sleep(0.3)
shot("01-start")

# --- Fingers
pad.swipe(0, -20, seconds=0.5, rest=0.3)  # Up on the pad: content moves up.
moved = offset("outer")[1]
check("content follows the fingers, the natural way round", moved > 30, trace("outer")[-3:])
time.sleep(0.4)
check("and stays where they rested before lifting", offset("outer")[1] == moved, (moved, offset("outer")))
start = moved
pad.swipe(0, -30, seconds=0.12); lifted = offset("outer")[1]; n = len(trace("outer"))
check("after a flick it glides on", still("outer") and offset("outer")[1] > lifted + 100, (lifted, offset("outer")))
glide = [y for _, y in trace("outer")[n:]]
steps = [b - a for a, b in zip(glide, glide[1:])]
check("ever slower, without going back", all(s >= 0 for s in steps) and all(b <= a * 1.6 + 1.5 for a, b in zip(steps, steps[3:])), steps)
pad.swipe(0, -30, seconds=0.12); time.sleep(0.1); pad.rest(0.4); caught = offset("outer")[1]; time.sleep(0.5)
check("resting fingers stop it", offset("outer")[1] == caught, (caught, offset("outer")))
pad.swipe(0, 35, seconds=0.1); pad.swipe(0, 35, seconds=0.1); pad.swipe(0, 35, seconds=0.1); pad.swipe(0, 35, seconds=0.1); pad.swipe(0, 35, seconds=0.1)
still("outer")
check("it bounces at the top", min(y for _, y in trace("outer")) < -3 and offset("outer")[1] == 0, (min(y for _, y in trace("outer")), offset("outer")))
pad.swipe(0, 40, seconds=0.4, lift=False); time.sleep(0.1); pulled = offset("outer")[1]; shot("02-pulled")
check("pulling past the end gives less and less", -190 < pulled < -10, pulled)
pad.touch([]); still("outer"); check("and lets go smoothly", offset("outer")[1] == 0, offset("outer"))

# --- Two directions
move(*right); n = len(trace("wide"))
pad.swipe(-3, -25, seconds=0.4, rest=0.2)
check("a slightly slanted movement stays vertical", all(x == 0 for x, _ in trace("wide")) and offset("wide")[1] > 20, trace("wide")[-3:])
y = offset("wide")[1]; pad.swipe(-25, 2, seconds=0.4, rest=0.2)
check("and a sideways one horizontal", offset("wide")[0] > 20 and offset("wide")[1] == y, offset("wide"))
shot("03-both-bars")

# --- One scrolling area in another
move(*left); turn(6)
for _ in range(20):
    if 300 < offset("outer")[1] < 420: break
    turn(1 if offset("outer")[1] <= 300 else -1, 0.4)
at = offset("outer")[1]; inner = (X + 200, TOP + 480 - at + 80); move(*inner)
pad.swipe(0, -12, seconds=0.4, rest=0.2)
check("the inner area scrolls first", offset("inner")[1] > 10 and offset("outer")[1] == at, (offset("inner"), offset("outer"), at))
for _ in range(6): pad.swipe(0, -30, seconds=0.15); time.sleep(0.05)
still("inner")
check("reaching its end in one go does not move the outer one", offset("inner")[1] == 320, offset("inner"))

# --- Wheel
move(*left); still("outer"); before = offset("outer")[1]; turn(1)
one = offset("outer")[1] - before
check("a click of the wheel is a small, smooth step", near([one], [48], 1) and len(trace("outer")) > 5, one)
before = offset("outer")[1]; turn(12, 0.03)
check("turning it fast covers more ground", offset("outer")[1] - before > 12 * 48 * 1.4, offset("outer")[1] - before)
move(*right); before = offset("wide"); key_down = keyboard.write(e.EV_KEY, SHIFT, 1); keyboard.syn(); turn(3); keyboard.write(e.EV_KEY, SHIFT, 0); keyboard.syn()
check("Shift turns it sideways", offset("wide")[0] > before[0] + 100 and offset("wide")[1] == before[1], (before, offset("wide")))

# --- The bar
move(*left); turn(-60, 0.02); still("outer"); bar = X + W / 2 - 6
check("back at the top", offset("outer")[1] == 0, offset("outer"))
move(bar, TOP + 12); time.sleep(0.4); shot("04-bar")
drag((bar, TOP + 12), (bar, TOP + 212)); still("outer")
whole = 400 * 24 - 420
check("dragging the bar moves the content along", 0.4 * whole < offset("outer")[1] < 0.6 * whole, offset("outer"))
before = offset("outer")[1]; click(bar, TOP + 400); still("outer")
check("a click beside it goes a page on", near([offset("outer")[1] - before], [378], 2), offset("outer")[1] - before)

# --- Keys
move(*left); turn(-60, 0.02)
key(e.KEY_TAB); still("outer")
check("Tab to something further down brings it into view", offset("outer")[1] > 200, offset("outer"))
key(e.KEY_TAB); key(e.KEY_HOME); still("wide"); whole = 80 * 24 - 420
for k, want in ((e.KEY_PAGEDOWN, 380), (e.KEY_DOWN, 40), (e.KEY_SPACE, 380), (e.KEY_PAGEUP, -380)):
    before = offset("wide")[1]; key(k); still("wide")
    check(f"{e.KEY[k]} scrolls", near([offset("wide")[1] - before], [want], 1), offset("wide")[1] - before)
key(CMD, e.KEY_DOWN); still("wide"); check("Command-Down goes to the end", offset("wide")[1] == whole, offset("wide"))
key(e.KEY_HOME); still("wide"); check("Home to the start", offset("wide")[1] == 0, offset("wide"))

# --- Pinch
move(*left); pad.pinch(20, 45); time.sleep(0.2)
zoom = float(value("Line zoom: ") or 0)
check("spreading two fingers zooms in", 1.3 < zoom < 3.2, zoom)
shot("05-zoomed")

# --- Smoothness
mdbg.send("reset")
for _ in range(3): pad.swipe(0, -30, seconds=0.12); time.sleep(0.8)
stats("scrolling")
finish()
