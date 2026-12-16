#!/usr/bin/env python3
"""Files on the desktop. Expects SHELL_BAR=1 DESKTOP=1 and an app with a window."""
import json
from files_rig import *
import files_rig
DESK = HOME + "/Desktop"; LOG = "/tmp/Desktop.log"; STORE = HOME + "/.config/larkspur/desktop.json"
FIRST = ["A picture of something with a long name.txt", "Photo 1.png", "Photo 2.png", "Plan.txt", "Projects", "Shopping list.txt"]
def settings():
    try: return json.load(open(STORE))
    except (OSError, ValueError): return {}
def all_items(): return [n for n in everything(files()) if role(n) == "list item"]
def floor(): return next(n for n in everything(files()) if n.get_name() == "Desktop" and role(n) in ("list", "list box"))
def on_desk(name): return next(n for n in children(floor()) if n.get_name().split(", ")[0] == name)
@steady
def there(): return sorted(n.get_name().split(", ")[0] for n in children(floor()) if role(n) == "list item")
@steady
def chosen(): return sorted(n.get_name().split(", ")[0] for n in children(floor()) if n.get_state_set().contains(Atspi.StateType.SELECTED))
@steady
def at(name, dy=0.3):
    n = on_desk(name); n.clear_cache_single(); r = n.get_extents(Atspi.CoordType.WINDOW); return r.x + r.width / 2, r.y + r.height * dy
def near(a, b, d=8): return abs(a[0] - b[0]) < d and abs(a[1] - b[1]) < d
def front(): return mdbg.send("shell").split("\n")[0]
def is_front(): return "Files" in front()
def overview(): return mdbg.send("overview").split("\n")[0]
def change(**new): open(STORE + ".new", "w").write(json.dumps({**settings(), **new})); os.rename(STORE + ".new", STORE)
def desktop_pid(): return subprocess.run(["pgrep", "-f", "Files --desktop"], capture_output=True, text=True).stdout.split()

EMPTY = (WIDTH * 0.25, HEIGHT * 0.8)
check("the files are on the desktop", wait(lambda: there() == FIRST, 8), there()); settle(); shot("01-desktop")
check("in a column at the right", at("Photo 1.png")[0] > WIDTH - 90 and at("Photo 1.png")[1] > at(FIRST[0])[1], [at(n) for n in FIRST])
check("another app is in front", not is_front(), front())

# --- The desktop as an app
click(*EMPTY); check("a click on it turns to Files", wait(is_front), front())
check("and the windows step aside", wait(lambda: overview().startswith("desktop open=true")), overview()); settle(); shot("02-aside")
click(*EMPTY); check("another click brings them back", wait(lambda: overview().startswith("none")), overview()); check("with Files still in use", is_front(), front())
a = at("Plan.txt"); drag((a[0] - 80, a[1] - 30), (a[0] + 10, a[1] + 100), 0.4); check("a frame around files does not", wait(lambda: "Plan.txt" in chosen()) and overview().startswith("none"), overview())
change(clickShowsDesktop=False); time.sleep(0.5); click(*EMPTY); time.sleep(0.6); check("nor a click, when it is turned off", overview().startswith("none"), overview()); settle(); shot("02-in-use")
click(*at("Plan.txt")); check("a click selects", wait(lambda: chosen() == ["Plan.txt"]), chosen())
key(e.KEY_UP); check("the arrow goes up", wait(lambda: chosen() == ["Photo 2.png"]), chosen()); time.sleep(1.1)
type_text("sh"); check("typing finds a file", wait(lambda: chosen() == ["Shopping list.txt"]), chosen())
key(CMD, e.KEY_A); check("all", wait(lambda: len(chosen()) == len(FIRST)), chosen()); settle(); shot("03-all")
click(*EMPTY); check("none", wait(lambda: not chosen()), chosen())
a = at("Plan.txt"); drag((a[0] - 80, a[1] - 30), (a[0] + 10, a[1] + 100), 0.4, release=False); settle(); shot("04-frame"); press(False)
check("a frame selects", wait(lambda: "Plan.txt" in chosen() and len(chosen()) <= 3), chosen()); click(*EMPTY)

