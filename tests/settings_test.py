#!/usr/bin/env python3
"""The Settings app, page by page: what is chosen there is kept, and takes effect. Needs SHELL_BAR=1 and STATUS=1."""
from settings_rig import *
def title(): return settings_window().get_name()
def listed(): return [n.get_name() for n in children(next(n for n in all_nodes() if n.get_name() == "Settings" and n.get_role_name() in ("list", "list box"))) if n.get_role_name() == "list item"]
def screen(): return mdbg.send("screens").split()
def alert(): return any(n.get_role_name() in ("alert", "dialog", "notification") and n.get_name() for n in all_nodes())

# --- From the shell
wait(lambda: "Wi-Fi" in parts(), 15)
start_settings()
click(20, 12); wait(menus); choose("Settings…"); check("it opens from the system's menu", wait(settings_window)); settle(); time.sleep(0.5); shot("01-first")
check("with the network first", title() == "Wi-Fi", title())
pages = listed(); check("all pages are there, in the order of the Mac", len(pages) == 22 and pages[4:6] == ["General", "Accessibility"] and "About" not in pages, pages)
key(CMD, e.KEY_W); check("closing ends it", wait(ended, 6)); start_settings("keyboard"); check("it starts at a page", title() == "Keyboard", title())

# --- Getting around
open_page("Sound"); key(CMD, e.KEY_LEFTBRACE); check("back", wait(lambda: title() == "Keyboard"), title()); key(CMD, e.KEY_RIGHTBRACE); check("forward", wait(lambda: title() == "Sound"), title())
key(CMD, e.KEY_F); type_text("ethernet"); check("the search knows other words", wait(lambda: listed() == ["Network"]), listed()); key(e.KEY_ENTER); check("Return opens it", wait(lambda: title() == "Network")); shot("02-search")
key(e.KEY_ESC); check("Escape shows all again", wait(lambda: len(listed()) == 22))
key(CMD, e.KEY_F); type_text("trash"); check("pages in General are found too", wait(lambda: listed() == ["Storage"]), listed()); key(e.KEY_ESC); wait(lambda: len(listed()) == 22)

# --- General, as on the Mac, and Storage in it
open_page("General"); check("General leads to the pages it holds", all(n in texts() for n in ("About", "Storage", "Login Items", "Language & Region", "Date & Time")), texts()); shot("02b-general")
do("Storage"); check("Storage", wait(lambda: title() == "Storage")); check("General stays lit", next(n for n in all_nodes() if n.get_name() == "General" and n.get_role_name() == "list item").get_state_set().contains(Atspi.StateType.SELECTED))
check("it measures what is there", wait(lambda: any(t.endswith(" used") for t in texts()) and "Calculating…" not in texts(), 20), texts()); check("by kind", all(k in texts() for k in ("Documents", "Pictures", "Trash", "System and Other"))); time.sleep(0.4); shot("02c-storage")
key(CMD, e.KEY_LEFTBRACE); check("and Back to General", wait(lambda: title() == "General"), title())

# --- Appearance
open_page("Appearance"); do("Dark", "radio button"); check("dark", stored("appearance", lambda s: s["mode"] == "dark")); time.sleep(0.8); shot("03-dark")
do("Purple", "radio button"); check("another colour", stored("appearance", lambda s: s["accent"] == "purple")); time.sleep(0.5); shot("04-purple"); check("its name is there", "Purple" in texts())
do("Light", "radio button"); do("Blue", "radio button"); check("and back", stored("appearance", lambda s: s["mode"] == "light" and s["accent"] == "blue"))
open_page("Accessibility"); do("Reduce motion"); check("less motion", stored("appearance", lambda s: s["reduceMotion"] is True)); do("Reduce motion"); check("and more", stored("appearance", lambda s: s["reduceMotion"] is False))

# --- Dock and menu bar
open_page("Desktop & Dock"); size = frame("files")[2]; set_value("Size", 80); check("a larger Dock", stored("dock", lambda s: s["size"] == 80) and wait(lambda: frame("files")[2] > size + 10), (size, frame("files"))); set_value("Size", 50)
do("Left", "radio button"); check("at the left", wait(lambda: int(dock()["rooms"].split(",")[0]) > 40), dock()); do("Bottom", "radio button"); wait(lambda: int(dock()["rooms"].split(",")[2].split()[0]) > 40)
open_page("Menu Bar"); do("Sound", None); check("sound in the menu bar", wait(lambda: "Sound" in parts()), list(parts())); do("Sound", None); check("and not", wait(lambda: "Sound" not in parts()), list(parts()))

