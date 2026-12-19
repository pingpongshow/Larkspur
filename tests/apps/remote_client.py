#!/usr/bin/env python3
"""An app that wants to see and control the computer, as RustDesk does: over the desktop portal.
   remote_client.py APP-ID|- PERSIST-MODE [RESTORE-TOKEN]
Prints one line of JSON for each step. Then takes one JSON list a line on its input:
["abs", x, y]  ["rel", dx, dy]  ["button", code, 1|0]  ["axis", dx, dy, finish]  ["steps", axis, n]
["key", code, 1|0]  ["sym", keysym, 1|0]  ["quit"]   and says {"did": ...} after each."""
import json, os, sys, threading
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib
bus = Gio.bus_get_sync(Gio.BusType.SESSION); loop = GLib.MainLoop(); P = ("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop")
REMOTE, CAST = "org.freedesktop.portal.RemoteDesktop", "org.freedesktop.portal.ScreenCast"; n = 0; session = None; stream = None
def say(**k): print(json.dumps(k), flush=True)
app, persist, token = sys.argv[1], int(sys.argv[2]), (sys.argv[3] if len(sys.argv) > 3 else "")
if app != "-":
    # As a program outside a container tells the portal who it is.
    bus.call_sync(*P, "org.freedesktop.host.portal.Registry", "Register", GLib.Variant("(sa{sv})", (app, {})), None, 0, -1, None)
def ask(interface, method, sig, args, options, then):
    global n; n += 1; handle = f"t{os.getpid()}_{n}"; sender = bus.get_unique_name()[1:].replace(".", "_")
    def answered(_c, _s, _p, _i, _n, v): bus.signal_unsubscribe(sub); code, results = v.unpack(); say(step=method, code=code); then(results) if code == 0 else None if method == "Start" else loop.quit()
    sub = bus.signal_subscribe(P[0], "org.freedesktop.portal.Request", "Response", f"{P[1]}/request/{sender}/{handle}", None, 0, answered)
    bus.call_sync(*P, interface, method, GLib.Variant(sig, (*args, {**options, "handle_token": GLib.Variant("s", handle)})), None, 0, -1, None)
def started(r):
    global stream
    stream = r["streams"][0][0] if r.get("streams") else None
    say(started=True, devices=r.get("devices"), streams=[[s[0], s[1].get("size")] for s in r.get("streams", [])], restore_token=r.get("restore_token", ""), persist_mode=r.get("persist_mode", 0))
def created(r):
    global session; session = r["session_handle"]; bus.signal_subscribe(P[0], "org.freedesktop.portal.Session", "Closed", session, None, 0, lambda *a: (say(step="Closed"), loop.quit()))
    devices = {"types": GLib.Variant("u", 3), "persist_mode": GLib.Variant("u", persist)}
    if token: devices["restore_token"] = GLib.Variant("s", token)
    ask(REMOTE, "SelectDevices", "(oa{sv})", (session,), devices, lambda r:
        ask(CAST, "SelectSources", "(oa{sv})", (session,), {"types": GLib.Variant("u", 1), "cursor_mode": GLib.Variant("u", 2)}, lambda r:
            ask(REMOTE, "Start", "(osa{sv})", (session, ""), {}, started)))
ask(REMOTE, "CreateSession", "(a{sv})", (), {"session_handle_token": GLib.Variant("s", f"s{os.getpid()}")}, created)
def notify(method, sig, *args, options=None): bus.call_sync(*P, REMOTE, method, GLib.Variant(sig, (session, options or {}, *args)), None, 0, -1, None)
def do(c):
    try:
        if c[0] == "quit": return loop.quit()
        if c[0] == "abs": notify("NotifyPointerMotionAbsolute", "(oa{sv}udd)", stream, float(c[1]), float(c[2]))
        elif c[0] == "rel": notify("NotifyPointerMotion", "(oa{sv}dd)", float(c[1]), float(c[2]))
        elif c[0] == "button": notify("NotifyPointerButton", "(oa{sv}iu)", c[1], c[2])
        elif c[0] == "axis": notify("NotifyPointerAxis", "(oa{sv}dd)", float(c[1]), float(c[2]), options={"finish": GLib.Variant("b", bool(c[3]))})
        elif c[0] == "steps": notify("NotifyPointerAxisDiscrete", "(oa{sv}ui)", c[1], c[2])
        elif c[0] == "key": notify("NotifyKeyboardKeycode", "(oa{sv}iu)", c[1], c[2])
        elif c[0] == "sym": notify("NotifyKeyboardKeysym", "(oa{sv}iu)", c[1], c[2])
        say(did=c)
    except GLib.Error as error: say(did=c, error=error.message)
def commands():
    for line in sys.stdin: GLib.idle_add(do, json.loads(line))
    GLib.idle_add(loop.quit)
threading.Thread(target=commands, daemon=True).start(); loop.run()