# --- Places
goal = (WIDTH * 0.3, HEIGHT * 0.75); before = at("Photo 2.png"); drag(at("Photo 1.png"), goal, 0.5); check("an icon goes where it is dropped", wait(lambda: near(at("Photo 1.png"), goal, 70)), at("Photo 1.png")); settle(); shot("05-moved")
check("and the others stay", near(at("Photo 2.png"), before), at("Photo 2.png")); check("the file is still there", on_disk(DESK + "/Photo 1.png"))
check("its place is kept", wait(lambda: "Photo 1.png" in settings().get("spots", {})), settings())
click(*at("Photo 2.png")); keyboard.write(e.EV_KEY, CMD, 1); keyboard.syn(); click(*at("Plan.txt")); keyboard.write(e.EV_KEY, CMD, 0); keyboard.syn(); wait(lambda: len(chosen()) == 2)
a, b = at("Photo 2.png"), at("Plan.txt"); drag(a, (a[0] - 320, a[1]), 0.5); wait(lambda: not near(at("Photo 2.png"), a))
check("two go together", near(at("Photo 2.png"), (a[0] - 320, a[1]), 70) and near((at("Plan.txt")[0] - at("Photo 2.png")[0], at("Plan.txt")[1] - at("Photo 2.png")[1]), (b[0] - a[0], b[1] - a[1])), (at("Photo 2.png"), at("Plan.txt")))
drag(at("Shopping list.txt"), at("Projects"), 0.5); check("into a folder", wait(lambda: on_disk(DESK + "/Projects/Shopping list.txt") and "Shopping list.txt" not in there()), there())
key(CMD, e.KEY_Z); check("undo", wait(lambda: on_disk(DESK + "/Shopping list.txt") and "Shopping list.txt" in there()), there())

# --- Working with files
click(*at("Plan.txt")); key(e.KEY_ENTER); settle(); shot("06-rename"); type_text("Idea"); old = at("Plan.txt"); key(e.KEY_ENTER); check("a new name", wait(lambda: on_disk(DESK + "/Idea.txt") and "Idea.txt" in there()), there()); check("in the same place", wait(lambda: near(at("Idea.txt"), old)), (at("Idea.txt"), old))
click(*at("Photo 1.png")); key(e.KEY_SPACE); check("Quick Preview", wait(lambda: "Photo 1.png" in titles()), titles()); time.sleep(0.5); shot("07-quick-preview"); key(e.KEY_SPACE); check("closes", wait(lambda: "Photo 1.png" not in titles()), titles())
check("and the desktop has the keyboard again", wait(is_front), front()); click(*at("Photo 1.png")); key(CMD, e.KEY_BACKSPACE); check("to the trash", wait(lambda: "Photo 1.png" not in there()), there()); key(CMD, e.KEY_Z); check("and back", wait(lambda: "Photo 1.png" in there()), there()); check("where it was", near(at("Photo 1.png"), goal, 70), at("Photo 1.png"))
click(*at("Projects"), 2); check("a folder opens in a window", wait(lambda: "Projects" in titles()), titles()); settle(); shot("08-window"); key(CMD, e.KEY_W); check("which closes", wait(lambda: "Projects" not in titles()), titles())

