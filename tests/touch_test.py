#!/usr/bin/env python3
"""Fingers on a touch screen: scrolling, gliding, stopping, and the pointer giving way.

Expects the Gallery app on its scrolling page, logging to /tmp/hello.log.
"""
from rig import *
from touchscreen import Touchscreen

screen = Touchscreen(WIDTH, HEIGHT)
def trace(name): return [tuple(map(float, l.split()[1:])) for l in log() if l.startswith(name + ":")]
def offset(name): return (trace(name) or [(0, 0)])[-1]
def still(name, timeout=5):
    end = time.time() + timeout; last = None
    while time.time() < end:
        now = len(log())
        if now == last: return True
        last = now; time.sleep(0.3)
    return False

window = windows()[-1]; X, Y, W, H = window[:4]; TOP = Y + 38
outer = (X + 60, TOP + 220); wide = (X + W * 3 // 4, TOP + 200)
move(X + W - 20, Y + H - 20); time.sleep(0.3)
check("the pointer shows before a finger touches", mdbg.send("touch").split()[0] == "false")

# --- One finger scrolls, the natural way round
screen.swipe(outer, (outer[0], outer[1] - 150), seconds=0.6, rest=0.25)
moved = offset("outer")[1]
check("content follows the finger", 120 < moved < 180, trace("outer")[-3:])
check("the pointer gives way to the finger", mdbg.send("touch").split()[0] == "true")
time.sleep(0.4)
check("and stays where it rested before lifting", offset("outer")[1] == moved, (moved, offset("outer")))
shot("1-scrolled")

# --- A flick glides on, and a finger stops it
start = offset("outer")[1]
screen.swipe(outer, (outer[0], outer[1] - 120), seconds=0.08)
lifted = offset("outer")[1]; time.sleep(0.25)
check("a flick glides on after the finger lifts", offset("outer")[1] > lifted + 40, (lifted, offset("outer")))
screen.tap(*outer); stopped = offset("outer")[1]; time.sleep(0.5)
check("a finger on it stops it", abs(offset("outer")[1] - stopped) < 1, (stopped, offset("outer")))
still("outer")

# --- Sideways, and the list inside the list
screen.swipe(wide, (wide[0] - 160, wide[1]), seconds=0.5, rest=0.2)
check("sideways where it scrolls sideways", offset("wide")[0] > 100, trace("wide")[-2:])
before = offset("outer")[1]
screen.swipe(outer, (outer[0], outer[1] + 200), seconds=0.6, rest=0.25); still("outer")
check("down brings back what was above", abs(before - offset("outer")[1] - 200) < 12, (before, offset("outer")))
for _ in range(3): screen.swipe(outer, (outer[0], outer[1] + 260), seconds=0.15)
still("outer"); time.sleep(1.5)
check("flicks bring it back to the top, and no further", offset("outer")[1] == 0, trace("outer")[-6:])

# --- Two fingers scroll as one
before = offset("outer")[1]
screen.swipe(outer, (outer[0], outer[1] - 100), seconds=0.5, rest=0.2, fingers=2, apart=40)
check("two fingers scroll too", offset("outer")[1] > before + 70, (before, offset("outer")))

# --- The mouse comes back
move(X + W - 30, Y + H - 30); time.sleep(0.2)
check("the pointer shows again when the mouse moves", mdbg.send("touch").split()[0] == "false")
finish()