# --- Displays
open_page("Displays"); settle(); before = screen(); w = before[3]; shot("05-displays")
if w == "1280" and before[5] == "1":  # the modes that the VM has then
    pick("Resolution", "1920 × 1080"); check("another resolution", wait(lambda: screen()[3] == "1920"), screen()); check("it asks to keep it", wait(lambda: settings_node("Keep"))); settle(); time.sleep(0.5); shot("06-trial")
    check("nothing is kept yet", not file("displays"), file("displays")); do("Go Back"); check("and goes back", wait(lambda: screen()[3] == w), screen())
    pick("Resolution", "1920 × 1080"); wait(lambda: settings_node("Keep")); do("Keep"); check("or stays", stored("displays", lambda s: any(c.get("mode", [0])[0] == 1920 for c in s.values())) and screen()[3] == "1920", (screen(), file("displays")))
    pick("Size of text and controls", "1536 × 864"); check("larger text", wait(lambda: screen()[5] == "1.25"), screen()); check("it counts down", wait(lambda: any("seconds" in t for t in texts())), texts()[-6:]); shot("07-larger")
    check("and gives up after 15 seconds", wait(lambda: screen()[5].startswith("1") and float(screen()[5]) == 1, 18), screen()); check("the question goes too", wait(lambda: not any("Keep" == t for t in texts())))
    pick("Resolution", "%s × %s" % (w, before[4])); wait(lambda: settings_node("Keep")); do("Keep"); check("as it was", stored("displays", lambda s: not any(c.get("mode") for c in s.values())) and screen()[3] == w, (screen(), file("displays")))
    mdbg.send("screen-add 1280 800 1"); check("a second one", wait(lambda: len([n for n in all_nodes() if n.get_name() in ("Main display",)]) > 0 and len(mdbg.send("screens").splitlines()) == 2), mdbg.send("screens")); settle(); time.sleep(0.5); shot("08-two")
    print(mdbg.send("screens")); second = mdbg.send("screens").splitlines()[1].split()[0]
    # One that shows the same as the other, and is no place of its own.
    def line(name): return next((l.split() for l in mdbg.send("screens").splitlines() if l.split()[0] == name), [])
    pick("Display", "Display (" + second); settle(); pick("Use as", "Mirror for"); wait(lambda: settings_node("Keep")); do("Keep")
    check("a mirror", wait(lambda: line(second)[-1] == screen()[0] and line(second)[3] == "0"), mdbg.send("screens")); settle(); time.sleep(0.4); shot("08b-mirror")
    check("it is not a main display", not any(n.get_name() == "Main display" and n.get_role_name() == "label" for n in all_nodes()), texts()[-20:])
    check("and is kept", stored("displays", lambda s: any(c.get("mirror") for c in s.values())), file("displays"))
    pick("Use as", "Extended display"); wait(lambda: settings_node("Keep")); do("Keep"); check("extended again", wait(lambda: line(second)[-1] == "-" and line(second)[3] == "1280"), mdbg.send("screens"))
    mdbg.send("screen-remove " + second); wait(lambda: len(mdbg.send("screens").splitlines()) == 1); settle()
    # Turned on its side: as tall as it was wide.
    pick("Rotation", "90°"); check("turned", wait(lambda: screen()[3] == before[4] and screen()[4] == w and screen()[8] == "90"), screen()); wait(lambda: settings_node("Keep")); settle(); time.sleep(0.6); shot("08c-turned")
    do("Keep"); check("and kept", stored("displays", lambda s: any(c.get("rotation") == 90 for c in s.values())), file("displays"))
    pick("Rotation", "Standard"); wait(lambda: settings_node("Keep")); do("Keep"); check("and back", wait(lambda: screen()[3] == w and screen()[8] == "0"), screen())
# Night light: a virtual machine cannot change the colours, and says so; the schedule and what is set by hand still work.
check("night light", wait(lambda: settings_node("Schedule") and any("can’t change their colours" in t for t in texts())), texts()[-12:])
pick("Schedule", "Custom"); check("from and to", wait(lambda: settings_node("From") and stored("night-light", lambda s: s.get("schedule") == "custom")), file("night-light"))
pick("Schedule", "Off")
# The custom hours may include now; without a schedule it goes off, and only then is it turned on by hand.
switched = lambda: settings_node("Night Light now").get_state_set().contains(Atspi.StateType.CHECKED)
check("off without a schedule", wait(lambda: not switched()), file("night-light")); do("Night Light now"); check("on by hand", stored("night-light", lambda s: s.get("manual") is True and s.get("since")) and wait(lambda: any(t.startswith("Until") for t in texts())), (file("night-light"), texts()[-10:]))
shot("08d-night"); do("Night Light now"); check("and off", stored("night-light", lambda s: s.get("manual") is False), file("night-light"))

