#!/usr/bin/env python3
"""Notifications: banners, the list of all, and Do Not Disturb. Needs SHELL_BAR=1 STATUS=1;
the app is the Gallery's page "menus"."""
from status_rig import *

class Sender:
    """An app that has something to say, and hears what becomes of it."""
    def __init__(self):
        self.bus = Gio.DBusConnection.new_for_address_sync(os.environ["DBUS_SESSION_BUS_ADDRESS"], Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
        self.heard = []
        self.bus.signal_subscribe(None, NOTIFY, None, "/org/freedesktop/Notifications", None, 0, lambda *a: self.heard.append((a[4], *a[5].unpack())))
    def call(self, method, args=None):
        r = self.bus.call_sync(NOTIFY, "/org/freedesktop/Notifications", NOTIFY, method, args, None, 0, 3000, None); return r.unpack()
    def say(self, title, body="", app="Letters", actions=(), replaces=0, patience=-1, icon="", **hints):
        hints = {k.replace("_", "-"): v if isinstance(v, GLib.Variant) else GLib.Variant({str: "s", bool: "b", int: "i"}[type(v)], v) for k, v in hints.items()}
        return self.call("Notify", GLib.Variant("(susssasa{sv}i)", (app, replaces, icon, title, body, list(actions), hints, patience)))[0]
    def closed(self, id): return next((h[2] for h in self.heard if h[:2] == ("NotificationClosed", id)), None)
    def chose(self, id): return [h[2] for h in self.heard if h[:2] == ("ActionInvoked", id)]
NOTIFY = "org.freedesktop.Notifications"
CRITICAL = GLib.Variant("y", 2)
def banners(): return rows("Notifications", window="Notifications")
def listed(): return rows("Notifications", window="Notification Center")

wait(lambda: part(CLOCK)); move(WIDTH / 2, HEIGHT / 2)
a, b = Sender(), Sender()
check("it answers as the standard says", a.call("GetServerInformation")[3] == "1.2" and {"actions", "body", "inline-reply"} <= set(a.call("GetCapabilities")[0]), a.call("GetCapabilities"))

# --- Banners
one = a.say("Anna", "See you at <b>eight</b> &amp; bring cake"); check("a banner comes in", wait(lambda: banners() == ["Letters, Anna"]), banners()); settle(); shot("1-banner")
check("marks in the text are not shown", described("Letters, Anna").startswith("See you at eight & bring cake"), described("Letters, Anna"))
check("it does not take the keyboard", front() == "Gallery", front())
check("and goes after a while", wait(lambda: not banners(), 8), banners()); check("but is kept", a.closed(one) is None, a.heard)
same = a.say("Anna", "Or nine?", replaces=one); check("a newer version takes its place", same == one, (one, same))
stranger = b.say("Me", "not yours", replaces=one); check("but not one of another app", stranger != one, stranger); wait(lambda: len(banners()) == 2); settle(); shot("2-two")
b.call("CloseNotification", GLib.Variant("(u)", (stranger,))); check("an app can take it back", wait(lambda: b.closed(stranger) == 3 and "Letters, Me" not in banners()), b.heard)
x, y, w, h = place("Letters, Anna"); wait(lambda: place("Letters, Anna")[1] < 60); calm(); x, y, w, h = place("Letters, Anna"); move(x + 80, y + 20); time.sleep(6.5); check("it stays while the mouse is there", banners() == ["Letters, Anna"], banners()); shot("3-mouse")
drag((x + 80, y + 25), (x + 330, y + 25), seconds=0.2); check("thrown out at the side", wait(lambda: not banners()), banners()); check("it is gone for good", wait(lambda: a.closed(one) == 2), a.heard); move(WIDTH / 2, HEIGHT / 2)

two = a.say("Meeting", "Starts in five minutes", actions=["default", "Open", "later", "Later", "join", "Join"], urgency=CRITICAL); wait(banners); calm(); shot("4-buttons")
check("what is urgent shows its buttons", {"Later", "Join"} <= set(buttons("Notifications")), buttons("Notifications")); time.sleep(6); check("and stays", banners() == ["Letters, Meeting"], banners())
press_button("Join", "Notifications"); check("a button tells the app", wait(lambda: a.chose(two) == ["join"]), a.heard); check("and it goes", wait(lambda: not banners()) and a.closed(two) == 2, a.heard)
three = a.say("Press me", actions=["default", ""]); wait(banners); calm(); x, y, w, h = place("Letters, Press me"); click(x + 100, y + 20); check("a click does the usual", wait(lambda: a.chose(three) == ["default"]), a.heard); move(WIDTH / 2, HEIGHT / 2)
check("with leave to come to the front", any(s[:2] == ("ActivationToken", three) and s[2] for s in a.heard), a.heard)
four = a.say("Ben", "Are you there?", actions=["inline-reply", "Reply"], urgency=CRITICAL); wait(banners); calm(); press_button("Reply", "Notifications"); calm(); type_text("On my way"); settle(); shot("5-reply"); key(e.KEY_ENTER)
check("an answer can be typed right there", wait(lambda: ("NotificationReplied", four, "On my way") in a.heard), a.heard); check("the keyboard goes back", wait(lambda: not banners() and front() == "Gallery") and wait(lambda: key_window() != "shell"), key_window())
five = a.say("Copying", "Photos", value=30); wait(banners); calm(); shot("6-progress"); a.call("CloseNotification", GLib.Variant("(u)", (five,)))
move(WIDTH / 2, HEIGHT / 2); passing = a.say("Volume", transient=True, patience=3000); wait(banners); check("what is only for now is not kept", wait(lambda: a.closed(passing) == 1, 6), a.heard)
for i in range(5): a.say(f"Burst {i}")
check("at most three at a time", wait(lambda: banners() == ["Letters, Burst 4", "Letters, Burst 3", "Letters, Burst 2"]), banners()); calm(); shot("7-burst")
started = time.time()
for i in range(300): a.say(f"Flood {i}", "x" * 5000)
check("a flood does no harm", time.time() - started < 8 and wait(lambda: banners()[0] == "Letters, Flood 299"), time.time() - started)

# --- The list
b.say("Backup done", "All files are safe", app="Keeper", patience=3000)
press_part(CLOCK); check("a click on the clock opens all", wait(lambda: listed()), window_names()); calm(); check("banners make way", wait(lambda: not banners()), banners()); shot("8-list")
check("by app, the newest first, and not all at once", listed()[:4] == ["Keeper, Backup done", "Letters, Flood 299", "Letters, Flood 298", "Letters, Flood 297"] and len(listed()) == 4, listed())
check("no more than sixty are kept", "57 more" in buttons("Notification Center"), buttons("Notification Center"))
press_button("57 more", "Notification Center"); check("the others are a press away", wait(lambda: len(listed()) > 40), len(listed())); calm(); shot("9-more")
new = b.say("While open", app="Keeper"); check("a new one joins the list, without a banner", wait(lambda: listed()[0] == "Keeper, While open") and not banners(), listed()[:2])
press_button("Clear Letters", "Notification Center"); check("those of an app can be cleared", wait(lambda: listed() == ["Keeper, While open", "Keeper, Backup done"]), listed()); calm(); shot("10-cleared")
month = text_of("Notification Center"); press_button("Next Month", "Notification Center"); calm(); check("the calendar turns", text_of("Notification Center") != month, text_of("Notification Center"))
press_button("Clear All", "Notification Center"); check("or all", wait(lambda: not listed() and b.closed(new) == 2), listed()); calm(); shot("11-none")
key(e.KEY_ESC); check("Escape closes it", wait(lambda: "Notification Center" not in window_names()), window_names())
check("the keyboard is with the app again", wait(lambda: key_window() != "shell"), key_window())
press_part(CLOCK); wait(lambda: "Notification Center" in window_names()); calm(); press_part(CLOCK); check("a second click closes it too", wait(lambda: "Notification Center" not in window_names()), window_names())
press_part(CLOCK); wait(lambda: "Notification Center" in window_names()); calm(); click(WIDTH / 3, HEIGHT / 2); check("and a click elsewhere", wait(lambda: "Notification Center" not in window_names()), window_names())

# --- Do Not Disturb
press_part("Control Center"); wait(lambda: "Control Center" in window_names()); calm(); press_button("Do Not Disturb", "Control Center"); check("Do Not Disturb is on", wait(lambda: part("Do Not Disturb")), parts()); key(e.KEY_ESC); wait(lambda: "Control Center" not in window_names())
quiet = a.say("Psst"); time.sleep(0.6); check("no banner now", not banners(), banners()); shot("12-quiet")
loud = a.say("Fire", urgency=CRITICAL); check("unless it is urgent", wait(lambda: banners() == ["Letters, Fire"]), banners()); a.call("CloseNotification", GLib.Variant("(u)", (loud,)))
subprocess.run(["pkill", "-9", "-x", "larkspur-shell"]); wait(lambda: False, 1); check("after a crash all is as it was", wait(lambda: part("Do Not Disturb"), 8), parts())
press_part(CLOCK); check("with the notifications", wait(lambda: listed() == ["Letters, Psst"]), listed()); key(e.KEY_ESC)
a.call("CloseNotification", GLib.Variant("(u)", (quiet,))); check("which their apps can still take back", wait(lambda: a.closed(quiet) == 3), a.heard)

# --- What is not as it should be
def refused(*args):
    try: a.call(*args); return False
    except GLib.Error: return True
check("nonsense is refused", refused("Notify", GLib.Variant("(s)", ("x",))) and refused("Nothing"))
a.say("", ""); a.say("x" * 100000, "\x07‮" + "<b" * 3000, icon="/dev/zero", image_path="file:///dev/random", desktop_entry="../../etc/passwd")
a.say("Lie", image_data=GLib.Variant("(iiibiiay)", (30000, 30000, 4, True, 8, 4, b"abc"))); time.sleep(0.8)
check("and does no harm", a.call("GetServerInformation")[0] == "Larkspur" and wait(lambda: part(CLOCK)))
finish()
