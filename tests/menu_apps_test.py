#!/usr/bin/env python3
"""Menus that other apps export, read from the menu bar as assistive software sees it.
APP_KIND is firefox, qt, gtk3, gtk4 or basic. Needs SHELL_BAR=1."""
import gi, os, subprocess, tempfile
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib
from rig import *

KIND = os.environ["APP_KIND"]
HERE = os.path.dirname(os.path.abspath(__file__))
ENV = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "Larkspur"}
context = GLib.MainContext.default()
def pump(seconds=0.1):
    end = time.time() + seconds
    while time.time() < end:
        if not context.iteration(False): time.sleep(0.005)
def wait(condition, timeout=5):
    end = time.time() + timeout
    while time.time() < end:
        pump(0.03)
        try:
            if condition(): return True
        except (GLib.Error, AttributeError, IndexError, StopIteration): pass
    return False
def children(n):
    n.clear_cache_single()
    return [c for c in (n.get_child_at_index(i) for i in range(n.get_child_count())) if c]
def everything(n):
    yield n
    for c in children(n): yield from everything(c)
def bar():
    app = next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "larkspur-shell")
    return next(n for n in everything(app) if n.get_role_name() == "menu bar")
def titles(): return [n.get_name() for n in children(bar())]
def menus():
    app = next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "larkspur-shell")
    return [n for n in everything(app) if n.get_role_name() == "menu"]
def items(menu): return [n.get_name() for n in children(menu) if n.get_name()]
def frames(): return [tuple(map(int, l.split())) for l in mdbg.send("popup-frames").splitlines()]
def is_on(n): n.clear_cache_single(); return "checked" in {s.value_nick for s in n.get_state_set().get_states()}
def open_menu(title):
    next(n for n in children(bar()) if n.get_name() == title).do_action(0)
    if not wait(lambda: frames() and menus()): return []
    pump(0.3); return items(menus()[0])
def close(): key(e.KEY_ESC); wait(lambda: not frames())
def choose(title, name):
    open_menu(title); time.sleep(0.2)
    next(n for n in children(menus()[0]) if n.get_name() == name).do_action(0)
    wait(lambda: not frames()); pump(0.3)
def show():
    for t in titles(): print("     ", t, open_menu(t), flush=True); close()

def enable(on):
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync(
        "org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", on))), None, 0, -1, None)
