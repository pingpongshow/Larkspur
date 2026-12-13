#!/usr/bin/env python3
"""The picture behind all windows, and the window to choose it. Expects the shell with an empty session."""
import gi, json, os, subprocess, sys
from settings_rig import *
FILE = "/tmp/shell/config/larkspur/wallpaper.json"
def chosen(): return json.load(open(FILE))
def kept(test): return wait(lambda: test(chosen()), 3)
def at(*points):
    w, h, data = mdbg.pixels()
    return [tuple(data[(int(y * SCALE) * w + int(x * SCALE)) * 3:][:3]) for x, y in points]
SPOTS = [(WIDTH * .06, HEIGHT * .3), (WIDTH * .95, HEIGHT * .5), (WIDTH * .9, HEIGHT * .9)]
def change(action):
    """Colours before, in the middle of, and after it."""
    before = at(*SPOTS); action(); wait(lambda: at(*SPOTS) != before, 6); during = at(*SPOTS); time.sleep(1.2); settle()
    return before, during, at(*SPOTS)
def distance(a, b): return max(abs(p - q) for x, y in zip(a, b) for p, q in zip(x, y))
def write(**values):
    with open(FILE + ".new", "w") as f: json.dump(values, f)
    os.rename(FILE + ".new", FILE)
def node(title, role=None): return next(n for n in all_nodes() if n.get_name() == title and (not role or n.get_role_name() == role))

time.sleep(1); shot("0-usual"); usual = at(*SPOTS)
check("a picture is there", len(set(usual)) == 3 and all(sum(c) > 0 for c in usual), usual)

# --- The window
start_settings("wallpaper")
check("the page opens", wait(lambda: node("Photos and Videos"))); settle(); time.sleep(2); shot("1-window")
w = windows()[-1]; room = int(dock()["rooms"].split(",")[2].split()[0])
check("it does not reach under the Dock", w[1] >= 24 and w[1] + w[3] <= HEIGHT - room, (w, dock()))
tiles = [n.get_name() for n in all_nodes() if n.get_role_name() == "radio button"]
check("with our pictures and colours", tiles[0] == "Larkspur" and {"Aurora", "Dunes", "Petals", "Prism", "Silk", "Teal"} <= set(tiles), tiles)

before, during, after = change(lambda: node("Dunes", "radio button").do_action(0))
check("another one is shown", distance(before, after) > 12, (before, after))
check("it fades in", distance(during, before) < distance(after, before), (before, during, after))
check("and kept", kept(lambda s: s["picture"] == "Dunes")); shot("2-dunes")

# --- The keyboard: the arrows move, the space bar chooses.
def focused(): return next((n.get_name() for n in all_nodes() if n.get_state_set().contains(Atspi.StateType.FOCUSED)), None)
for _ in range(12):
    if steady(focused)() == "Dunes": break
    key(e.KEY_TAB); pump(0.25)
check("Tab reaches the one in use", steady(focused)() == "Dunes", steady(focused)())
key(e.KEY_LEFT); time.sleep(0.2); shot("3-keys"); key(e.KEY_SPACE); check("the keyboard can choose", kept(lambda s: s["picture"] not in ("Dunes", "Larkspur")), chosen())

# --- Colours
node("Teal", "radio button").do_action(0); kept(lambda s: s["picture"] == ""); time.sleep(1.2); settle()
teal = at(*SPOTS); check("a plain colour", distance(teal, [(0x2f, 0x7f, 0x86)] * 3) <= 2, teal); shot("4-color")

# --- A photo
os.makedirs("/tmp/shell/photos", exist_ok=True)
subprocess.run(["python3", "-c", "from PIL import Image; i = Image.new('RGB', (400, 400), (200, 40, 40)); i.paste((40, 40, 200), (0, 0, 200, 400)); i.save('/tmp/shell/photos/Half and Half.png')"], check=True)
open("/tmp/shell/photos/broken.jpg", "wb").write(b"\xff\xd8\xff\xe0" + os.urandom(5000))
photo = "/tmp/shell/photos/Half and Half.png"
write(picture=photo, photos=[photo, "/tmp/shell/photos/broken.jpg"], color="#2f7f86"); time.sleep(1.5); settle()
a, b = at((WIDTH * .03, HEIGHT * .5), (WIDTH * .97, HEIGHT * .5)); check("a photo fills the screen", a[2] > 150 and b[0] > 150, (a, b))
check("and is in the window", wait(lambda: node("Half and Half", "radio button"))); time.sleep(1); shot("5-photo")
write(picture=photo, photos=[photo], color="#2f7f86", placement="fit"); time.sleep(1.5); settle()
a, b = at((WIDTH * .03, HEIGHT * .5), (WIDTH * .97, HEIGHT * .5)); check("or fits it, beside the colour", distance([a, b], [(0x2f, 0x7f, 0x86)] * 2) <= 2, (a, b)); shot("6-fit")
write(picture="/tmp/shell/photos/broken.jpg", photos=[]); time.sleep(2); settle()
check("a damaged one gives way to ours", distance(at(*SPOTS), usual) <= 3, (at(*SPOTS), usual)); check("and nothing is lost", "crash" not in mdbg.send("shell"))

