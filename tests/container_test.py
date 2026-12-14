#!/usr/bin/env python3
"""An app in a container: its own way in, with fewer things to see, and no false name."""
import os, random, socket
from rig import *
import fuzz
P = fuzz.struct.pack
def text(s): data = s.encode() + b"\0"; return P("<I", len(data)) + data + b"\0" * (-len(data) % 4)
def start(path=None):
    c = fuzz.Connection(random.Random(1), path); c.wild = 0; c.careful = False
    c.registry = c.new("wl_registry", 1); c.send(1, 1, P("<I", c.registry)); c.roundtrip(); return c
def names(c): return {name for _, name, _ in c.globals}
def bind(c, name):
    n, v = next((n, v) for n, i, v in c.globals if i == name); o = c.new(name, v); c.send(c.registry, 0, P("<I", n) + text(name) + P("<II", v, o)); return o

free = start(); check("an app outside can make a way in", "wp_security_context_manager_v1" in names(free), sorted(names(free)))
path = "/tmp/larkspur-container"
if os.path.exists(path): os.remove(path)
way = socket.socket(socket.AF_UNIX); way.bind(path); way.listen(4); stay, gone = os.pipe()
manager = bind(free, "wp_security_context_manager_v1"); context = free.new("wp_security_context_v1", 1)
free.send(manager, 1, P("<I", context), [os.dup(way.fileno()), os.dup(gone)])
free.send(context, 1, text("org.flatpak")); free.send(context, 2, text("org.example.Contained")); free.send(context, 3, text("1")); free.send(context, 4, b""); free.roundtrip()
inside = start(path); seen = names(inside)
check("one inside can have windows", {"wl_compositor", "xdg_wm_base", "wl_shm", "wl_seat"} <= seen, sorted(seen))
ours = {n for n in names(free) if n.startswith("larkspur")}
check("not the screens' settings, nor another way in", not seen & {"larkspur_displays_v1", "wp_security_context_manager_v1"} and "larkspur_displays_v1" in ours, sorted(seen))
hidden = ("larkspur_shell", "larkspur_lock", "larkspur_capture", "zwlr_screencopy", "zwlr_virtual_pointer", "zwp_virtual_keyboard", "zwlr_data_control", "ext_data_control", "zwp_input_method", "zwlr_layer_shell")
for who, c in (("outside", free), ("inside", inside)): check(f"an app {who} can't see others, or write for them", not [n for n in names(c) if n.startswith(hidden)], [n for n in names(c) if n.startswith(hidden)])
app = bind(inside, "larkspur_app_manager_v1"); inside.send(app, 1, P("<I", inside.new("larkspur_app_v1", 1)) + text("org.larkspur.Settings") + text("Settings")); inside.roundtrip(); settle()
told = mdbg.send("apps"); check("it can't call itself Settings", "org.larkspur.Settings" not in told and "org.example.Contained" in told, told)
inside.s.close(); free.s.close(); settle(); finish()
