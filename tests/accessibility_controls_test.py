#!/usr/bin/env python3
"""Operates the Gallery's controls and lists as assistive software does.
PAGE is the page of the Gallery that shows."""
import gi, os
gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib
from rig import *

context = GLib.MainContext.default()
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
        except (GLib.Error, AttributeError): pass
    return False
def enable(on):
    Gio.bus_get_sync(Gio.BusType.SESSION).call_sync(
        "org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", on))), None, 0, -1, None)
def apps(): return [a for a in children(Atspi.get_desktop(0)) if a.get_name() == "Gallery"]
def children(n):
    n.clear_cache_single()
    return [c for c in (n.get_child_at_index(i) for i in range(n.get_child_count())) if c]
def everything(n):
    yield n
    try: inside = children(n)
    except GLib.Error: return   # it scrolled away meanwhile
    for c in inside: yield from everything(c)
def is_a(n, role, name):
    try: return n.get_role_name() == role and name in (None, n.get_name())
    except GLib.Error: return False
def states(n): n.clear_cache_single(); return {s.value_nick for s in n.get_state_set().get_states()}
def find(role, name=None): return next((n for n in everything(apps()[0]) if is_a(n, role, name)), None)
def number(n): return round(Atspi.Value.get_current_value(n), 3)
def attributes(n): n.clear_cache_single(); return n.get_attributes()
def show(n, depth=0):
    print("     ", "  " * depth, n.get_role_name(), repr(n.get_name()), sorted(states(n) - {"enabled", "sensitive", "showing", "visible", "focusable"}), attributes(n) or "", flush=True)
    for c in children(n): show(c, depth + 1)
def last(prefix): return value(prefix) or ""

try:
    enable(True)
    wait(lambda: apps()[0].get_child_count() == 1)
    if os.environ.get("SHOW"): show(apps()[0])
    if os.environ.get("APP_KIND") == "controls":
        box = find("check box", "Agree"); box.do_action(0)
        check("a check box", wait(lambda: "checked" in states(box)) and last("agree: ") == "true", states(box))
        check("mixed", "indeterminate" in states(find("check box", "Several")), states(find("check box", "Several")))
        check("not available", "enabled" not in states(find("check box", "Not available")) or "sensitive" not in states(find("check box", "Not available")))
        radio = find("radio button", "Large"); radio.do_action(0)
        check("a radio button", wait(lambda: "checked" in states(radio)) and "checked" not in states(find("radio button", "Medium")))
        check("knows its place in the group", attributes(radio).get("posinset") == "3" and attributes(radio).get("setsize") == "3", attributes(radio))
        s = find("slider", "Slider"); check("a slider's value", number(s) == 0.3, number(s))
        Atspi.Value.set_current_value(s, 0.75); check("can be set", wait(lambda: number(s) == 0.75) and last("slider: ") == "0.75", number(s))
        check("the progress bar follows", wait(lambda: number(find("progress bar", "Progress")) == 0.75), number(find("progress bar", "Progress")))
        toggle = find("toggle button", "Switch") or find("switch", "Switch"); toggle.do_action(0)
        check("a switch", wait(lambda: last("switch: ") == "true") and ({"checked", "pressed"} & states(toggle)), states(toggle))
        popup = find("combo box", "Pop-up"); popup.do_action(0)
        check("a pop-up button opens its menu", wait(lambda: find("menu") and find("menu item", "Blue") or find("check menu item", "Blue")))
        item = find("menu item", "Blue") or find("check menu item", "Blue") or find("radio menu item", "Blue")
        item.do_action(0); check("and its items can be chosen", wait(lambda: last("colour: ") == "2"), last("colour: "))
        find("page tab", "Buttons").do_action(0)
        check("a tab shows its page", wait(lambda: find("button", "Alert…")) and not find("slider"))
        find("button", "Alert…").do_action(0)
        check("an alert says what it is about", wait(lambda: find("alert", "Save the changes to “Letter”?")))
        if os.environ.get("SHOW"): show(apps()[0])
        find("button", "Save").do_action(0); check("and can be answered", wait(lambda: last("alert: ") == "save"), last("alert: "))
    else:
        files = find("list box", "Files"); rows = children(files)
        check("only the rows in view are described", 10 < len(rows) < 30, len(rows))
        check("each with its place among all", attributes(rows[2]).get("posinset") == "3" and attributes(rows[2]).get("setsize") == "5000", attributes(rows[2]))
        check("and with its columns", "File 3" in rows[2].get_name() and "KB" in rows[2].get_name(), rows[2].get_name())
        rows[2].do_action(0); check("a row can be selected", wait(lambda: "selected" in states(rows[2])) and last("files: ") == "1 File 3", states(rows[2]))
        key(e.KEY_DOWN); check("the arrows move the focus between rows", wait(lambda: "focused" in states(rows[3])), states(rows[3]))
        key(e.KEY_END); check("also to rows that were not there before",
                              wait(lambda: any("focused" in states(r) and r.get_name().startswith("File 5000") for r in children(files))))
        title = find("column header", "Size") or find("table column header", "Size"); title.do_action(0)
        check("sorting by a title", wait(lambda: last("sorted: ").startswith("1 true")), last("sorted: "))
        find("button", "Share").do_action(0); check("the toolbar", wait(lambda: last("tool: ") == "share"), last("tool: "))
        line = find("separator") or find("split pane"); Atspi.Value.set_current_value(line, 240)
        check("the split can be moved", wait(lambda: last("split: ") == "240"), last("split: "))
finally:
    enable(False)
finish()
