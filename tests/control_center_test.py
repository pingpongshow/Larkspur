#!/usr/bin/env python3
"""The menu bar's far end, Control Center, the keys for sound and light, and
the icons of apps. Needs SHELL_BAR=1 STATUS=1; the app is the Gallery's page "menus"."""
import threading
from status_rig import *
CONTROL = "Control Center"
def sh(*c): return subprocess.run(c, capture_output=True, text=True).stdout.strip()
def volume(): return int(sh("pactl", "get-sink-volume", "@DEFAULT_SINK@").split("/")[1].strip(" %"))
def muted(): return sh("pactl", "get-sink-mute", "@DEFAULT_SINK@").endswith("yes")
def light(): return int(open("/tmp/shell/backlight/panel/brightness").read())
def right_click(x, y):
    move(x, y); time.sleep(0.05)
    for v in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, v); mouse.syn(); time.sleep(0.05)
def is_open(title): return title in window_names()
def open_part(name, title=None): press_part(name); wait(lambda: is_open(title or name)); calm()
def esc(): key(e.KEY_ESC); wait(lambda: not set(window_names()) & {CONTROL, "Wi-Fi", "Battery", "Bluetooth", "Sound"}); calm()
def selected(title): return [n.get_name() for n in inside(title) if n.get_state_set().contains(Atspi.StateType.SELECTED) and n.get_name()]
def texts(title): return " | ".join(filter(None, (n.get_name() for n in inside(title))))

wait(lambda: part("Wi-Fi") and part("Battery")); move(WIDTH / 2, HEIGHT / 2); calm(); shot("1-bar")
check("the bar shows how things stand", list(parts())[:-1] == ["Battery", "Wi-Fi", CONTROL], list(parts()))
check("Wi-Fi says which", part_note("Wi-Fi") == "Home", part_note("Wi-Fi")); check("the battery how long", "64%" in part_note("Battery") and "3" in part_note("Battery"), part_note("Battery"))

# --- Control Center
open_part(CONTROL); shot("2-control"); check("the overview", all(t in buttons(CONTROL) for t in ("Wi-Fi", "Bluetooth", "Do Not Disturb", "Wi-Fi Details")), buttons(CONTROL)); check("at the keyboard's reach", key_window() != "Gallery", key_window())
x, y, w, h = place("Brightness", CONTROL); drag((x + w * 0.25, y + h / 2), (x + w * 0.8, y + h / 2), seconds=0.3); check("the light follows the slider", wait(lambda: 560 < light() < 760), light())
x, y, w, h = place("Volume", CONTROL); drag((x + w * 0.5, y + h / 2), (x + w * 0.25, y + h / 2), seconds=0.3); check("so does the sound", wait(lambda: 20 <= volume() <= 30), volume())
sh("pactl", "set-sink-volume", "larkspur_test_desk", "90%"); check("changes elsewhere show", wait(lambda: find("Volume", CONTROL).get_value_iface().get_current_value() > 0.8 or find("Volume", CONTROL).get_value_iface().get_current_value() > 80))
press_button("Wi-Fi", CONTROL); check("Wi-Fi can be turned off", wait(lambda: part_note("Wi-Fi") == "Off") and "set WirelessEnabled 0" in " ".join(said()) or "set WirelessEnabled False" in " ".join(said()), said()); calm(); shot("3-off"); press_button("Wi-Fi", CONTROL); check("and on", wait(lambda: part_note("Wi-Fi") == "Home"), part_note("Wi-Fi"))

# --- Which controls there are
def order(): return [b for b in buttons(CONTROL) if b in ("Wi-Fi", "Bluetooth", "Do Not Disturb", "Screenshot", "Battery")]
before = order(); press_button("Edit Controls", CONTROL); check("the tiles can be arranged", wait(lambda: any(b.startswith("Remove") for b in buttons(CONTROL))), buttons(CONTROL)); calm(); shot("3a-edit")
press_button("Remove Do Not Disturb", CONTROL); press_button("Done", CONTROL); check("one can go", wait(lambda: "Do Not Disturb" not in order() and "Wi-Fi Details" in buttons(CONTROL)), buttons(CONTROL)); calm(); shot("3b-less")
press_button("Edit Controls", CONTROL); wait(lambda: "Add Do Not Disturb" in buttons(CONTROL)); press_button("Add Do Not Disturb", CONTROL); press_button("Done", CONTROL); check("and come back", wait(lambda: "Do Not Disturb" in order()), order()); calm()

