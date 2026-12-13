#!/usr/bin/env python3
"""The keyboard's settings: the window for them, and that they take effect.
Needs SHELL_BAR=1 and APP="exec foot cat -v"."""
import json
from dock_rig import *

FILE = "/tmp/shell/config/larkspur/keyboard.json"
def facts(): return dict(l.split("=", 1) for l in mdbg.send("shell").splitlines() if "=" in l)
def front(): return facts()["front"]
def row(): return mdbg.send("switcher").strip() != "closed"
def window(): return next((n for n in children(shell()) if n.get_name() == "Keyboard"), None)
def control(name):
    return next(n for n in everything(window()) if n.get_name() == name and n.get_role_name() not in ("label", "static", "text"))
def spot(n):
    n.clear_cache_single(); r = n.get_extents(Atspi.CoordType.WINDOW); w = titled_window()
    return w[0] + r.x + r.width / 2, w[1] + r.y + r.height / 2
def titled_window(): return next(w for w in reversed(windows()) if w[5] not in ("foot",) and w[4] == "normal")
def press_on(name): click(*spot(control(name))); pump(0.35)
def file():
    try: return json.load(open(FILE))
    except (OSError, ValueError): return {}
def stored(test): return wait(lambda: test(file()), 3)
def tab(held):
    """Whether the row of apps opens, and closes as the key is let go."""
    keyboard.write(e.EV_KEY, held, 1); keyboard.syn(); key(e.KEY_TAB); opened = row()
    keyboard.write(e.EV_KEY, held, 0); keyboard.syn(); time.sleep(0.1); return opened
def record(name, *keys): press_on(name); key(*keys); pump(0.15)

check("a terminal is in front", wait(lambda: front() == "foot", 8), front())
click(27, 12); choose("Keyboard…"); wait(window); settle()
check("the window opens", window() is not None); print("     ", titled_window()); shot("01-shortcuts")

# --- Recording
press_on("Switch between apps"); shot("02-recording")
key(ALT, e.KEY_TAB)
check("a shortcut is recorded", stored(lambda s: s["system"] == {"switchApps": "option+tab"}), file())
a = tab(ALT); settle()
check("and works, while its key is held", a and not row() and front() == "foot", (a, row(), front()))
a = tab(CMD); time.sleep(0.2)
check("the old one does not", not a and front() == "foot", front())
tab(ALT); wait(lambda: front() != "foot"); settle()
record("Switch between windows of an app", CMD, e.KEY_TAB)
check("one that the system knew can be recorded", stored(lambda s: s["system"].get("switchWindows") == "cmd+tab"), file())
record("Use the Dock with the keyboard", CTRL, e.KEY_F2)
check("it is taken from what had it", stored(lambda s: s["system"].get("dock") == "ctrl+f2" and s["system"].get("menuBar") == ""), file())
shot("03-changed")
record("Turn Dock hiding on or off", e.KEY_BACKSPACE)
check("Delete leaves none", stored(lambda s: s["system"].get("dockHiding") == ""), file())
was = file(); record("Turn Dock hiding on or off", e.KEY_ESC); time.sleep(0.5)
check("Escape changes nothing", file() == was and window() is not None, file())
record("Turn Dock hiding on or off", e.KEY_X); key(e.KEY_ESC); time.sleep(0.5)
check("a letter alone is no shortcut", file() == was, file())
press_on("Restore Defaults"); check("back to the usual", stored(lambda s: s["system"] == {}), file())

# --- Modifier keys
press_on("Modifier Keys"); shot("04-modifiers")
press_on("Swap Command and Option")
check("Command and Option change places", stored(lambda s: s["modifiers"] == {"command": "option", "option": "command"}), file()); shot("05-swapped")
a = tab(ALT); settle()
check("Alt works as Command", a and front() == "foot", (a, front()))
tab(ALT); wait(lambda: front() != "foot"); settle()
press_on("Swap Command and Option"); check("and back", stored(lambda s: s["modifiers"] == {}), file())

# --- Shortcuts of apps
press_on("App Shortcuts"); pump(0.3); shot("06-apps")
record("Shortcut to press", CMD, e.KEY_E); record("Shortcut the app gets", CTRL, SHIFT, e.KEY_N); shot("07-filled"); press_on("Add")
check("a shortcut for all apps", stored(lambda s: s["apps"] == [{"id": "*", "style": "", "keys": {"cmd+e": "ctrl+shift+n"}}]), file()); shot("08-added")
tab(CMD); wait(lambda: front() == "foot"); settle(); n = len(windows()); key(CMD, e.KEY_E)
check("and an app gets what was chosen", wait(lambda: len(windows()) == n + 1), windows()); settle(); key(CMD, e.KEY_W); wait(lambda: len(windows()) == n)
tab(CMD); wait(lambda: front() != "foot"); settle()
press_on("App"); wait(popups); pump(0.3); shot("09-choice")
key(e.KEY_DOWN); key(e.KEY_ENTER); wait(lambda: not popups()); pump(0.3); shot("10-foot")
press_on("Send keys unchanged"); check("an app can have its keys unchanged", stored(lambda s: {"id": "foot", "style": "raw", "keys": {}} in s["apps"]), file())
press_on("Send keys unchanged"); check("and have Mac keys again", stored(lambda s: len(s["apps"]) == 1), file())

press_on("App"); wait(popups); pump(0.3); key(e.KEY_UP); key(e.KEY_ENTER); wait(lambda: not popups()); pump(0.3)
row_at = next(n for n in everything(window()) if "⌘E" in (n.get_name() or "")); click(*spot(row_at)); pump(0.2); shot("11-row"); press_on("Remove")
check("and it can be removed", stored(lambda s: s["apps"] == []), file())

# --- The file itself
json.dump({"system": {"dock": "ctrl+f4"}, "modifiers": {"capsLock": "command"}}, open(FILE, "w")); pump(0.6)
key(CTRL, e.KEY_F4); time.sleep(0.4); key(e.KEY_END); time.sleep(0.1); key(e.KEY_UP)
check("changes to the file count at once", wait(lambda: menus() and "Empty Trash" in items(menus()[0])))
key(e.KEY_ESC); wait(lambda: not popups()); key(e.KEY_ESC); settle()
a = tab(e.KEY_CAPSLOCK)
check("Caps Lock as Command", a, row())
open(FILE, "w").write("{ broken"); pump(0.6)
a = tab(e.KEY_CAPSLOCK)
check("a broken file changes nothing", a, row())
finish()
