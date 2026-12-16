#!/usr/bin/env python3
"""Stacks on the desktop: files gathered into piles that open in place.
Expects SHELL_BAR=1 DESKTOP=1 and an app with a window."""
import json, shutil
from PIL import Image, ImageChops
from files_rig import *
DESK = HOME + "/Desktop"; LOG = "/tmp/Desktop.log"; STORE = HOME + "/.config/larkspur/desktop.json"
wheel = UInput({e.EV_KEY: [e.BTN_LEFT], e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL]}, name="larkspur-test-wheel"); time.sleep(0.8)
def settings():
    try: return json.load(open(STORE))
    except (OSError, ValueError): return {}
def floor(): return next(n for n in everything(files()) if n.get_name() == "Desktop" and role(n) in ("list", "list box"))
def on_desk(name): return next(n for n in children(floor()) if n.get_name().split(", ")[0] == name)
@steady
def there(): return sorted(n.get_name().split(", ")[0] for n in children(floor()) if role(n) == "list item")
@steady
def kinds(): return {n.get_name().split(", ")[0]: n.get_name().split(", ")[1] for n in children(floor()) if role(n) == "list item"}
@steady
def at(name, dy=0.3):
    n = on_desk(name); n.clear_cache_single(); r = n.get_extents(Atspi.CoordType.WINDOW); return r.x + r.width / 2, r.y + r.height * dy
def front(): return mdbg.send("shell").split("\n")[0]
def is_front(): return "Files" in front()
def scroll_over(p, clicks):
    move(*p); time.sleep(0.1)
    for _ in range(abs(clicks)): wheel.write(e.EV_REL, e.REL_WHEEL, -1 if clicks > 0 else 1); wheel.syn(); time.sleep(0.05)
    time.sleep(0.3)
def picture(p, name):
    shot(name); x, y = p; s = SCALE
    return Image.open(f"{OUT}/{name}.png").convert("RGB").crop((int((x - 40) * s), int((y - 40) * s), int((x + 40) * s), int((y + 40) * s)))

LOOSE = ["A picture of something with a long name.txt", "Photo 1.png", "Photo 2.png", "Plan.txt", "Projects", "Shopping list.txt"]
for i in (1, 2): shutil.copy(DESK + "/Photo 1.png", f"{DESK}/Screenshot {i}.png"); time.sleep(0.05)
open(DESK + "/Report.pdf", "w").write("%PDF-1.4\n")
EMPTY = (WIDTH * 0.25, HEIGHT * 0.8)
check("the files are on the desktop", wait(lambda: len(there()) == len(LOOSE) + 3, 8), there())
# The windows stay where they are when the wallpaper is clicked, as desktop_test checks that.
open(STORE + ".new", "w").write(json.dumps({**settings(), "clickShowsDesktop": False})); os.rename(STORE + ".new", STORE); time.sleep(0.5)
click(*EMPTY); check("a click on it turns to Files", wait(is_front), front())

# --- Piles
right_click(EMPTY); pick("Use Stacks")
PILES = ["Documents", "Images", "Projects", "Report.pdf", "Screenshots"]
check("files gather into piles", wait(lambda: there() == PILES), there()); settle(); shot("01-stacks")
check("which say what they are", wait(lambda: kinds().get("Images") == "Stack"), kinds())
check("and stay", wait(lambda: settings().get("usesStacks") is True), settings())
column = [at(n)[1] for n in ["Documents", "Images", "Screenshots", "Projects", "Report.pdf"]]
check("piles first, then the others, at the right", column == sorted(column) and all(at(n)[0] > WIDTH - 90 for n in PILES), column)
check("one of a kind is no pile", "Report.pdf" in there())
below = at("Screenshots")
click(*at("Images")); check("a click opens a pile in place", wait(lambda: "Photo 1.png" in there() and "Photo 2.png" in there()), there()); time.sleep(0.6); shot("02-open")
check("its files come right after it", all(at("Images")[1] < at(n)[1] < at("Screenshots")[1] for n in ("Photo 1.png", "Photo 2.png")), [at(n) for n in ("Images", "Photo 2.png", "Photo 1.png", "Screenshots")])
check("and the others move aside", at("Screenshots")[1] > below[1] + 50 or at("Screenshots")[0] < below[0] - 50, (below, at("Screenshots")))
click(*at("Photo 1.png")); key(e.KEY_SPACE); check("a file of an open pile is like any other", wait(lambda: "Photo 1.png" in titles()), titles())
time.sleep(0.5); key(e.KEY_SPACE); wait(lambda: "Photo 1.png" not in titles()); wait(is_front)
click(*at("Images")); check("another click closes it", wait(lambda: "Photo 1.png" not in there()), there())
click(*at("Documents"), 2); time.sleep(1)
check("a double click opens it once, not its files", "Plan.txt" in there() and not any("Plan.txt" in t for t in titles()), (there(), titles()))
click(*at("Documents")); wait(lambda: "Plan.txt" not in there())

