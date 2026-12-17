#!/usr/bin/env python3
"""Books: the shelf, reading EPUB books and PDF files, bookmarks, notes, finding, appearance. SHELL_BAR=1."""
import json, zipfile, io, textwrap, random
from PIL import Image, ImageDraw
from app_rig import *
app = App("Books", "Books", "/tmp/books-home"); shutil.rmtree(app.home, ignore_errors=True)
B = app.home + "/Documents/Books"; DATA = app.home + "/.local/share"; MINE = DATA + "/larkspur/books/reading.json"; os.makedirs(B + "/More")
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=app.home + "/.cache")
WORDS = "the garden was quiet and a long evening came over the hills while somebody walked slowly along the river with a lantern and thought of summers gone by under old trees where children had once built a house of branches".split()
def prose(r, n): return " ".join((lambda w: w[0].capitalize() + " " + " ".join(w[1:]) + ".")([r.choice(WORDS) for _ in range(r.randint(7, 16))]) for _ in range(n))
def cover(a, c, title):
    im = Image.new("RGB", (600, 900), a); d = ImageDraw.Draw(im)
    for k in range(9): d.ellipse((60 + k * 22, 330 + k * 30, 540 - k * 22, 810 - k * 30), outline=c, width=5)
    d.rectangle((40, 40, 560, 260), fill=c); d.text((70, 120), title, fill=a, font_size=52); f = io.BytesIO(); im.save(f, "PNG"); return f.getvalue()
def epub(path, title, author, chapters, art=None, extra=()):
    r = random.Random(title); z = zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED); z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", '<container><rootfiles><rootfile full-path="OPS/b.opf"/></rootfiles></container>'); items, spine, toc = "", "", ""
    for k, name in enumerate(chapters):
        body = f'<h1>{name}</h1><p class="first"><span class="cap">{"AOTI"[k % 4]}</span>{prose(r, 5)}</p>' + "".join(f"<p>{prose(r, 5)}</p>" for _ in range(6))
        if k == 0: body += '<figure><img src="../art/map.png" alt="A map of the valley"/><figcaption>The valley and its river</figcaption></figure><p>See <a href="c2.xhtml#deep">the deep part</a> or <a href="https://example.org/more">more on the net</a>.</p>'
        if k == 1: body += "".join(f"<p>{prose(r, 5)}</p>" for _ in range(25)) + '<h2 id="deep">The deep part</h2><p>Here the xylophone is hidden.</p><table><tr><th>Moon</th><th>Tide</th></tr><tr><td>Full</td><td>High</td></tr></table>'
        z.writestr(f"OPS/t/c{k + 1}.xhtml", f'<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>x</title><link rel="stylesheet" type="text/css" href="../s.css"/></head><body>{body}</body></html>')
        items += f'<item id="c{k}" href="t/c{k + 1}.xhtml" media-type="application/xhtml+xml"/>'; spine += f'<itemref idref="c{k}"/>'; toc += f'<li><a href="t/c{k + 1}.xhtml">{name}</a>' + ('<ol><li><a href="t/c2.xhtml#deep">The deep part</a></li></ol>' if k == 1 else "") + "</li>"
    z.writestr("OPS/s.css", "h1{text-align:center;margin:2em 0 1.4em} p{margin:0;text-indent:1.4em} p.first{text-indent:0} .cap{float:left;font-size:3.1em;line-height:.9;margin:0 .08em 0 0;font-weight:bold} figcaption{font-size:.8em;font-style:italic;text-align:center} figure{text-align:center}")
    z.writestr("OPS/art/map.png", cover("#7fb2c9", "#f4efe2", "Map")); z.writestr("OPS/nav.xhtml", f'<html><body><nav epub:type="toc"><ol>{toc}</ol></nav></body></html>')
    if art: z.writestr("OPS/cover.png", art); items += '<item id="cov" href="cover.png" media-type="image/png" properties="cover-image"/>'
    for n, d in extra: z.writestr(n, d)
    z.writestr("OPS/b.opf", f'<package xmlns:dc="x"><metadata><dc:title>{title}</dc:title><dc:creator>{author}</dc:creator><dc:language>en</dc:language></metadata><manifest><item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>{items}</manifest><spine>{spine}</spine></package>'); z.close()