# --- Wi-Fi
press_button("Wi-Fi Details", CONTROL); check("the networks", wait(lambda: {"Home", "Garden", "Café Gratis", "Office", "Attic"} <= set(buttons(CONTROL))), buttons(CONTROL)); calm(); shot("4-wifi")
check("each once, and the one in use chosen", buttons(CONTROL).count("Home") == 1 and selected(CONTROL) == ["Home"], selected(CONTROL))
press_button("Garden", CONTROL); check("a password is asked for", wait(lambda: find("Password for Garden", CONTROL))); calm(); type_text("short"); check("too short to join", not find("Join", CONTROL).get_state_set().contains(Atspi.StateType.SENSITIVE)); type_text("er99"); shot("5-password"); key(e.KEY_ENTER)
check("a wrong one is told", wait(lambda: "The password is not right" in texts(CONTROL), 6), texts(CONTROL)); calm(); shot("6-wrong")
type_text("marigold77"); key(e.KEY_ENTER); check("the right one joins", wait(lambda: part_note("Wi-Fi") == "Garden", 6) and "join Garden wpa-psk" in said(), said()); calm(); check("and it is the one in use", wait(lambda: selected(CONTROL) == ["Garden"]), selected(CONTROL)); shot("7-joined")
check("the wrong password is not kept", fake("sum(isinstance(o, Saved) and o.name == 'Garden' for o in objects.values())") == "1", fake("[o.name for o in objects.values() if isinstance(o, Saved)]"))
press_button("Café Gratis", CONTROL); check("an open one joins at once", wait(lambda: part_note("Wi-Fi") == "Café Gratis", 6), part_note("Wi-Fi"))
press_button("Office", CONTROL); check("one for a company says what is missing", wait(lambda: "certificate" in texts(CONTROL)), texts(CONTROL))
press_button("Back", CONTROL); check("back to the overview", wait(lambda: "Bluetooth Details" in buttons(CONTROL)), buttons(CONTROL)); calm()

# --- Bluetooth, sound and energy
press_button("Bluetooth Details", CONTROL); wait(lambda: "Desk Mouse" in buttons(CONTROL)); calm(); check("only devices that are paired", "Somebody's TV" not in buttons(CONTROL) and selected(CONTROL) == ["Desk Mouse"], buttons(CONTROL)); shot("8-bluetooth")
press_button("Studio Headphones", CONTROL); check("one connects", wait(lambda: set(selected(CONTROL)) == {"Desk Mouse", "Studio Headphones"}), selected(CONTROL)); press_button("Old Keyboard", CONTROL); check("one that is away is told", wait(lambda: "did not answer" in texts(CONTROL)), texts(CONTROL)); calm(); shot("9-away"); press_button("Back", CONTROL); wait(lambda: "Sound Details" in buttons(CONTROL)); calm()
press_button("Sound Details", CONTROL); wait(lambda: "BigHeadphones" in buttons(CONTROL)); calm(); shot("10-sound"); press_button("BigHeadphones", CONTROL); check("another output", wait(lambda: sh("pactl", "get-default-sink") == "larkspur_test_head"), sh("pactl", "get-default-sink")); press_button("DeskSpeakers", CONTROL); wait(lambda: sh("pactl", "get-default-sink") == "larkspur_test_desk"); esc()
open_part("Battery"); check("the battery's page", "64%" in texts("Battery"), texts("Battery")); shot("11-battery"); press_button("Low Power", "Battery") if "Low Power" in buttons("Battery") else check("energy modes", False, buttons("Battery")); check("another mode", wait(lambda: "set ActiveProfile power-saver" in said()), said())
move(*part_place("Wi-Fi")); check("with one open, the mouse opens the next", wait(lambda: is_open("Wi-Fi") and not is_open("Battery")), window_names()); calm(); shot("12-next"); esc()

# --- What to show
x, y = part_place("Wi-Fi"); right_click(x, y); check("a right click asks what to show", wait(popups)); calm(); shot("13-choose"); key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_ENTER); check("the sound joins the bar", wait(lambda: part("Sound")), list(parts())); calm(); shot("14-sound")

# --- The keyboard
key(CTRL, e.KEY_F8); wait(lambda: key_window() != ""); time.sleep(0.2); key(e.KEY_RIGHT); key(e.KEY_ENTER); opened = wait(lambda: set(window_names()) & {"Battery", "Sound", "Wi-Fi"}); check("Control-F8 and arrows", opened, window_names()); calm(); shot("15-keys"); esc()
check("the app has the keyboard again", wait(lambda: front() == "Gallery"), front())

