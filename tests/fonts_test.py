#!/usr/bin/env python3
"""The app Fonts: all of them, one of them, its characters, turning off, adding and removing. SHELL_BAR=1."""
from app_rig import *
app = App("Fonts", "Fonts", "/tmp/fonts-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home + "/new")
# A font that is not there yet: one of the system under another name.
def renamed(source, name, to):
    b = open(source, "rb").read()
    for coding in ("utf-16-be", "ascii"): b = b.replace("C059".encode(coding), name.encode(coding))
    open(to, "wb").write(b)
OLD = "/usr/share/fonts/opentype/urw-base35/C059-"; NEW = app.home + "/new/Lark-Roman.otf"; renamed(OLD + "Roman.otf", "Lark", NEW); open(app.home + "/new/broken.ttf", "w").write("no font")
OWN, RULES = app.home + "/.local/share/fonts", app.home + "/.config/fontconfig/conf.d/60-larkspur-off.conf"
def listed(name): return bool(subprocess.run(["fc-list", name], env=app.env, capture_output=True, text=True).stdout.strip())
def says(part): return any(part in t for t in steady(app.said)())
def sees(name, part, time=6): check(name, wait(lambda: says(part), time), [t[:50] for t in steady(app.said)()][:50])

app.launch(); check("it shows all fonts", wait(lambda: app.has("JetBrains Mono", BUTTON), 15), app.said()[:40]); settle(); pump(0.5); shot("1-all")
for group in ("Arabic", "Chinese", "Devanagari"): x, y, w, h = app.place(app.nodes(group)[0]); click(x + 20, y + h / 2); settle(); pump(0.4); shot("1-" + group)
x, y, w, h = app.place(app.nodes("All Fonts")[0]); click(x + 20, y + h / 2); settle()
key(CMD, e.KEY_F); type_text("c059"); settle(); check("it finds one", wait(lambda: app.has("C059", BUTTON) and not app.has("Inter", BUTTON)), app.said()); app.press("C059"); sees("its styles", "Bold Italic: The quick brown fox"); settle(); pump(0.4); shot("2-samples")
sample = app.nodes("Sample", TEXT)[0]; x, y, w, h = app.place(sample); click(x + 30, y + h / 2); type_text("hamburg"); sees("another sample", "Roman: hamburg"); settle(); shot("3-own-sample")
app.press("Characters", ("radio button", "page tab", "toggle button", "button")); sees("all its characters", "Characters"); settle(); pump(0.3); click(x + 200, y + 160); settle(); pump(0.3); shot("4-characters"); app.press("Information", ("radio button", "page tab", "toggle button", "button")); sees("who made it", "PostScript name"); settle(); shot("5-facts")
app.press("Turn Off"); check("it is off for all programs", wait(lambda: os.path.exists(RULES) and not listed("C059")), os.path.exists(RULES)); check("but still shown", wait(lambda: app.has("Turn On", BUTTON)), app.said()); app.press("Turn On"); check("and on again", wait(lambda: listed("C059")))
app.launch(NEW); check("a file opens in a window of its own", wait(lambda: app.has("Install", BUTTON), 10), app.titles()); settle(); pump(0.5); shot("6-file"); app.press("Install"); check("it is added", wait(lambda: listed("Lark") and os.listdir(OWN) == ["Lark-Roman.otf"], 8), os.listdir(OWN)); check("and shown", wait(lambda: app.title() == "Lark", 8), app.titles()); settle(); pump(0.5); shot("7-added")
app.launch(NEW); check("not twice", wait(lambda: app.has("Installed", BUTTON), 10), app.said()); key(CMD, e.KEY_W); pump(0.4)
app.launch(app.home + "/new/broken.ttf"); sees("a damaged one is refused", "can’t be opened", 10); settle(); shot("8-broken"); app.press("OK")
app.press("Remove…"); check("it asks first", wait(lambda: app.has("Remove", BUTTON))); settle(); shot("9-remove"); app.press("Remove"); check("it goes to the Trash", wait(lambda: not listed("Lark") and os.path.exists(app.home + "/.local/share/Trash/files/Lark-Roman.otf"), 8), os.listdir(OWN))
# --- Collections of one's own, as on the Mac
SET = app.home + "/.config/larkspur/fonts.json"
def collections(): return json.load(open(SET)).get("collections", []) if os.path.exists(SET) else []
def row(name): x, y, w, h = app.place(app.nodes(name)[0]); return x + 20, y + h / 2
key(e.KEY_ESC); key(CMD, e.KEY_N); check("New Collection asks for a name", wait(lambda: app.has("Create", BUTTON))); settle(); type_text("Serif Faces"); key(e.KEY_ENTER)
check("it is made", wait(lambda: [c["name"] for c in collections()] == ["Serif Faces"]), collections()); check("and chosen, empty", wait(lambda: says("Add to Collection in the menu of a font")), app.said()[:30]); settle(); shot("10-new-collection")
click(*row("All Fonts")); check("all fonts again", wait(lambda: app.has("C059", BUTTON)), app.said()[:30]); x, y, w, h = app.place(app.nodes("C059", BUTTON)[0]); move(x + w / 2, y + h / 2); right_click(); app.pick("Add to Collection", "Serif Faces")
check("a font goes in", wait(lambda: collections() and collections()[0]["families"] == ["C059"]), collections())
click(*row("Serif Faces")); check("the collection shows it", wait(lambda: app.has("C059", BUTTON) and not says("Add to Collection in the menu")), app.said()[:30]); settle(); pump(0.4); shot("11-collection")
x, y, w, h = app.place(app.nodes("C059", BUTTON)[0]); move(x + w / 2, y + h / 2); right_click(); app.pick("Remove from Collection"); check("and out again", wait(lambda: collections()[0]["families"] == []), collections())
move(*row("Serif Faces")); right_click(); app.pick("Delete Collection"); check("Delete Collection takes it away", wait(lambda: collections() == [] and not app.nodes("Serif Faces")), collections())
check("nothing crashed", not app.crashed(), app.crashed()); finish()