CH = ["The Lantern", "Under the Trees", "A House of Branches", "Home"]
epub(B + "/lantern.epub", "The Lantern by the River", "Ada Larch", CH, cover("#27405e", "#f2c36b", "Lantern")); epub(B + "/More/winter.epub", "A Winter Garden", "Ben Pine", CH[:2], cover("#e9eef2", "#8a3b4a", "Winter")); epub(B + "/plain.epub", "Letters without a Cover", "Cleo Birch", CH[:1])
epub(B + "/locked.epub", "Locked Away", "The Shop", CH[:1], extra=[("META-INF/encryption.xml", '<encryption><EncryptedData><CipherData><CipherReference URI="OPS/t/c1.xhtml"/></CipherData></EncryptedData></encryption>')])
import cairo
def pdf(path, title, pages):
    s = cairo.PDFSurface(path, 420, 595); s.set_metadata(cairo.PDF_METADATA_TITLE, title); s.set_metadata(cairo.PDF_METADATA_AUTHOR, "Dora Elm"); c = cairo.Context(s)
    for k in range(pages):
        c.add_outline if False else None; s.add_outline(cairo.PDF_OUTLINE_ROOT, f"Part {k + 1}", f"page={k + 1}", cairo.PDFOutlineFlags.OPEN) if k % 2 == 0 else None
        c.set_source_rgb(*((0.16, 0.3, 0.42) if k == 0 else (1, 1, 1))); c.paint(); c.set_source_rgb(*((1, 1, 1) if k == 0 else (0.1, 0.1, 0.1))); c.select_font_face("Noto Serif"); c.set_font_size(26); c.move_to(50, 90); c.show_text(title if k == 0 else f"Part {k + 1}"); c.set_font_size(11)
        for i, l in enumerate(textwrap.wrap(prose(random.Random(k), 18) + (" The zebra waits." if k == 5 else ""), 60)): (c.move_to(50, 130 + i * 16), c.show_text(l)) if k else None
        c.show_page()
    s.finish()
pdf(B + "/manual.pdf", "Field Manual", 9)
def tiles(): return [n.get_name() for n in steady(app.nodes)(None, ("list item",)) if n.get_parent() and n.get_name() in ALL]
ALL = {"The Lantern by the River", "A Winter Garden", "Letters without a Cover", "Locked Away", "Field Manual"}
def tile(t): return app.nodes(t, ("list item",))[0]
def at(n): x, y, w, h = app.place(n); return x + w / 2, y + h / 2
def labels(): return [(n, n.get_text_iface() and Atspi.Text.get_text(n, 0, -1) or n.get_name() or '') for n in app.nodes(None, ('label', 'static'))]
def picture(name): settle(); pump(0.7); shot(name)
def mine(f="lantern.epub"): pump(0.8); return json.load(open(MINE))["readings"][f"{B}/{f}"]
def row(part): return [n for n in steady(app.nodes)() if part in (n.get_name() or "") and role(n) in ("list item", "radio button", "button", "tree item", "page tab")][0]
def pages(): return [v for n in app.nodes("Pages") for v in [n.get_description() or ""] + [s for s in app.said()] if " of " in v][:1]
def area(): return app.place(app.nodes("Pages")[0])