# --- The keys for sound and light
sh("pactl", "set-sink-volume", "larkspur_test_desk", "50%"); wait(lambda: volume() == 50); time.sleep(0.3)
key(e.KEY_VOLUMEUP); check("one step louder", wait(lambda: volume() == 56), volume()); check("a display says so", wait(lambda: is_open("Level")), window_names()); time.sleep(0.25); shot("16-level"); check("and goes", wait(lambda: not is_open("Level"), 4), window_names())
key(SHIFT, ALT, e.KEY_VOLUMEDOWN); check("a quarter of a step", wait(lambda: volume() in (54, 55)), volume())
key(e.KEY_VOLUMEDOWN, hold=1.6); v = volume(); check("held down it goes on", v < 20, v); time.sleep(0.4); check("until it is let go", volume() == v, (v, volume()))
key(e.KEY_VOLUMEUP); key(e.KEY_VOLUMEUP); wait(lambda: not muted() and volume() > 8); time.sleep(0.2); key(e.KEY_MUTE); check("mute", wait(muted)); time.sleep(0.2); shot("17-mute"); key(e.KEY_MUTE); check("and not", wait(lambda: not muted()))
b = light(); key(e.KEY_BRIGHTNESSDOWN); check("darker", wait(lambda: light() < b), (b, light()))
def keys_light(): return int(open("/tmp/shell/leds/smc::kbd_backlight/brightness").read())
wait(lambda: not is_open("Level"), 4); key(e.KEY_KBDILLUMUP); check("the keyboard lights up", wait(lambda: keys_light() > 0), keys_light()); check("a display says so too", wait(lambda: is_open("Level")), window_names()); time.sleep(0.25); shot("17b-keyboard-light")
key(e.KEY_KBDILLUMDOWN); check("and goes dark again", wait(lambda: keys_light() == 0), keys_light())

# --- Icons of apps, and music
app = subprocess.Popen([sys.executable, os.path.dirname(os.path.abspath(__file__)) + "/apps/tray_app.py"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); atexit.register(app.kill); heard = []
threading.Thread(target=lambda: [heard.append(l.strip()) for l in app.stdout], daemon=True).start()
def tell(code): app.stdin.write(code + "\n"); app.stdin.flush()
check("an app's icon comes in first", wait(lambda: list(parts())[0] == "Cloud", 6), list(parts())); calm(); shot("18-tray")
press_part("Cloud"); check("a click is for the app", wait(lambda: "activate" in heard), heard)
x, y = part_place("Cloud"); right_click(x, y); check("its menu", wait(popups)); calm(); shot("19-menu"); key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_ENTER); check("can be used", wait(lambda: "chose Pause Syncing" in heard), heard)
tell("status('Passive')"); check("one with nothing to say hides", wait(lambda: not part("Cloud")), list(parts())); tell("status('Active')"); wait(lambda: part("Cloud"))
tell("music()"); open_part(CONTROL); check("what plays", wait(lambda: "Blue Hour" in texts(CONTROL)), texts(CONTROL)); calm(); shot("20-music"); press_button("Pause", CONTROL); check("can be stopped", wait(lambda: "playpause" in heard and "Play" in buttons(CONTROL)), buttons(CONTROL)); esc()
subprocess.run(["pkill", "-9", "-x", "larkspur-shell"]); check("after a crash the icons come back", wait(lambda: part("Cloud"), 10), None)
app.kill(); check("an app that ends takes its icon along", wait(lambda: not part("Cloud")), list(parts()))

# --- What others listen to
rec = subprocess.Popen(["parecord", "-d", "larkspur_test_mic", "/dev/null"], stderr=subprocess.DEVNULL); atexit.register(rec.kill)
check("a dot while an app listens", wait(lambda: "microphone" in (part_note(CONTROL) or "")), part_note(CONTROL)); calm(); shot("21-recording"); rec.terminate(); check("and none after", wait(lambda: not part_note(CONTROL)), part_note(CONTROL))

# --- The battery runs down
fake("battery(19)"); check("a warning", wait(lambda: rows("Notifications", "Notifications") == ["Battery, Low Battery"]), rows("Notifications", "Notifications")); calm(); shot("22-low"); fake("battery(18)"); time.sleep(0.5); check("only once", len(rows("Notifications", "Notifications")) == 1)
fake("battery(18, 1, 5000)"); calm(); check("plugged in", "18%" in part_note("Battery"), part_note("Battery")); shot("23-charging")
finish()
