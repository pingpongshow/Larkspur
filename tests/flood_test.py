#!/usr/bin/env python3
"""An app that hoards: files, windows, and one window larger than any screen."""
import random
from rig import *
import fuzz

def ms():
    t = time.time(); windows(); return (time.time() - t) * 1000
def start():
    c = fuzz.Connection(random.Random(1)); c.wild = 0; c.careful = False
    c.registry = c.new("wl_registry", 1); c.send(1, 1, fuzz.struct.pack("<I", c.registry)); c.roundtrip()
    for n, name, v in c.globals:
        if name in ("wl_compositor", "wl_shm", "xdg_wm_base"):
            data = name.encode() + b"\0"
            c.send(c.registry, 0, fuzz.struct.pack("<II", n, len(data)) + data + b"\0" * (-len(data) % 4) + fuzz.struct.pack("<II", v, c.new(name, v)))
    return c
def alone(): return len(windows()) == 1
def wait(f):
    end = time.time() + 8
    while time.time() < end and not f(): time.sleep(0.1)
    return f()

c = start(); shm = c.one("wl_shm")
try:
    for i in range(5000):
        fd = fuzz.os.memfd_create("hoard"); fuzz.os.ftruncate(fd, 4096)
        c.send(shm, 0, fuzz.struct.pack("<Ii", c.new("wl_shm_pool", 1), 4096), [fd])
    c.roundtrip()
except (ConnectionError, OSError) as err: print("      thrown out:", err)
check("5000 open files: the server goes on", ms() < 500); other = start(); other.window()
check("and other apps can still open windows", wait(lambda: len(windows()) == 2), windows()); other.s.close(); c.s.close()
check("all is given back", wait(alone))

c = start()
try:
    for i in range(300): c.window()
except (ConnectionError, OSError) as err: print("      thrown out:", err)
worst = max(ms() for _ in range(20)); n = len(windows())
check(f"{n} windows: the server answers", worst < 500, f"{worst:.0f} ms"); shot("1-many")
c.s.close(); check("they all go with the app", wait(alone), len(windows())); settle()

c = start(); comp, shm, base = c.one("wl_compositor"), c.one("wl_shm"), c.one("xdg_wm_base")
P = fuzz.struct.pack; s = c.new("wl_surface", 6); c.send(comp, 0, P("<I", s)); xs = c.new("xdg_surface", 1); c.send(base, 2, P("<II", xs, s))
c.send(xs, 1, P("<I", c.new("xdg_toplevel", 1))); c.send(s, 6, b""); c.roundtrip()
side = 23000; fd = fuzz.os.memfd_create("big"); fuzz.os.ftruncate(fd, side * side * 4 if side * side * 4 < 2**31 else 2**31 - 4096)
try:
    pool = c.new("wl_shm_pool", 1); c.send(shm, 0, P("<Ii", pool, side * side * 4), [fd]); b = c.new("wl_buffer", 1)
    c.send(pool, 0, P("<IiiiiI", b, 0, side, side, side * 4, 1)); c.send(s, 1, P("<Iii", b, 0, 0)); c.send(s, 2, P("<iiii", 0, 0, side, side)); c.send(s, 6, b""); c.roundtrip()
except (ConnectionError, OSError) as err: print("      thrown out:", err)
time.sleep(1); check("a picture of 23000 x 23000: the server goes on", ms() < 500); shot("2-huge"); c.s.close()
check("and it goes too", wait(alone)); settle(); time.sleep(0.3); shot("3-after")
finish()