# --- The file dialog
node("Add…").do_action(0); opened = wait(lambda: len(windows()) >= 2 and "Settings" != windows()[-1][5], 20); time.sleep(1); shot("7-dialog"); check("Add… asks for files", opened, windows()); w = windows()[-1]; check("and the dialog fits on the screen", w[0] + w[2] <= WIDTH and w[1] + w[3] <= HEIGHT, w)
if opened:
    key(e.KEY_SLASH); time.sleep(0.5); type_text("tmp"); key(e.KEY_SLASH); type_text("shell"); key(e.KEY_SLASH); type_text("photos"); key(e.KEY_SLASH); type_text("Half and Half.png"); time.sleep(0.5); shot("8-typed"); key(e.KEY_ENTER); time.sleep(1); settle(); key(e.KEY_ENTER)
    check("and the one opened is used", wait(lambda: chosen()["picture"] == photo, 5), chosen()); time.sleep(1); shot("9-added")

# --- What moves
def films(): return [(size, int(count), playing == "true") for size, count, playing in (line.split() for line in mdbg.send("films").splitlines())]
def plays(seconds=1.0):
    """How many pictures came in that time."""
    if not films(): return 0
    before = films()[0][1]; time.sleep(seconds); now = films(); return now[0][1] - before if now else 0
check("nothing plays behind a still picture", films() == [], films())
film = "/tmp/shell/photos/Colors.mp4"
subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "color=red:size=640x400:rate=60:duration=2,format=rgb24,hue=H=PI*t", "-pix_fmt", "yuv420p", film], check=True)
write(picture=film, photos=[film]); check("a film plays", wait(lambda: films() and films()[0][1] > 10, 15), films())
count = plays(2); check("with about thirty pictures each second", 40 <= count <= 66, count)
check("and starts again at its end", plays(3) > 50)
a = at(*SPOTS, (WIDTH * .5, HEIGHT * .2)); time.sleep(0.5); b = at(*SPOTS, (WIDTH * .5, HEIGHT * .2)); check("and is seen to move", a != b, (a, b))
check("it is in the window", wait(lambda: node("Colors", "radio button"))); time.sleep(1); shot("10-film")
LOOKS = "/tmp/shell/config/larkspur/appearance.json"; before = open(LOOKS).read() if os.path.exists(LOOKS) else "{}"
def look(**more):
    with open(LOOKS + ".new", "w") as f: json.dump({**json.loads(before), **more}, f)
    os.rename(LOOKS + ".new", LOOKS); time.sleep(0.6)
look(reduceMotion=True); check("it stands still while motion is reduced", plays() == 0, films()); look(); check("and goes on after", plays() > 10, films())
power = os.environ.get("LARKSPUR_POWER", "/tmp/shell/power"); os.makedirs(power + "/BAT0", exist_ok=True)
def battery(state):
    for name, text in (("type", "Battery"), ("status", state)): open(f"{power}/BAT0/{name}", "w").write(text + "\n")
    mdbg.send("power"); time.sleep(0.6)
battery("Discharging"); check("it rests on battery", plays() == 0, films())
write(picture=film, photos=[film], pausesOnBattery=False); time.sleep(1); check("unless told not to", plays() > 10, films())
battery("Charging"); write(picture=film, photos=[film]); time.sleep(1); check("and plays while charging", plays() > 10, films())
write(picture="/tmp/shell/photos/broken.mp4"); open("/tmp/shell/photos/broken.mp4", "wb").write(os.urandom(9000)); write(picture="/tmp/shell/photos/broken.mp4", color="#2f7f87"); time.sleep(3); settle()
check("a damaged one gives way to ours", distance(at(*SPOTS), usual) <= 3 and films() == [], (at(*SPOTS), usual, films()))
write(picture="Meadow"); check("ours play too", wait(lambda: films() and films()[0][1] > 10, 20), films()); time.sleep(1); shot("11-meadow")
write(picture="Larkspur"); check("a still one ends it", wait(lambda: films() == [], 10), films()); time.sleep(1)
check("and its process", wait(lambda: subprocess.run(["pgrep", "-x", "ffmpeg"], capture_output=True).returncode == 1, 5))

# --- Both at once, and after the graphics were lost
write(picture="Silk"); time.sleep(0.02); write(picture="Aurora"); time.sleep(2.5); settle(); aurora = at(*SPOTS)
write(picture="Silk"); time.sleep(2); settle(); write(picture="Aurora"); time.sleep(2); settle()
check("the last of several wins", distance(at(*SPOTS), aurora) <= 2, (at(*SPOTS), aurora))
mdbg.send("reset"); finish()
