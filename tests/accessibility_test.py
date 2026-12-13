#!/usr/bin/env python3
"""Operates the Hello app as assistive software does: by what it says about
itself, never by where things are drawn.

Expects the server and the Hello app as session_test.py does.
"""
import gi
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib
from rig import *

context = GLib.MainContext.default()
events = []

def pump(seconds=0.25):
    end = time.time() + seconds
    while time.time() < end:
        if not context.iteration(False): time.sleep(0.005)

def wait(condition, timeout=3):
    end = time.time() + timeout
    while time.time() < end:
        pump(0.03)
        try:
            if condition(): return True
        except GLib.Error: pass
    return False

def enable(on):
    """What a screen reader does when it starts and stops."""
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync(
        "org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", on))), None, 0, -1, None)

def apps(): return [a for a in children(Atspi.get_desktop(0)) if a.get_name() == "Hello"]
def children(n): return [n.get_child_at_index(i) for i in range(n.get_child_count())]
def states(n): return {s.value_nick for s in n.get_state_set().get_states()}
def find(role, name=None):
    n = next((n for n in children(window) if n.get_role_name() == role and name in (None, n.get_name())), None)
    if n: n.clear_cache_single()
    return n
def text(n): return Atspi.Text.get_text(n, 0, -1)
def selection(n):
    r = Atspi.Text.get_selection(n, 0)
    return r.start_offset, r.end_offset
def at(n, offset, unit):
    r = Atspi.Text.get_string_at_offset(n, offset, unit)
    return r.content
def said(kind, source=None, since=0):
    return [x for x in events[since:] if x[0].startswith(kind) and source in (None, x[1])]

def heard(event):
    try: events.append((event.type, event.source.get_name(), event.detail1, event.any_data))
    except GLib.Error: pass
listener = Atspi.EventListener.new(heard)
for kind in ("object:state-changed:focused", "object:text-caret-moved", "object:text-changed", "object:property-change",
             "window:activate", "window:deactivate"):
    listener.register(kind)