# --- Pointer and keyboard
open_page("Mouse"); set_value("Tracking speed", 0.5); do("Natural scrolling"); do("Right", "radio button"); check("the mouse", stored("pointer", lambda s: s["mouse"]["speed"] == 0.5 and not s["mouse"]["naturalScrolling"] and s["mouse"]["leftHanded"]), file("pointer"))
print(mdbg.send("devices")); do("Left", "radio button"); do("Natural scrolling"); check("and back", stored("pointer", lambda s: not s["mouse"]["leftHanded"] and s["mouse"]["naturalScrolling"]), file("pointer"))
open_page("Trackpad"); do("Tap to click"); check("the trackpad", stored("pointer", lambda s: not s["trackpad"]["tapToClick"]), file("pointer")); do("Tap to click")
open_page("Keyboard"); do("Add…"); wait(lambda: "Add a Layout" in [n.get_name() for n in children(root())]); settle(); time.sleep(0.3); type_text("german"); pump(0.3); shot("09-layouts"); key(e.KEY_ENTER)
check("a second layout", stored("keyboard", lambda s: len(s.get("layouts", [])) == 2 and s["layouts"][1].startswith("de")), file("keyboard").get("layouts")); check("the menu bar shows it", wait(lambda: part_note("Keyboard Layout") is not None), list(parts())); shot("10-indicator")
first = part_note("Keyboard Layout"); key(CTRL, e.KEY_SPACE); check("Control-Space goes to the next", wait(lambda: part_note("Keyboard Layout") != first), part_note("Keyboard Layout")); press_part("Keyboard Layout"); check("its menu", wait(lambda: menus() and first in items(menus()[0])), [items(m) for m in menus()]); shot("11-menu"); choose(first); check("and back", wait(lambda: part_note("Keyboard Layout") == first))

# --- Notifications
GLib.idle_add(lambda: None); subprocess.run(["gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications", "--object-path", "/org/freedesktop/Notifications", "--method", "org.freedesktop.Notifications.Notify", "Gallery", "0", "", "Hello", "", "[]", "{}", "3000"], stdout=subprocess.DEVNULL)
open_page("Notifications"); check("an app that said something is there", wait(lambda: "Gallery" in texts()), texts()[-8:]); shot("12-notifications"); do("Do Not Disturb"); check("do not disturb", wait(lambda: "Do Not Disturb" in parts()), list(parts())); do("Do Not Disturb"); wait(lambda: "Do Not Disturb" not in parts())