# --- Scrolling through a closed pile shows each file on top
p = at("Documents", 0.25); before = picture(p, "03-before")
scroll_over(p, 1); after = picture(p, "04-scrolled")
check("scrolling over a pile shows another file on top", ImageChops.difference(before, after).getbbox() is not None)
check("and does not open it", "Plan.txt" not in there(), there())

# --- What is done to a pile is done to its files
click(*at("Screenshots")); key(CMD, e.KEY_BACKSPACE)
check("a pile goes to the trash with all its files", wait(lambda: not on_disk(DESK + "/Screenshot 1.png") and not on_disk(DESK + "/Screenshot 2.png") and "Screenshots" not in there()), (names_in(DESK), there()))
key(CMD, e.KEY_Z); check("and comes back", wait(lambda: "Screenshots" in there()), there())
drag(at("Screenshots"), at("Projects"), 0.6)
check("dropped on a folder, its files go in", wait(lambda: on_disk(DESK + "/Projects/Screenshot 1.png") and on_disk(DESK + "/Projects/Screenshot 2.png")), names_in(DESK + "/Projects"))
key(CMD, e.KEY_Z); check("undo", wait(lambda: "Screenshots" in there()), there())
was = at("Report.pdf"); drag(was, (WIDTH * 0.3, HEIGHT * 0.5), 0.4); time.sleep(0.4)
check("icons are not moved by hand among piles", abs(at("Report.pdf")[0] - was[0]) < 4 and abs(at("Report.pdf")[1] - was[1]) < 4, at("Report.pdf"))
click(*at("Images")); wait(lambda: "Photo 1.png" in there()); right_click(at("Images")); settle(); shot("05-menu"); key(e.KEY_ESC); time.sleep(0.3)
click(*at("Images")); wait(lambda: "Photo 1.png" not in there())

# --- A new file joins its pile
shutil.copy(DESK + "/Photo 1.png", DESK + "/Screenshot 3.png")
click(*at("Screenshots")); check("a new file joins its pile", wait(lambda: "Screenshot 3.png" in there() and "Screenshot 2.png" in there()), there())
check("the newest first", at("Screenshot 3.png")[1] < at("Screenshot 2.png")[1], (at("Screenshot 3.png"), at("Screenshot 2.png")))
click(*at("Screenshots")); wait(lambda: "Screenshot 3.png" not in there())

# --- Other ways to gather them
right_click(EMPTY); pick("Group Stacks By", "Date Modified")
check("by date", wait(lambda: there() == ["Projects", "Today"]), there()); settle(); shot("06-by-date")
right_click(EMPTY); pick("Group Stacks By", "Tags")
check("by tag: one tagged file stays alone", wait(lambda: there() == ["No Tags", "Plan.txt", "Projects"]), there()); settle(); shot("07-by-tag")
right_click(EMPTY); pick("Group Stacks By", "Kind"); wait(lambda: "Screenshots" in there())

# --- Without piles again
key(CMD, CTRL, e.KEY_0)
check("the shortcut turns piles off", wait(lambda: "Images" not in there() and "Photo 1.png" in there() and "Screenshot 3.png" in there()), there())
check("and that is kept", wait(lambda: settings().get("usesStacks") is False), settings()); settle(); shot("08-loose")
right_click(EMPTY); pick("Use Stacks"); wait(lambda: "Images" in there()); right_click(EMPTY); pick("Sort By", "Name")
check("sorting by name turns piles off", wait(lambda: "Photo 1.png" in there() and settings().get("usesStacks") is False), (there(), settings()))
check("nothing went wrong", "crashed" not in open(LOG).read() and "Fatal" not in open(LOG).read(), open(LOG).read()[-600:])
finish()
