#!/usr/bin/env python3
"""An app that wants to show the screen, as a browser does: over the desktop portal. Prints one line of JSON for each step,
saves what it gets with gst-launch, and ends when a line comes on its input, or when the other side ends it.
   share_client.py TYPES(1 screen, 2 window, 3 both) PICTURE.png    or    share_client.py access"""
import json, os, subprocess, sys, threading
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib
bus = Gio.bus_get_sync(Gio.BusType.SESSION); loop = GLib.MainLoop(); P = ("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop"); CAST = "org.freedesktop.portal.ScreenCast"; n = 0
def say(**k): print(json.dumps(k), flush=True)
if sys.argv[1] == "access":
    r = bus.call_sync("org.freedesktop.impl.portal.desktop.larkspur", P[1], "org.freedesktop.impl.portal.Access", "AccessDialog", GLib.Variant("(osssssa{sv})", (P[1] + "/request/1/a", "org.larkspur.TextEditor", "", "Use the camera?", "Text Editor wants to use the camera.", "", {"grant_label": GLib.Variant("s", "_Allow")})), None, 0, 60000, None); say(answer=r.unpack()[0]); sys.exit()
def ask(method, sig, args, options, then):
    global n; n += 1; token = f"t{os.getpid()}_{n}"; sender = bus.get_unique_name()[1:].replace(".", "_")
    def answered(_c, _s, _p, _i, _n, v): bus.signal_unsubscribe(sub); code, results = v.unpack(); say(step=method, code=code); then(results) if code == 0 else loop.quit()
    sub = bus.signal_subscribe(P[0], "org.freedesktop.portal.Request", "Response", f"{P[1]}/request/{sender}/{token}", None, 0, answered)
    bus.call_sync(*P, CAST, method, GLib.Variant(sig, (*args, {**options, "handle_token": GLib.Variant("s", token)})), None, 0, -1, None)
def started(r):
    global player; node, facts = r["streams"][0]; say(node=node, **{k: v for k, v in facts.items() if k in ("size", "source_type")})
    fd = bus.call_with_unix_fd_list_sync(*P, CAST, "OpenPipeWireRemote", GLib.Variant("(oa{sv})", (session, {})), None, 0, -1, None, None)[1].get(0); os.set_inheritable(fd, True)
    out = subprocess.run(["timeout", "15", "gst-launch-1.0", "-q", "pipewiresrc", f"fd={fd}", f"path={node}", "num-buffers=3", "!", "videoconvert", "!", "pngenc", "snapshot=false", "!", "multifilesink", f"location={sys.argv[2]}"], pass_fds=(fd,), capture_output=True, text=True)
    say(saved=out.returncode == 0 and os.path.exists(sys.argv[2]), said=out.stderr[-300:])
def created(r):
    global session; session = r["session_handle"]; bus.signal_subscribe(P[0], "org.freedesktop.portal.Session", "Closed", session, None, 0, lambda *a: (say(step="Closed"), loop.quit()))
    ask("SelectSources", "(oa{sv})", (session,), {"types": GLib.Variant("u", int(sys.argv[1])), "cursor_mode": GLib.Variant("u", 2)}, lambda r: ask("Start", "(osa{sv})", (session, ""), {}, started))
ask("CreateSession", "(a{sv})", (), {"session_handle_token": GLib.Variant("s", f"s{os.getpid()}")}, created)
threading.Thread(target=lambda: (sys.stdin.readline(), GLib.idle_add(loop.quit)), daemon=True).start(); loop.run()