app.launch(); check("the window opens at Home", wait(lambda: app.titles() == ["Home"], 12), app.titles())
check("Home shows what came lately", wait(lambda: app.nodes("Recently Added", ("list", "list box")) and app.nodes("Field Manual", BUTTON), 15), app.said()); check("and the reading goals", app.nodes("Reading Goals", ("group", "panel")), app.said()); pump(1.5); picture("home")
row("All").do_action(0); check("all books are found", wait(lambda: app.titles() == ["All"] and set(tiles()) == ALL, 15), (tiles(), app.said())); pump(1.5); picture("shelf")
# Want to Read, and the list.
click(*at(tile("A Winter Garden"))); right_click(); pump(0.4); app.pick("Add to Want to Read"); check("a book one wants to read", wait(lambda: mine("More/winter.epub")["wantsToRead"]), app.said())
row("Want to Read").do_action(0); check("stands there", wait(lambda: tiles() == ["A Winter Garden"]), tiles())
app.press("View Options"); pump(0.4); app.pick("View as List"); check("the library as a list", wait(lambda: app.nodes("Date Added", ("column header", "table column header"))), app.said()); pump(0.6); picture("list")
app.press("View Options"); pump(0.4); app.pick("View as Grid"); row("All").do_action(0); wait(lambda: set(tiles()) == ALL)
lib = {x["title"]: x for x in json.load(open(DATA + "/larkspur/books/library.json"))}; check("with who wrote them", lib["A Winter Garden"]["author"] == "Ben Pine" and lib["Field Manual"]["author"] == "Dora Elm", lib)
click(*at(tile("Locked Away")), times=2); check("a locked book says so", wait(lambda: any("locked by the shop" in s for s in app.said())), app.said()); app.press("OK"); pump(0.4)
# Reading.
click(*at(tile("The Lantern by the River")), times=2); check("a book opens", wait(lambda: "The Lantern by the River" in app.titles(), 8), app.titles()); check("at its start", wait(lambda: app.nodes("The Lantern", ("heading",))), app.said()); picture("first")
key(e.KEY_RIGHT); pump(0.15); shot("turning"); pump(0.7); check("the arrow turns the page", not app.nodes("The Lantern", ("heading",)), app.said()); check("with the picture", wait(lambda: app.nodes("A map of the valley", ("image",))), app.said()); picture("map"); app.nodes("the deep part", ("link",)) or key(e.KEY_RIGHT); pump(0.7)
app.press("the deep part", ("link",)); check("a link leads to its place", wait(lambda: app.nodes("The deep part", ("heading",))), app.said()); pump(0.5); picture("deep"); check("the place is kept", wait(lambda: mine()["spot"]["chapter"] == 1 and 0.2 < mine()["progress"] < 0.9, 4), mine())
key(CMD, e.KEY_LEFTBRACE); check("and one can go back", wait(lambda: app.nodes("the deep part", ("link",))), app.said())
app.press("more on the net", ("link",)); check("the net is asked about", wait(lambda: app.has("Open this address?")), app.said()); app.press("Cancel"); pump(0.3)
key(CMD, e.KEY_1); check("the contents", wait(lambda: app.nodes("A House of Branches", ("list item", "radio button", "button"))), app.said()); pump(0.5); row("A House of Branches").do_action(0); check("lead to a chapter", wait(lambda: app.nodes("A House of Branches", ("heading",))), app.said()); picture("contents")
# Bookmarks and notes.
key(CMD, e.KEY_D); check("a bookmark", wait(lambda: len(mine()["bookmarks"]) == 1), mine()); key(e.KEY_RIGHT); pump(0.6); key(CMD, e.KEY_2); pump(0.5); picture("bookmarks"); row("A House of Branches").do_action(0); check("leads back", wait(lambda: app.nodes("A House of Branches", ("heading",))), app.said())
n = [a for a, t in labels() if len(t) > 150][0]; x, y, w, h = app.place(n); drag((x + 40, y + h - 10), (x + w - 60, y + h - 10)); pump(0.4); right_click(); pump(0.4); app.pick("Mark in Green"); check("words are marked", wait(lambda: [q["color"] for q in mine()["notes"]] == ["green"]), mine())
click(x + 160, y + h - 10, times=2); pump(0.3); key(CMD, e.KEY_K); check("a note", wait(lambda: app.nodes("Note", ("text", "entry"))), app.said()); pump(0.3); type_text("Ask about this"); pump(0.4); picture("note"); app.press("Done"); check("is kept", wait(lambda: any(q["text"] == "Ask about this" for q in mine()["notes"])), mine()["notes"]); key(CMD, e.KEY_3); pump(0.6); picture("notes")
# Finding.
key(CMD, e.KEY_F); type_text("xylophone"); check("the whole book is searched", wait(lambda: any("xylophone is hidden" in (n.get_name() or "") for n in app.nodes(None, ("list item", "radio button", "button"))), 8), app.said()); key(e.KEY_ENTER); check("Return goes there", wait(lambda: app.nodes("The deep part", ("heading",))), app.said()); picture("found"); key(e.KEY_ESC); pump(0.5)
# How it looks.
at_ = mine()["spot"]; key(CMD, e.KEY_T); check("the appearance", wait(lambda: app.nodes("Larger Letters", BUTTON)), app.said()); [app.press("Larger Letters") for _ in range(4)]; row("Sepia").do_action(0); pump(0.8); picture("sepia"); check("the place stays", app.nodes("The deep part", ("heading",)) or mine()["spot"]["chapter"] == at_["chapter"], mine()); row("Night").do_action(0); key(e.KEY_ESC); pump(0.5); picture("night")
key(CMD, e.KEY_LEFTCTRL, e.KEY_S); pump(0.6); key(e.KEY_END); pump(0.5); key(e.KEY_RIGHT); pump(0.6); picture("wide"); key(CMD, e.KEY_T); wait(lambda: app.nodes("Larger Letters", BUTTON)); [app.press("Smaller Letters") for _ in range(4)]; row("White").do_action(0); key(e.KEY_ESC); pump(0.4)
# The end, and again.
for _ in range(60):
    if mine()["isFinished"]: break
    [(key(e.KEY_RIGHT), pump(0.12)) for _ in range(4)]; pump(0.6)