# --- The menu of the desktop
def is_free(p): return not any(float(x) <= p[0] <= float(x) + float(w) and float(y) <= p[1] <= float(y) + float(h) for x, y, w, h, *_ in windows())
# Somewhere with no window and no file, wherever the app's window is.
spot_ = next(p for p in [(WIDTH * 0.2, HEIGHT * 0.5), (WIDTH * 0.45, HEIGHT * 0.6), (WIDTH * 0.2, HEIGHT * 0.75)] if is_free(p)); right_click(spot_); settle(); shot("09-menu"); pick("New Folder"); check("a new folder", wait(lambda: on_disk(DESK + "/untitled folder")), names_in(DESK)); time.sleep(0.5)
check("where the menu was", near(at("untitled folder"), spot_, 80), at("untitled folder")); type_text("New"); key(e.KEY_ENTER); check("named at once", wait(lambda: "New" in there()), there())
right_click(spot_ if not near(at("New"), spot_, 60) else (WIDTH * 0.45, HEIGHT * 0.8)); pick("Sort By", "Name"); check("sorted", wait(lambda: at(FIRST[0])[0] > WIDTH - 90), at(FIRST[0])); time.sleep(0.6); shot("10-sorted")
column = [at(n)[1] for n in there() if at(n)[0] > WIDTH - 90]; check("in order", column == sorted(column) and len(column) >= 4, column)
was = at("Photo 1.png"); drag(was, goal, 0.4); time.sleep(0.4); check("sorted icons stay", near(at("Photo 1.png"), was), at("Photo 1.png"))
right_click(EMPTY); pick("Sort By", "None"); check("they may be moved again", wait(lambda: settings().get("sorting") is None), settings()); time.sleep(0.5); drag(at("Photo 1.png"), goal, 0.4); check("without a grid", wait(lambda: near(at("Photo 1.png"), goal, 4)), at("Photo 1.png"))
right_click(EMPTY); pick("Clean Up By", "Name"); check("cleaned up", wait(lambda: at("Photo 1.png")[0] > WIDTH - 90), at("Photo 1.png"))

# --- Files from elsewhere
open(DESK + "/Fresh.txt", "w").write("new"); check("a new file appears", wait(lambda: "Fresh.txt" in there()), there()); places = [at(n) for n in there()]; check("in a place of its own", all(not near(a, b, 40) for i, a in enumerate(places) for b in places[:i]), places)
os.remove(DESK + "/Fresh.txt"); check("and goes", wait(lambda: "Fresh.txt" not in there()), there())
call("ShowFolders", f"['file://{DOCS}']", ""); check("a window", wait(lambda: "Documents" in titles()), titles()); wait(lambda: len(windows()) > 1); settle()
x, y, w, h = frame_at(); target = (x / 2, HEIGHT * 0.6) if x > 130 else (x + w + (WIDTH - x - w) / 2, HEIGHT * 0.6); shot("11-window")
drag(icon("Alpha.txt"), target, 0.6); check("a file comes from a window", wait(lambda: on_disk(DESK + "/Alpha.txt")), names_in(DESK)); check("and lands there", wait(lambda: near(at("Alpha.txt"), target, 80)), at("Alpha.txt")); settle(); shot("12-dropped")

# --- Other things
key(CMD, e.KEY_W); click(*EMPTY); wait(is_front); key(CMD, e.KEY_J); check("the options", wait(lambda: has("Show files on the desktop", "check box", files())), titles()); settle(); shot("13-options"); node("Show files on the desktop", "check box", files()).do_action(0); check("no files", wait(lambda: not there()), there())
node("Show files on the desktop", "check box", files()).do_action(0); check("and all again", wait(lambda: "Idea.txt" in there()), there()); key(e.KEY_ESC)
was = desktop_pid(); click(*EMPTY); wait(is_front); key(CMD, e.KEY_Q); check("it quits", wait(lambda: desktop_pid() != was), (was, desktop_pid()))
check("and is back at once", wait(lambda: "Idea.txt" in there(), 4), there()); time.sleep(0.5)
places = {n: at(n) for n in there()}; subprocess.run(["pkill", "-f", "Files --desktop"]); time.sleep(1); check("it comes back", wait(lambda: len(there()) == len(places), 10)); check("with all in place", wait(lambda: all(near(at(n), p) for n, p in places.items())), [(n, p, at(n)) for n, p in places.items()])
check("nothing went wrong", "crashed" not in open(LOG).read() and "Fatal" not in open(LOG).read(), open(LOG).read()[-600:])
finish()
