#!/usr/bin/env python3
"""A tablet's screen turns as it is held, while its keyboard is away, and a finger
still lands where it touches.

Expects the menu bar (SHELL_BAR=1) and the Gallery app on its browser page.
Starts a pretend motion sensor in place of iio-sensor-proxy.
"""
import subprocess
from rig import *
from touchscreen import Touchscreen, TabletSwitch

WAY = "/tmp/larkspur-test-way"
open(WAY, "w").write("normal")
sensor = subprocess.Popen(["sudo", "python3", os.path.join(os.path.dirname(os.path.abspath(__file__)), "fake_sensor.py"), WAY],
                          stdout=subprocess.PIPE, text=True)
assert sensor.stdout.readline().strip() == "ready"
# The panel's own size: it does not turn.
PANEL_W, PANEL_H = WIDTH, HEIGHT
screen = Touchscreen(PANEL_W, PANEL_H)
switch = TabletSwitch()

def turned():
    """Its rotation, and its size in points as the picture stands."""
    time.sleep(1.2)
    name, x, y, w, h, scale, hz, kind, degrees, *_ = mdbg.send("screens").split()
    return int(degrees), float(w), float(h)
def hold(way): open(WAY, "w").write(way)
def last(prefix): time.sleep(0.15); return value(prefix) or ""
def on_glass(x, y, degrees):
    """Where a point of the picture is on the panel, the picture turned clockwise."""
    return {0: (x, y), 90: (PANEL_W - y, x), 180: (PANEL_W - x, PANEL_H - y), 270: (y, PANEL_H - x)}[degrees]

try:
    time.sleep(1.5)
    hold("right-up")
    check("with the keyboard at hand the screen stays", turned()[0] == 0, mdbg.send("screens"))
    switch.set(True)
    now = turned()
    check("folded away, it stands upright", now[0] == 90 and now[1] < now[2], now); shot("1-turned")
    for n, degrees in enumerate((90, 270, 180)):
        hold({90: "right-up", 270: "left-up", 180: "bottom-up"}[degrees])
        check(f"held {degrees}° round, it turns with it", turned()[0] == degrees, mdbg.send("screens"))
        X, Y = windows()[-1][:2]
        screen.tap(*on_glass(X + 300, Y + 89 + 24 * n, degrees))
        check(f"and a finger lands where it touches", last("files: ") == f"1 File {n + 1}", last("files: "))
    shot("2-upside-down")
    switch.set(False)
    check("with the keyboard back, it turns as it was", turned()[0] == 0, mdbg.send("screens"))
    switch.set(True); hold("right-up"); turned()
    open("/tmp/shell/config/larkspur/rotation.json", "w").write('{"automatic": false}')
    check("unless it is told not to", turned()[0] == 0, mdbg.send("screens"))
finally:
    switch.set(False)
    subprocess.run(["sudo", "kill", str(sensor.pid)])
finish()