# --- Networks
open_page("Network"); check("addresses", wait(lambda: "192.0.2.17" in texts() and "192.0.2.53" in texts()), texts()); check("a VPN", "Work" in texts()); do("Work"); check("is turned on", wait(lambda: any("WireGuard, connected" in t for t in texts())), texts()[-8:]); shot("13-network"); do("Work"); check("and off", wait(lambda: "close" in said()), said())
open_page("Wi-Fi"); do("Join Garden"); wait(lambda: settings_node("Password")); settle(); time.sleep(0.4); type_text("wrongpass"); shot("14-password"); key(e.KEY_ENTER); check("a wrong password", wait(lambda: any("not right" in t for t in texts()), 8)); settle(); time.sleep(0.4); type_text("marigold77"); key(e.KEY_ENTER)
check("the right one joins", wait(lambda: not any("Join Garden" == n.get_name() for n in all_nodes()) and "Connected" in texts(), 8), texts()[-12:]); shot("15-joined")
# The network of a company: a name and a password, and whose certificate the network must have.
def fill(name, text): Atspi.EditableText.set_text_contents(settings_node(name), text); pump(0.15)
do("Join Office"); check("it asks how to sign in", wait(lambda: settings_node("User name") and settings_node("Domain")), texts()[-14:]); settle(); time.sleep(0.3); shot("15a-sign-in")
do("Join", "button"); check("what is missing is said", wait(lambda: any("user name is needed" in t for t in texts())), texts()[-10:])
fill("User name", "sam"); fill("Password", "wrong-one"); do("Join", "button")
check("without its certificate or domain it is not tried", wait(lambda: any("no other network can pose as it" in t for t in texts())) and not any(l.startswith("join Office") for l in said()), said()[-4:])
fill("Domain", "radius.example.edu"); fill("Anonymous name", "anonymous"); do("Join", "button")
check("it signs in with PEAP, checking the domain", wait(lambda: "eap peap sam anonymous-identity=anonymous domain-suffix-match=radius.example.edu phase2-auth=mschapv2 system-ca-certs=1" in said() and "join Office wpa-eap" in said(), 8), said()[-4:])
check("a wrong password asks again", wait(lambda: settings_node("User name") and any("not right" in t for t in texts()), 8), texts()[-12:]); settle(); time.sleep(0.3)
fill("User name", "sam"); fill("Password", "tulip-desk-9"); fill("Domain", "radius.example.edu"); do("Join", "button")
check("the right one joins", wait(lambda: not any("Join Office" == n.get_name() for n in all_nodes()) and any(l.startswith("join Office") for l in said()[-3:]), 8), texts()[-12:])
# Addresses set by hand, for the cable.
fake("wired(True)"); open_page("Network"); check("the cable is there", wait(lambda: "198.51.100.40" in texts() and "Given by the network (DHCP)" in texts()), texts())
do("Configure addresses of Ethernet"); check("its addresses", wait(lambda: settings_node("Subnet mask")), texts()[-14:]); settle(); time.sleep(0.3)
check("starting from those it has", Atspi.Text.get_text(settings_node("IP address"), 0, -1) == "198.51.100.40" and Atspi.Text.get_text(settings_node("Subnet mask"), 0, -1) == "255.255.255.0", texts()[-14:])
pick("Configure IPv4", "Manually"); fill("IP address", "198.51.100.300"); do("OK", "button"); check("a wrong address is said", wait(lambda: any("four numbers from 0 to 255" in t for t in texts())), texts()[-8:])
fill("IP address", "198.51.100.77"); fill("Subnet mask", "/25"); fill("Router", "198.51.100.1"); fill("DNS servers", "9.9.9.9, 2620:fe::fe"); shot("15b-addresses"); do("OK", "button")
check("they are kept", wait(lambda: any(l.startswith("update") and "method=manual" in l and "198.51.100.77/25" in l and "gateway=198.51.100.1" in l and "dns=[151587081]" in l and "ignore-auto-dns=1" in l for l in said()), 8), said()[-4:])
check("also for IPv6", "dns6 262000fe0000000000000000000000fe" in said(), said()[-4:])
check("and used at once", wait(lambda: "reapply eth0" in said() and "198.51.100.77" in texts() and "Set by hand" in texts(), 8), (said()[-3:], texts()[-16:]))
do("Configure addresses of Ethernet"); wait(lambda: settings_node("Subnet mask")); settle(); time.sleep(0.3)
check("by hand it shows what was set", Atspi.Text.get_text(settings_node("Subnet mask"), 0, -1) == "255.255.255.128" and Atspi.Text.get_text(settings_node("DNS servers"), 0, -1) == "9.9.9.9, 2620:fe::fe", texts()[-14:])
pick("Configure IPv4", "Using DHCP"); fill("DNS servers", ""); do("OK", "button")
check("and back to the network's", wait(lambda: any(l.startswith("update") and "method=auto" in l and "gateway" not in l and "ignore-auto-dns=0" in l for l in said()[-3:]), 8), said()[-4:]); fake("wired(False)")
open_page("Bluetooth"); check("it looks for devices", wait(lambda: "look" in said() and "agent" in said()), said()); do("Pair Somebody's TV"); check("both show a code", wait(lambda: "004711" in texts(), 8), texts()[-8:]); settle(); time.sleep(0.5); shot("16-code"); do("Cancel"); check("no", wait(lambda: "refused" in said()), said())
time.sleep(0.5); do("Pair Somebody's TV"); wait(lambda: "004711" in texts()); settle(); do("Pair"); check("yes", wait(lambda: "paired" in said()), said()); check("it is one of ours", wait(lambda: any((n.get_name() or "") == "Options for Somebody's TV" for n in all_nodes())))
open_page("About"); check("and it stops looking", wait(lambda: "look no more" in said()), said()[-4:])
check("nothing went wrong", "rror" not in open("/tmp/settings.log").read(), open("/tmp/settings.log").read()[-600:])
finish()
