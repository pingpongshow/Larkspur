#!/usr/bin/env python3
"""Preview with documents and pictures. Expects SHELL_BAR=1 PREVIEW_HOME=1 ARGS=Documents/Guide.pdf."""
import io
from PIL import Image
from app_rig import *
HOME = "/tmp/preview-home"; D, P = HOME + "/Documents/", HOME + "/Pictures/"
app = App("Preview", "Preview", HOME); has, nodes, title, titles = app.has, app.nodes, app.title, app.titles
@steady
def page(n): return next(x for x in everything(app.front()) if x.get_name() == f"Page {n}" and role(x) in TEXT)
def see(n): return any(x.get_name() == f"Page {n}" and role(x) in TEXT for x in everything(app.front()))
def where(): return next((n.get_name()[5:] for n in everything(app.front()) if n.get_name().startswith("Page ") and " of " in n.get_name()), None)
def at(n, x, y, size=(595, 842)):
    """A place on a page in points of the paper, on the screen."""
    r = app.place(page(n)); return r[0] + x / size[0] * r[2], r[1] + y / size[1] * r[3]
def rows(): return [(n.get_name(), n.get_state_set().contains(Atspi.StateType.SELECTED)) for n in everything(app.front()) if role(n) in ("list item", "list box option")]
def chosen(): return [name for name, on in rows() if on]
def disk(path): return subprocess.run(["pdftotext", "-layout", *path, "-"], capture_output=True, text=True).stdout
def pdf(path, password=""):
    """The pages of a document on the disk: their first words, how they are turned, and their marks."""
    p = subprocess.Popen(["/opt/larkspur/bin/larkspur-pages", path], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    def ask(*words): p.stdin.write(("\t".join(map(str, words)) + "\n").encode()); p.stdin.flush(); word, n = p.stdout.readline().split(); data = p.stdout.read(int(n)); return json.loads(data) if word == b"ok" else None
    info = ask("open", password)
    if not info: return None
    out = [(ask("text", i)["text"].split("\n")[0], round(q["width"]), [(m["kind"], m["color"]) for m in ask("marks", i)]) for i, q in enumerate(info["pages"])]; p.stdin.close(); p.wait(); return out
def picture():
    """Size of the picture in front, in its pixels."""
    n = next(n for n in everything(app.front()) if role(n) in ("image", "icon") and "pixels" in (n.get_description() or "") + value(n)); return value(n) or n.get_description()
def value(n):
    try: return Atspi.Text.get_text(n.get_text_iface(), 0, -1)
    except Exception: return ""
def grab(): return subprocess.run(["true"]) and Image.open(shot_now()).convert("RGB")
def shot_now(): shot("now"); return f"{OUT}/now.png"
def color(x, y): return grab().getpixel((int(x * SCALE), int(y * SCALE)))
SCALE = None

# --- A document
check("it opens", wait(lambda: title() == "Guide.pdf", 10), titles()); wait(lambda: see(1)); settle(); pump(0.6); shot("01-document"); SCALE = Image.open(f"{OUT}/01-document.png").width / WIDTH
check("where one is", where() == "1 of 12", where()); check("pages at the side", rows()[0] == ("1", True) and len(rows()) >= 3, rows())
check("its text can be read", wait(lambda: "Chapter 1" in Atspi.Text.get_text(page(1).get_text_iface(), 0, 30)), value(page(1))[:60])
key(CMD, ALT, e.KEY_DOWN); check("the next page", wait(lambda: where() == "2 of 12" and chosen() == ["2"]), (where(), chosen())); key(CMD, ALT, e.KEY_G); wait(lambda: has("Go", BUTTON)); settle(); type_text("9"); key(e.KEY_ENTER); check("to a page", wait(lambda: where() == "9 of 12" and chosen() == ["9"]), (where(), chosen())); settle(); pump(0.4); shot("02-page-9")
key(CMD, ALT, e.KEY_G); wait(lambda: has("Go", BUTTON)); settle(); type_text("1"); key(e.KEY_ENTER); wait(lambda: where() == "1 of 12"); settle()
click(*at(1, 100, 323)); check("a link leads on", wait(lambda: where() == "5 of 12"), (where(), at(1, 100, 323) if see(1) else None)); settle()
# --- Text
key(CMD, ALT, e.KEY_G); wait(lambda: has("Go", BUTTON)); settle(); type_text("2"); key(e.KEY_ENTER); wait(lambda: where() == "2 of 12"); settle(); pump(0.3)
click(*at(2, 80, 157), times=2); pump(0.2); key(CMD, e.KEY_C); check("a word", wait(lambda: copied(app) == b"Larkspurs"), copied(app)); click(*at(2, 80, 157), times=3); pump(0.2); key(CMD, e.KEY_C); check("a line", wait(lambda: copied(app).startswith(b"Larkspurs are tall") and copied(app).count(b"\n") == 0), copied(app))
drag(at(2, 66, 157), at(2, 300, 175)); pump(0.2); settle(); shot("03-selected"); key(CMD, e.KEY_C); check("over lines", wait(lambda: copied(app).startswith(b"Larkspurs are") and copied(app).count(b"\n") == 1), copied(app))
app.press("Highlight"); check("changed", wait(lambda: app.front() and not pump(0.4))); click(*at(2, 500, 60)); settle(); shot("04-highlight"); here = color(*at(2, 98, 159.5)); check("it is yellow", here[2] < 170 and here[0] > 180 or any(c[2] < 170 and c[0] > 200 for c in [color(*at(2, 66 + k, 152)) for k in range(0, 40, 8)]), here)
key(CMD, e.KEY_S); check("saved", wait(lambda: pdf(D + "Guide.pdf")[1][2] == [("highlight", "ffd54a")]), pdf(D + "Guide.pdf")[1]); check("with all its pages", len(pdf(D + "Guide.pdf")) == 12)
key(CMD, e.KEY_Z); pump(0.5); key(CMD, e.KEY_S); check("undone and saved", wait(lambda: pdf(D + "Guide.pdf")[1][2] == []), pdf(D + "Guide.pdf")[1]); key(CMD, SHIFT, e.KEY_Z); pump(0.4)
move(*at(2, 90, 157)); right_click(); shot("05-menu"); app.pick("Remove Mark"); pump(0.4); key(CMD, e.KEY_S); check("removed with the menu", wait(lambda: pdf(D + "Guide.pdf")[1][2] == []), pdf(D + "Guide.pdf")[1])
# --- Finding
key(CMD, e.KEY_F); type_text("stake"); check("found on every page", wait(lambda: len([r for r in rows() if "stake" in r[0]]) >= 10, 8), rows()); settle(); pump(0.6); shot("06-found"); check("the first one after here", where() == "2 of 12", where()); key(e.KEY_ENTER); check("Return goes on", wait(lambda: where() == "3 of 12"), where()); key(CMD, SHIFT, e.KEY_G); check("and back", wait(lambda: where() == "2 of 12"), where())
key(CMD, e.KEY_A); type_text("chapter 11"); check("one place", wait(lambda: where() == "11 of 12" and len(rows()) == 1), (where(), rows())); key(CMD, e.KEY_A); type_text("not there"); check("nothing", wait(lambda: has("Nothing was found.") or not rows()), rows()); pump(0.4); shot("07-nothing"); key(e.KEY_ESC); key(e.KEY_ESC); check("the pages come back", wait(lambda: len(rows()) >= 3), rows())
# --- Contents, and how the pages lie
key(CMD, ALT, e.KEY_3); check("contents", wait(lambda: rows() and rows()[0][0] == "Chapter 1" and rows()[1][0] == "Sowing and Planting"), rows()); settle(); shot("08-contents"); next(n for n in everything(app.front()) if n.get_name() == "Chapter 7").do_action(0); check("a chapter", wait(lambda: where() == "7 of 12"), where()); key(CMD, ALT, e.KEY_2); wait(lambda: rows()[0][0].isdigit())
key(CMD, e.KEY_3); settle(); pump(0.6); shot("09-two-pages"); check("two pages side by side", see(7) and see(8) and app.place(page(7))[1] == app.place(page(8))[1], where()); key(CMD, e.KEY_2); settle(); pump(0.5); check("one page", sum(see(i) for i in range(1, 13)) == 1); key(CMD, e.KEY_9); settle(); pump(0.4); shot("10-one-page"); key(e.KEY_RIGHT); check("an arrow turns the page", wait(lambda: where() == "8 of 12"), where()); key(CMD, e.KEY_1); settle()
width = app.place(page(8))[2]; key(CMD, e.KEY_EQUAL); settle(); pump(0.3); check("larger", app.place(page(8))[2] > width * 1.01, (width, app.place(page(8))[2])); [key(CMD, e.KEY_EQUAL) for _ in range(6)]; settle(); pump(0.8); shot("11-large"); key(CMD, e.KEY_0); settle(); pump(0.3); check("as large as paper", near(app.place(page(8))[2:3], (595 * 96 / 72,), 1.5) if see(8) else False, app.place(page(8)) if see(8) else where())
# --- Pages
key(CMD, ALT, e.KEY_G); wait(lambda: has("Go", BUTTON)); settle(); type_text("1"); key(e.KEY_ENTER); wait(lambda: where() == "1 of 12"); settle(); row = lambda name: next(n for n in everything(app.front()) if n.get_name() == name and role(n) in ("list item", "list box option"))
mid = lambda n: (lambda r: (r[0] + r[2] / 2, r[1] + r[3] / 2))(app.place(n)); click(*mid(row("2"))); wait(lambda: chosen() == ["2"]); settle(); key(e.KEY_BACKSPACE); check("a page is deleted", wait(lambda: where().endswith("of 11")), where()); key(CMD, e.KEY_Z); check("and comes back", wait(lambda: where().endswith("of 12")), where())
settle(); a, b = mid(row("1")), mid(row("3")); drag(a, (b[0], b[1] + 20)); pump(0.3); key(CMD, e.KEY_R); settle(); pump(0.8); shot("12-arranged"); key(CMD, e.KEY_S); check("moved, turned and saved", wait(lambda: [q[:2] for q in pdf(D + "Guide.pdf")[:4]] == [("Chapter 2", 595), ("Chapter 3", 595), ("Chapter 1", 842), ("Chapter 4", 595)], 8), pdf(D + "Guide.pdf")[:4])
check("nothing to save any more", "edited" not in " ".join(app.said()).lower())
# --- Info, printing, a page as a picture
key(CMD, e.KEY_I); check("info", wait(lambda: has("The Larkspur Guide") and has("A. Gardener"))); settle(); shot("13-info"); key(CMD, e.KEY_W); wait(lambda: title() == "Guide.pdf"); key(CMD, e.KEY_P); check("printing", wait(lambda: has("Print “Guide.pdf”"))); pump(1.6); settle(); shot("14-print"); app.press("Cancel")
# --- Other files
first = app.launch(D + "Protected.pdf"); check("it wants the password", wait(lambda: has("“Protected.pdf” is protected."), 8), titles()); settle(); type_text("rose"); key(e.KEY_ENTER); check("a wrong one", wait(lambda: has("This is not the right password."))); settle(); shot("15-password"); key(CMD, e.KEY_A); type_text("tulip"); key(e.KEY_ENTER); check("the right one", wait(lambda: title() == "Protected.pdf"), titles()); wait(lambda: see(1)); key(CMD, e.KEY_L); pump(0.3); key(CMD, e.KEY_S); check("saved with its password", wait(lambda: pdf(D + "Protected.pdf") is None and pdf(D + "Protected.pdf", "tulip") and pdf(D + "Protected.pdf", "tulip")[0][1] == 842), pdf(D + "Protected.pdf", "tulip")); key(CMD, e.KEY_W); wait(lambda: "Protected.pdf" not in titles())
app.launch(D + "Broken.pdf"); check("it says if one is damaged", wait(lambda: has("“Broken.pdf” can’t be opened."))); app.press("OK"); app.launch(P + "Not a picture.png"); check("or no picture", wait(lambda: has("“Not a picture.png” can’t be opened."))); settle(); shot("16-damaged"); app.press("OK")
os.replace(D + "Protected.pdf", D + "Guide.pdf.new") if False else None
# --- Pictures
app.launch(P + "Photo.jpg", P + "Scene.png", P + "Huge.jpg", P + "Moving.gif", P + "Drawing.svg"); check("pictures in one window", wait(lambda: title() == "Photo.jpg" and [r[0] for r in rows()][:4] == ["Photo.jpg", "Scene.png", "Huge.jpg", "Moving.gif"], 10), (titles(), rows())); settle(); pump(0.5); shot("17-pictures")
def corners():
    """What is in the corners of the picture as it is shown, from the top left."""
    n = next(n for n in everything(app.front()) if n.get_name() == title() and role(n) in ("image", "icon")); x, y, w, h = app.place(n); im = grab(); names = {"red": (230, 30, 30), "green": (30, 200, 60), "blue": (40, 70, 230), "yellow": (240, 220, 30)}
    def name(px, py): c = im.getpixel((int(px * SCALE), int(py * SCALE))); return min(names, key=lambda k: sum(abs(a - b) for a, b in zip(names[k], c)))
    return [name(x + 5, y + 5), name(x + w - 6, y + 5), name(x + w - 6, y + h - 6), name(x + 5, y + h - 6)]
check("the camera's side is up", corners() == ["yellow", "red", "green", "blue"], corners()); before = Image.open(P + "Photo.jpg"); scan = before.tobytes(); key(CMD, e.KEY_L); settle(); pump(0.3); check("turned left", corners() == ["red", "green", "blue", "yellow"], corners()); key(CMD, e.KEY_S); check("saved without a loss", wait(lambda: Image.open(P + "Photo.jpg").getexif().get(0x112) == 1) and Image.open(P + "Photo.jpg").tobytes() == scan and Image.open(P + "Photo.jpg").getexif().get(0x110) == "Larkspur Cam 3", Image.open(P + "Photo.jpg").getexif().get(0x112))
key(CMD, e.KEY_I); check("what the camera wrote", wait(lambda: has("1/250 s, ƒ/2.8, ISO 200, 35 mm")), app.said()[-30:]); settle(); shot("18-photo-info"); key(CMD, e.KEY_W); wait(lambda: title() == "Photo.jpg")
key(e.KEY_RIGHT); check("the next picture", wait(lambda: title() == "Scene.png" and chosen() == ["Scene.png"]), (title(), chosen())); settle()
box = lambda: app.place(next(n for n in everything(app.front()) if n.get_name() == title() and role(n) in ("image", "icon"))); spot = lambda fx, fy: (box()[0] + fx * box()[2], box()[1] + fy * box()[3])
drag(spot(.25, .25), spot(.75, .75)); pump(0.2); shot("19-selected"); key(CMD, e.KEY_K); settle(); pump(0.3); key(CMD, e.KEY_S); size = lambda f: Image.open(P + f).size; check("cropped", wait(lambda: near(size("Scene.png"), (400, 300), 4)), size("Scene.png")); key(CMD, e.KEY_Z); pump(0.3); key(CMD, e.KEY_S); check("undone", wait(lambda: size("Scene.png") == (800, 600)), size("Scene.png")); check("and as it was", corners() == ["red", "green", "blue", "yellow"], corners())
# --- Drawing on it
key(CMD, SHIFT, e.KEY_A); check("the bar for drawing", wait(lambda: has("Arrow", BUTTON))); settle(); app.press("Arrow"); drag(spot(.2, .8), spot(.5, .3)); app.press("Rectangle"); drag(spot(.55, .15), spot(.8, .45)); app.press("Oval"); drag(spot(.1, .1), spot(.3, .35)); app.press("Draw"); drag(spot(.6, .8), spot(.9, .7)); app.press("Text"); click(*spot(.35, .6)); pump(0.3); type_text("hello there"); key(e.KEY_ENTER); pump(0.3); app.press("Select"); settle(); shot("20-drawn")
bx, by = spot(.55, .3); click(bx, by); pump(0.2); drag((bx, by), (bx + 30, by + 20)); pump(0.3); settle(); shot("21-moved"); key(CMD, e.KEY_S); red = lambda: sum(1 for c in Image.open(P + "Scene.png").convert("RGB").getdata() if c[0] > 240 and 40 < c[1] < 75 and 30 < c[2] < 65); check("drawn into the file", wait(lambda: red() > 4000), red()); n = red(); key(CMD, e.KEY_Z); pump(0.4); click(*spot(.2, .8)); pump(0.2); key(e.KEY_BACKSPACE); pump(0.3); key(CMD, e.KEY_S); check("the arrow is deleted", wait(lambda: 1000 < red() < n - 1000), (n, red()))
key(CMD, e.KEY_A); key(CMD, e.KEY_C); check("copied as a picture", wait(lambda: Image.open(io.BytesIO(copied(app, "image/png"))).size == (800, 600), 8)); key(CMD, SHIFT, e.KEY_A); pump(0.3)
# --- Size, and another format
menu = lambda *path: (key(CTRL, e.KEY_F2), pump(0.3))
key(e.KEY_ESC); move(*spot(.5, .5)); key(CMD, SHIFT, e.KEY_S); check("the dialog comes", wait(lambda: app.in_dialog("Name"), 10)); settle(); pump(0.6); shot("22-export"); key(CMD, e.KEY_A); type_text("other.jpg"); key(e.KEY_ENTER); check("exported as JPEG", wait(lambda: Image.open(P + "other.jpg").format == "JPEG" and size("other.jpg") == (800, 600), 8), os.listdir(P))
# --- A large one, a moving one, a drawing
key(CMD, ALT, e.KEY_DOWN); check("a large one", wait(lambda: title() == "Huge.jpg"), title()); settle(); pump(0.4); key(CMD, e.KEY_0); check("all its pixels", wait(lambda: box()[2] * SCALE == 9000, 6), box()); pump(1.5); settle(); shot("23-all-pixels"); t0 = time.time(); key(CMD, e.KEY_9); key(CMD, e.KEY_R); check("turned quickly", wait(lambda: box()[3] > box()[2], 8) and time.time() - t0 < 5, (box(), time.time() - t0)); print(f"      54 megapixels turned in {time.time() - t0:.2f} s"); settle(); key(CMD, e.KEY_Z); pump(0.4)
key(CMD, ALT, e.KEY_DOWN); wait(lambda: title() == "Moving.gif"); settle(1); seen = set()
for _ in range(14): seen.add(tuple(c // 64 for c in color(*spot(.3, .3)))); pump(0.11)
shot("23b-moving"); check("it moves", len(seen) >= 3, (seen, box(), app.frames())); key(CMD, ALT, e.KEY_DOWN); wait(lambda: title() == "Drawing.svg"); [key(CMD, e.KEY_EQUAL) for _ in range(5)]; settle(); pump(0.6); shot("24-drawing")
# --- Another app changes a file
scene = Image.new("RGB", (640, 480), (10, 200, 120)); scene.save(P + "Scene.tmp.png"); key(CMD, ALT, e.KEY_UP); key(CMD, ALT, e.KEY_UP); key(CMD, ALT, e.KEY_UP); wait(lambda: title() == "Scene.png"); os.replace(P + "Scene.tmp.png", P + "Scene.png"); check("shown at once", wait(lambda: near(color(*spot(.3, .3)), (10, 200, 120), 6), 6), color(*spot(.3, .3)))
# --- Closing
key(CMD, e.KEY_R); pump(0.4); key(CMD, e.KEY_W); check("closing asks", wait(lambda: has("Don’t Save", BUTTON)), app.said()[:20]); settle(); shot("25-close"); app.press("Don’t Save"); check("closed", wait(lambda: titles() == ["Guide.pdf"]), titles()); check("nothing was saved", size("Scene.png") == (640, 480))
key(CMD, e.KEY_Q); check("it ends", wait(lambda: not app.frames())); pump(0.5); check("as it should", "ended: 0" in open(LOG).read(), open(LOG).read()[-400:]); app.launch(D + "Guide.pdf"); check("at the same page again", wait(lambda: title() == "Guide.pdf") and wait(lambda: where() != "1 of 12"), where()); key(CMD, e.KEY_Q); wait(lambda: not app.frames())
check("nothing crashed", not app.crashed(), app.crashed()); finish()
