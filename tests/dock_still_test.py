#!/usr/bin/env python3
"""The Dock with reduced motion: no zoom and no bounce, but everything works.
Needs SHELL_BAR=1 and LARKSPUR_REDUCE_MOTION=1."""
from dock_rig import *

check("it appears", wait(lambda: len(names()) >= 8 and "Gallery" in names(), 8)); time.sleep(0.5); away()
rest = {n: frame(n) for n in names()}
go("Foot"); check("nothing grows below the mouse", {n: frame(n) for n in names()} == rest, frame("Foot")); shot("01-hover")
click(*middle("Foot")); highest = rest["Foot"][1]
for _ in range(12): highest = min(highest, frame("Foot")[1]); time.sleep(0.04)
check("nothing bounces", highest == rest["Foot"][1], highest)
check("a click still starts an app", wait(lambda: "foot" in apps(), 10), apps())
m = right("Foot"); check("the menu opens", "Quit" in m, m); key(e.KEY_ESC); wait(lambda: not popups())
click(titled("foot")[0] + 200, titled("foot")[1] + 60); settle(); key(CMD, e.KEY_M)
check("a window goes to the Dock", wait(lambda: len(names()) == len(rest) + 1), names()); shot("02-minimized")
finish()