try:
    # --- Starting a screen reader after the app
    enable(True)
    check("the app appears once a screen reader starts", wait(lambda: len(apps()) == 1 and apps()[0].get_child_count() == 1))
    window = apps()[0].get_child_at_index(0)
    check("the window has its title", window.get_name() == "Hello, Larkspur", window.get_name())
    check("and is the active one", wait(lambda: "active" in states(window)), states(window))
    kinds = [(n.get_role_name(), n.get_name()) for n in children(window)]
    check("everything in it is named", kinds[2:] == [
        ("entry", "Your name"), ("password text", "Password"), ("button", "Spring"),
        ("button", "Close"), ("button", "Minimize"), ("button", "Zoom")], kinds)

    # --- Pressing and focus
    find("button", "Spring").do_action(0)
    check("pressing a button works, and its new name is reported", wait(lambda: find("button", "Spring (1)")), kinds)
    mark = len(events)
    name = find("entry")
    name.grab_focus()
    check("focus moves on request", wait(lambda: "focused" in states(name)), states(name))
    check("and is announced", wait(lambda: said("object:state-changed:focused", "Your name", mark)), events[mark:])

    # --- Reading what is typed
    mark = len(events)
    type_text("Hello brave World")
    check("typing can be read", wait(lambda: text(name) == "Hello brave World"), text(name))
    inserted = "".join(str(x[3]) for x in said("object:text-changed:insert", since=mark))
    check("each letter is announced once", inserted == "Hello brave World", inserted)
    check("the caret is after the text", Atspi.Text.get_caret_offset(name) == 17, Atspi.Text.get_caret_offset(name))
    check("read by word", at(name, 7, Atspi.TextGranularity.WORD).strip() == "brave", at(name, 7, Atspi.TextGranularity.WORD))
    check("read by character", at(name, 6, Atspi.TextGranularity.CHAR) == "b", at(name, 6, Atspi.TextGranularity.CHAR))
    mark = len(events)
    key(ALT, e.KEY_LEFT)
    check("caret movement is announced", wait(lambda: any(x[2] == 12 for x in said("object:text-caret-moved", since=mark))), events[mark:])
    key(ALT, SHIFT, e.KEY_LEFT)
    check("the selection is reported", wait(lambda: selection(name) == (6, 12)), selection(name))
    box, field = Atspi.Text.get_range_extents(name, 6, 11, Atspi.CoordType.WINDOW), name.get_extents(Atspi.CoordType.WINDOW)
    check("text has a place inside its field",
          field.x < box.x < box.x + box.width < field.x + field.width and 20 < box.width < 60
          and field.y <= box.y and box.y + box.height <= field.y + field.height,
          [(r.x, r.y, r.width, r.height) for r in (box, field)])

    # --- Editing
    Atspi.Text.set_caret_offset(name, 5)
    check("the caret can be placed", wait(lambda: Atspi.Text.get_caret_offset(name) == 5), Atspi.Text.get_caret_offset(name))
    type_text("x"); expect = "Hellox brave World"
    check("and typing goes there", wait(lambda: text(name) == expect), text(name))
    Atspi.Text.set_selection(name, 0, 0, 7); pump(0.1)
    check("a selection can be made", wait(lambda: selection(name) == (0, 7)), selection(name))
    type_text("a"); check("and replaced", wait(lambda: text(name) == "abrave World"), text(name))

    # --- Dictation, and what people call characters
    Atspi.EditableText.set_text_contents(name, "cafe\u0301 👨‍👩‍👧 مرحبا")
    check("the whole text can be set", wait(lambda: text(name) == "cafe\u0301 👨‍👩‍👧 مرحبا"), text(name))
    expect_log = value("name: ")
    check("and the app hears of it", expect_log == "cafe\u0301 👨‍👩‍👧 مرحبا", expect_log)
    check("an accented letter is one character", at(name, 3, Atspi.TextGranularity.CHAR) == "e\u0301", at(name, 3, Atspi.TextGranularity.CHAR))
    check("so is a family", at(name, 6, Atspi.TextGranularity.CHAR) == "👨‍👩‍👧", at(name, 6, Atspi.TextGranularity.CHAR))
    key(CMD, e.KEY_Z)
    check("and it can be undone", wait(lambda: text(name) == "abrave World"), text(name))

    # --- Long text
    key(CMD, e.KEY_A); key(e.KEY_BACKSPACE)
    type_text("a" * 450)
    check("long text is whole", wait(lambda: text(name) == "a" * 450), len(text(name)))
    Atspi.Text.set_caret_offset(name, 200)
    check("the caret can be placed anywhere in it", wait(lambda: Atspi.Text.get_caret_offset(name) == 200), Atspi.Text.get_caret_offset(name))
    Atspi.Text.set_caret_offset(name, 431); type_text("b")
    check("also past its first part", wait(lambda: text(name) == "a" * 431 + "b" + "a" * 19), text(name)[-30:])

    # --- Passwords
    mark = len(events)
    password = find("password text")
    password.grab_focus(); wait(lambda: "focused" in states(password))
    type_text("my secret")
    check("a password is only dots", wait(lambda: text(password) == "•" * 9), text(password))
    spoken = "".join(str(x[3]) for x in said("object:text-changed", since=mark))
    check("also in announcements", spoken and set(spoken) == {"•"}, spoken)
    check("and its words are not given away", at(password, 4, Atspi.TextGranularity.WORD) == "•" * 9, at(password, 4, Atspi.TextGranularity.WORD))

    # --- Keyboard focus
    key(e.KEY_TAB)
    check("Tab announces the button", wait(lambda: "focused" in states(find("button", "Spring (1)"))))
    key(e.KEY_SPACE)
    check("Space presses it", wait(lambda: find("button", "Spring (2)")))

    # --- The window
    find("button", "Zoom").do_action(0)
    check("the window can be zoomed", wait(lambda: windows()[-1][4] == "zoomed"), windows())
    settle()
    f = window.get_extents(Atspi.CoordType.WINDOW)
    check("and reports its new size", wait(lambda: window.get_extents(Atspi.CoordType.WINDOW).width > 460), f.width)
    find("button", "Zoom").do_action(0); wait(lambda: windows()[-1][4] == "normal"); settle()
    find("button", "Minimize").do_action(0)
    check("and minimized", wait(lambda: windows()[-1][4] == "minimized"), windows())
    check("which makes it inactive", wait(lambda: "active" not in states(window)), states(window))
    settle(); shelf = windows()[-1]; click(shelf[0] + shelf[2] / 2, shelf[1] + shelf[3] / 2); settle()
    check("and comes back", wait(lambda: "active" in states(window)), (states(window), windows()))

    # --- Stopping and starting the screen reader
    enable(False); pump(0.5)
    key(SHIFT, e.KEY_TAB); key(SHIFT, e.KEY_TAB); key(CMD, e.KEY_A); type_text("later")
    enable(True)
    check("a restarted screen reader finds the present state", wait(lambda: len(apps()) == 1 and apps()[0].get_child_count() == 1))
    window = apps()[0].get_child_at_index(0)
    check("with its text", wait(lambda: text(find("entry")) == "later"), text(find("entry")))
    find("button", "Close").do_action(0)
    check("closing the window ends the app", wait(lambda: not windows() and not apps()), windows())
    check("no errors in the app", not any("rror" in l or "panick" in l for l in log()), log()[-5:])
finally:
    enable(False)
finish()
