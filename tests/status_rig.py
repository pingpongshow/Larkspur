"""Helpers for tests of the menu bar's far end: what is there, and what it opens."""
import os, subprocess
from dock_rig import *

system = None
def fake(code):
    """Changes the pretended computer (apps/fake_system.py) or asks about it."""
    global system
    system = system or Gio.DBusConnection.new_for_address_sync("unix:path=/tmp/shell/system-bus", Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
    return system.call_sync("larkspur.Fake", "/fake", "larkspur.Fake", "Run", GLib.Variant("(s)", (code,)), None, 0, 3000, None).unpack()[0]
def said(): return eval(fake("log"))
def front(): return dict(l.split("=", 1) for l in mdbg.send("shell").splitlines() if "=" in l).get("front")
def key_window(): return dict(l.split("=", 1) for l in mdbg.send("focus").splitlines() if "=" in l).get("key", "")
def calm(): settle(); time.sleep(0.15); settle()

def steady(f):
    """Asks again if something changed meanwhile."""
    def g(*a, **k):
        for _ in range(8):
            try: return f(*a, **k)
            except (GLib.Error, AttributeError, TypeError, StopIteration): pump(0.06)
        return f(*a, **k)
    return g
CLOCK = "clock"
@steady
def parts():
    """The items at the end of the menu bar."""
    bar = next(n for n in everything(shell()) if n.get_name() == "Status" and n.get_role_name() in ("tool bar", "toolbar"))
    return {n.get_name() or "": n for n in children(bar)}
def part(name):
    p = parts(); return p.get(list(p)[-1] if name == CLOCK else name)
def part_note(name): n = part(name); return n and n.get_description()
def window_at(node):
    """Where on the screen the window of a node is. Panels of the shell are at its end."""
    while node.get_role_name() not in ("frame", "window", "dialog"): node = node.get_parent()
    return node
def part_place(name):
    r = part(name).get_extents(Atspi.CoordType.WINDOW); return r.x + r.width / 2, r.y + r.height / 2
def press_part(name): click(*part_place(name))
@steady
def windows_of_shell(): return {w.get_name(): w for w in children(shell()) if w.get_name()}
def window_names(): return list(windows_of_shell())
@steady
def inside(window): w = windows_of_shell().get(window); return [] if w is None else [n for n in everything(w) if n is not w]
@steady
def rows(name, window): return [n.get_name() for n in inside(window) if n.get_role_name() == "list item"]
@steady
def buttons(window): return [n.get_name() for n in inside(window) if "button" in n.get_role_name()]
@steady
def text_of(window): return [n.get_name() for n in inside(window) if n.get_role_name() in ("label", "static", "heading") and n.get_name()]
def find(name, window=None): return next((n for w in ([window] if window else [w for w in window_names() if w != "Menu Bar"]) for n in inside(w) if n.get_name() == name), None)
def described(name, window=None): return find(name, window).get_description() or ""
def place(name, window=None):
    """x, y, width and height on the screen, once it no longer moves."""
    last = None
    for _ in range(40):
        now = steady(box_of)(name, window)
        if now == last: break
        last = now; pump(0.08)
    return now
def box_of(name, window):
    node = find(name, window); r = node.get_extents(Atspi.CoordType.WINDOW); top = window_at(node)
    box = next(l.split() for l in mdbg.send("layers").splitlines() if l.split(" ", 4)[4] == top.get_name())
    return r.x + int(box[0]), r.y + int(box[1]), r.width, r.height
def press_button(name, window=None):
    x, y, w, h = place(name, window)
    if y + h / 2 > HEIGHT - 12: steady(find)(name, window).get_action_iface().do_action(0); return
    move(x + w / 2, y + h / 2); time.sleep(0.05); click(x + w / 2, y + h / 2)