check("at the end it is finished", mine()["isFinished"] and mine()["finished"] > 0, mine()); check("the time read is counted", wait(lambda: sum(json.load(open(MINE))["days"].values()) >= 15, 20), json.load(open(MINE)).get("days"))
key(CMD, e.KEY_W); pump(0.5); row("Finished").do_action(0); check("and stands there", wait(lambda: tiles() == ["The Lantern by the River"]), tiles())
row("Home").do_action(0); check("Home counts it for the year", wait(lambda: any("1 of 3 books" in (n.get_description() or "") + (n.get_name() or "") for n in app.nodes("Reading Goals", ("group", "panel")))), [n.get_description() for n in app.nodes("Reading Goals", ("group", "panel"))]); pump(0.8); picture("home-later")
app.press("Adjust Goals…"); check("goals can be changed", wait(lambda: app.has("Each Day")), app.said()); app.press("Cancel"); pump(0.3); row("All").do_action(0); pump(0.4)
# PDF files.
click(*at(tile("Field Manual")), times=2); check("a PDF file opens", wait(lambda: "Field Manual" in app.titles(), 8), app.titles()); pump(1.5); picture("pdf"); key(e.KEY_RIGHT); pump(1.2); picture("pdf-pages"); check("the place is kept too", wait(lambda: mine("manual.pdf")["spot"]["chapter"] == 1), mine("manual.pdf"))
key(CMD, e.KEY_F); type_text("zebra"); check("its words are found", wait(lambda: any("zebra" in (n.get_name() or "") for n in app.nodes(None, ("list item", "radio button", "button"))), 8), app.said()); key(e.KEY_ENTER); pump(1.5); check("and shown", mine("manual.pdf")["spot"]["chapter"] == 5, mine("manual.pdf")); picture("pdf-found"); key(e.KEY_ESC); key(CMD, e.KEY_W); pump(0.6)
# The shelf.
key(CMD, e.KEY_F); type_text("winter pine"); check("finding a book", wait(lambda: tiles() == ["A Winter Garden"]), tiles()); click(*at(tile("A Winter Garden"))); key(CMD, e.KEY_N); wait(lambda: app.has("New Collection")); pump(0.3); type_text("Cold Days"); key(e.KEY_ENTER); check("a collection", wait(lambda: json.load(open(MINE))["collections"][0]["name"] == "Cold Days" if pump(0.8) is None else 0), app.said())
row("All").do_action(0); wait(lambda: len(tiles()) == 5); pump(0.4); drag(at(tile("A Winter Garden")), at(row("Cold Days"))); check("takes books", wait(lambda: json.load(open(MINE))["collections"][0]["books"] == [B + "/More/winter.epub"], 5), json.load(open(MINE))["collections"])
os.rename(B + "/lantern.epub", B + "/More/renamed.epub"); pump(2); check("a moved book keeps its notes", wait(lambda: len(mine("More/renamed.epub")["notes"]) == 2, 8) if wait(lambda: B + "/More/renamed.epub" in json.load(open(MINE))["readings"], 8) else False)
epub("/tmp/loose.epub", "Found Outside", "Finn Ash", CH[:1]); app.launch("/tmp/loose.epub"); check("a file is opened where it lies", wait(lambda: "loose" in app.titles() or "Found Outside" in app.titles(), 8), app.titles()); key(CMD, e.KEY_W); pump(0.4); picture("shelf-later")
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: "Books Settings" in app.titles()), app.titles()); picture("settings"); key(CMD, e.KEY_W); pump(0.3); key(CMD, e.KEY_Q); check("it quits", wait(lambda: not app.all(), 6))
check("nothing crashed", not app.crashed(), app.crashed())
finish()
