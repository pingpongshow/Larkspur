"""Helpers for the Dock's tests: what is on it, as assistive software sees it."""
import gi, json, os, subprocess
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib
from rig import *

SETTINGS = "/tmp/shell/config/larkspur/dock.json"
TRASH = "/tmp/shell/data/Trash"
context = GLib.MainContext.default()
def pump(seconds=0.05):
    end = time.time() + seconds
    while time.time() < end:
        if not context.iteration(False): time.sleep(0.004)
def wait(condition, timeout=5):
    end = time.time() + timeout
    while time.time() < end:
        pump(0.03)
        try:
            if condition(): return True
        except (GLib.Error, OSError, AttributeError, IndexError, StopIteration, KeyError, TypeError, ValueError): pass
    return False
def children(n):
    n.clear_cache_single()
    return [c for c in (n.get_child_at_index(i) for i in range(n.get_child_count())) if c]
def everything(n):
    yield n
    for c in children(n): yield from everything(c)
def shell(): return next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "larkspur-shell")
def toolbar(): return next(n for n in everything(shell()) if n.get_name() == "Dock" and n.get_role_name() in ("tool bar", "toolbar"))
def dock(): return dict(l.split("=", 1) for l in mdbg.send("dock").splitlines())
def origin(): return tuple(map(int, dock()["at"].split()))
def buttons(): return [n for n in children(toolbar()) if n.get_name()]
def names(): return [n.get_name() for n in buttons()]
def note(name): return next(n for n in buttons() if n.get_name() == name).get_description() or ""
def frame(name):
    n = next(n for n in buttons() if n.get_name() == name); n.clear_cache_single()
    r, at = n.get_extents(Atspi.CoordType.WINDOW), origin()
    return r.x + at[0], r.y + at[1], r.width, r.height
def middle(name): x, y, w, h = frame(name); return x + w / 2, y + h / 2
def still():
    """Until no icon moves any more."""
    last = None
    while (now := [frame(n) for n in names()]) != last: last = now; pump(0.12)
def go(name):
    """The zoom moves icons as the mouse comes, so follow it."""
    still(); move(*middle(name)); time.sleep(0.35)
    for _ in range(4): move(*middle(name)); time.sleep(0.05)
    time.sleep(0.05)
def away(): move(WIDTH / 2, HEIGHT / 2); time.sleep(0.45)
def popups(): return [tuple(map(int, l.split())) for l in mdbg.send("popup-frames").splitlines()]
def menus(): return [n for n in everything(shell()) if n.get_role_name() == "menu"]
def items(menu): return [n.get_name() for n in children(menu) if n.get_name()]
def right(name):
    go(name); mouse.write(e.EV_KEY, e.BTN_RIGHT, 1); mouse.syn(); time.sleep(0.04); mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); mouse.syn()
    wait(lambda: popups() and menus()); pump(0.2); return items(menus()[0])
def choose(*path):
    for i, title in enumerate(path):
        ok = wait(lambda: any(n.get_name() == title for m in menus() for n in children(m)))
        if not ok: return check(f"the menu has {title}", False, [items(m) for m in menus()])
        found = next(n for m in reversed(menus()) for n in children(m) if n.get_name() == title)
        try: found.do_action(0)
        except GLib.Error as error: print("     ", title, found.get_role_name(), found.get_interfaces(), [s.value_nick for s in found.get_state_set().get_states()], error)
        pump(0.25)
    wait(lambda: not popups())
def settings(): return json.load(open(SETTINGS))
def saved(test): return wait(lambda: test(settings()), 3)
def apps(): return [w[5] for w in windows() if w[4] not in ("hidden", "minimized")]
def titled(name): return next((w for w in windows() if w[5] == name), None)

def assist(on):
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", on))), None, 0, -1, None)
assist(True)
import atexit; atexit.register(assist, False)