enable(True)
out = open("/tmp/menu-app.log", "w+")
def said(text): pump(0.2); return text in open("/tmp/menu-app.log").read().splitlines()
def run(*command): return subprocess.Popen(command, env=ENV, stdout=out, stderr=subprocess.STDOUT)
ready = wait(lambda: titles(), 10); pump(1)
app = None
try:
    if KIND == "qt":
        app = run("python3", f"{HERE}/apps/menus_qt.py")
        check("both windows are there", wait(lambda: len(windows()) == 2, 15)); settle()
        check("the menus of the window in use", wait(lambda: titles()[2:] == ["File", "View", "Second", "Window"]), titles()); shot("01")
        check("a menu", open_menu("File") == ["New", "Print…", "Quit"], items(menus()[0])); shot("02"); close()
        choose("Second", "Where"); check("an item is carried out", said("Second where"), open("/tmp/menu-app.log").read())
        choose("View", "Word Wrap"); check("a switch", said("Second wrap True"))
        open_menu("View"); check("shows that it is on", wait(lambda: is_on(children(menus()[0])[0])))
        key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_RIGHT)
        check("a submenu filled on opening", wait(lambda: len(frames()) == 2 and items(menus()[-1]) == ["Late 0", "Late 1", "Late 2"]), [items(m) for m in menus()]); shot("03")
        close(); close()
        back = windows()[0]; click(back[0] + 60, back[1] + 10)
        check("the other window has its own", wait(lambda: "First" in titles()), titles())
        choose("First", "Where"); check("which work too", said("First where"))
    elif KIND in ("gtk3", "gtk4"):
        app = run("python3", f"{HERE}/apps/menus_gtk.py", KIND[3] + ".0")
        check("the window is there", wait(lambda: len(windows()) == 1, 15)); settle()
        check("its menus", wait(lambda: titles()[2:] == ["File", "Size", "Window"]), titles()); shot("01")
        check("a menu", open_menu("File") == ["New", "Print…", "Wrap"], items(menus()[0])); shot("02"); close()
        choose("File", "New"); check("an item is carried out", said("new"), open("/tmp/menu-app.log").read())
        choose("File", "Wrap"); check("a switch", said("wrap True"))
        open_menu("File"); check("shows that it is on", wait(lambda: is_on(next(n for n in children(menus()[0]) if n.get_name() == "Wrap")))); close()
        choose("Size", "Large"); check("a choice", said("size large"))
        open_menu("Size"); check("shows which", wait(lambda: [is_on(n) for n in children(menus()[0])[:2]] == [False, True])); close()
    elif KIND == "basic":
        open("/tmp/menu-app.txt", "w").close()
        app = run("gnome-text-editor", "--standalone", "/tmp/menu-app.txt")
        check("the window is there", wait(lambda: len(windows()) == 1, 15)); settle()
        check("a basic menu", wait(lambda: titles()[1:] == ["Text Editor", "File", "Edit", "View", "Window"]), titles()); shot("01")
        type_text("one two"); choose("Edit", "Select All"); choose("Edit", "Copy"); type_text("x"); choose("Edit", "Undo"); time.sleep(0.3); shot("02")
        choose("Edit", "Select All"); type_text("y"); choose("Edit", "Paste"); choose("File", "Save"); time.sleep(0.6)
        check("sends shortcuts", open("/tmp/menu-app.txt").read().strip() == "yone two", open("/tmp/menu-app.txt").read())
        choose("View", "Enter Full Screen"); settle(); check("full screen", windows()[-1][4] == "fullscreen", windows())
        move(600, 0); time.sleep(0.6); choose("View", "Exit Full Screen"); settle(); check("and back", windows()[-1][4] == "normal", windows())
        choose("Text Editor", "Quit Text Editor"); check("Quit", wait(lambda: not windows()), windows())
    else:
        import shutil
        profile = tempfile.mkdtemp()
        open(f"{profile}/user.js", "w").write("".join(f'user_pref("{k}", {v});\n' for k, v in {
            "browser.aboutwelcome.enabled": "false", "datareporting.policy.dataSubmissionEnabled": "false",
            "browser.shell.checkDefaultBrowser": "false", "browser.warnOnQuit": "false", "app.normandy.enabled": "false",
            "toolkit.telemetry.reportingpolicy.firstRun": "false", "browser.startup.homepage_override.mstone": '"ignore"'}.items()))
        app = run("firefox-esr", "--no-remote", "--profile", profile, "about:blank")
        check("the window is there", wait(lambda: len(windows()) == 1, 25)); settle(); pump(2)
        check("its menus", wait(lambda: "Bookmarks" in titles()), titles()); shot("01")
        if os.environ.get("SHOW"): show()
        check("a menu", {"New Tab", "Print…"} <= set(open_menu("File")) and "Quit" not in items(menus()[0]), items(menus()[0])); shot("02"); close()
        open_menu("Bookmarks"); check("one it fills on opening", len(items(menus()[0])) > 3, items(menus()[0])); close()
        choose("File", "New Window"); check("an item is carried out", wait(lambda: len(windows()) == 2, 8), windows()); settle(); shot("03")
        choose("Firefox ESR", "Quit Firefox ESR"); check("Quit", wait(lambda: not windows(), 8), windows())
finally:
    enable(False)
    if app and app.poll() is None: app.terminate()
    if os.environ.get("LOG"): print(open("/tmp/menu-app.log").read())
finish()
