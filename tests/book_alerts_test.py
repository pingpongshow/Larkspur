#!/usr/bin/env python3
"""What is due is told, can be ticked off or put off there, and a click leads to it. SHELL_BAR=1."""
import datetime as dt, json, re, shutil, time
from status_rig import *
H = "/tmp/shell"; BOOKS = H + "/data/larkspur/books"; os.makedirs(BOOKS, exist_ok=True)
def book(id, name, kind): os.makedirs(f"{BOOKS}/{id}", exist_ok=True); json.dump(dict(id=id, name=name, color="#3B82F6", kinds=[kind]), open(f"{BOOKS}/{id}/about.json", "w"))
def put(b, uid, kind, *lines): open(f"{BOOKS}/{b}/{uid}.ics", "w").write("\r\n".join(["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:test", f"BEGIN:{kind}", f"UID:{uid}", "DTSTAMP:20260101T000000Z", *lines, f"END:{kind}", "END:VCALENDAR", ""]))
def read(b, uid): return open(f"{BOOKS}/{b}/{uid}.ics").read()
def at(seconds): return f"{dt.datetime.now() + dt.timedelta(seconds=seconds):%Y%m%dT%H%M%S}"
def banners(): return rows("Notifications", window="Notifications")
def state(): return json.load(open(H + "/config/larkspur/alerts.json"))
book("home", "Home", "events"); book("todo", "Reminders", "tasks")
# The apps run as the bus starts them, with the settings and files of this test.
env = {"XDG_CONFIG_HOME": H + "/config", "XDG_DATA_HOME": H + "/data", "WAYLAND_DISPLAY": mdbg.display(), "LANG": "en_US.UTF-8"}; old = subprocess.run(["systemctl", "--user", "show-environment"], capture_output=True, text=True).stdout
for s in ("larkspur-books", "larkspur-app-Reminders", "larkspur-app-Calendar"): subprocess.run(["systemctl", "--user", "stop", s], stderr=subprocess.DEVNULL)
subprocess.run(["systemctl", "--user", "daemon-reload"]); subprocess.run(["systemctl", "--user", "set-environment", *(f"{k}={v}" for k, v in env.items())])
import atexit
def restore():
    for s in ("larkspur-books", "larkspur-app-Reminders", "larkspur-app-Calendar"): subprocess.run(["systemctl", "--user", "stop", s], stderr=subprocess.DEVNULL)
    subprocess.run(["systemctl", "--user", "unset-environment", "XDG_CONFIG_HOME", "XDG_DATA_HOME"])
atexit.register(restore)
subprocess.run(["systemctl", "--user", "start", "larkspur-books"]); active = lambda s: subprocess.run(["systemctl", "--user", "is-active", s], capture_output=True, text=True).stdout.strip()
check("the service runs", wait(lambda: active("larkspur-books") == "active"), active("larkspur-books")); time.sleep(1)

put("todo", "oven", "VTODO", "SUMMARY:Turn off the oven", f"DUE:{at(4)}")
check("a reminder is told at its time", wait(lambda: any("Turn off the oven" in b for b in banners()), 10), banners()); calm(); shot("1-reminder"); name = banners()[0] if banners() else ""
check("as one of Reminders", name.startswith("Reminders,") and "Today at" in described(name), (name, described(name))); check("with what can be done", {"Done", "In an Hour"} <= set(buttons("Notifications")), buttons("Notifications"))
press_button("Done", "Notifications"); check("ticked off from there", wait(lambda: "STATUS:COMPLETED" in read("todo", "oven")), read("todo", "oven")); check("and gone", wait(lambda: not banners()), banners())
put("todo", "tea", "VTODO", "SUMMARY:Drink tea", f"DUE:{at(3)}"); wait(lambda: banners(), 10); calm(); press_button("In an Hour", "Notifications"); check("put off for an hour", wait(lambda: any(s["item"] == "tea.ics" for s in state().get("snoozed", []))), state()); check("which is still to be done", "COMPLETED" not in read("todo", "tea"))
put("home", "call", "VEVENT", "SUMMARY:Call with Sam", f"DTSTART:{at(304)}", f"DTEND:{at(2104)}", "LOCATION:Room 4", "BEGIN:VALARM", "ACTION:DISPLAY", "DESCRIPTION:x", "TRIGGER:-PT5M", "END:VALARM")
check("an event is told five minutes before", wait(lambda: any("Call with Sam" in b for b in banners()), 10), banners()); calm(); shot("2-event"); check("with its place", "Room 4" in described(banners()[0]), described(banners()[0])); x, y, w, h = place(banners()[0]); click(x + 60, y + 24)
check("a click starts the Calendar", wait(lambda: active("larkspur-app-Calendar") == "active", 10), active("larkspur-app-Calendar")); check("with the event open", wait(lambda: any("Call with Sam" in (n.get_name() or "") for a in children(Atspi.get_desktop(0)) if a.get_name() == "Calendar" for n in everything(a)), 12)); calm(); time.sleep(0.6); shot("3-calendar")
put("todo", "post", "VTODO", "SUMMARY:Post the letter", f"DUE:{at(3)}"); wait(lambda: banners(), 10); time.sleep(0.8); calm(); x, y, w, h = place(banners()[0]); click(x + 60, y + 24)
check("the same with Reminders", wait(lambda: any("Post the letter" in (n.get_name() or "") for a in children(Atspi.get_desktop(0)) if a.get_name() == "Reminders" for n in everything(a)), 12)); calm(); time.sleep(0.4); shot("4-reminders")
# What was due while the computer was off, unless it is too old.
subprocess.run(["systemctl", "--user", "stop", "larkspur-books"]); s = state(); s["until"] = time.time() - 978307200 - 7200; json.dump(s, open(H + "/config/larkspur/alerts.json", "w")); [os.remove(f) for f in (f"{BOOKS}/todo/tea.ics", f"{BOOKS}/todo/post.ics", f"{BOOKS}/home/call.ics")]; put("todo", "missed", "VTODO", "SUMMARY:Missed one", f"DUE:{at(-3600)}"); put("todo", "ancient", "VTODO", "SUMMARY:Ancient one", f"DUE:{at(-200000)}"); subprocess.run(["systemctl", "--user", "start", "larkspur-books"])
check("what was missed is told", wait(lambda: any("Missed one" in b for b in banners()), 10), banners()); check("but nothing old", not any("Ancient" in b for b in banners()), banners()); finish()
