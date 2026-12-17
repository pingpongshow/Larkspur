#!/usr/bin/env python3
"""Contacts: reading, adding, changing, pictures, groups, searching, files, and what others write. SHELL_BAR=1 FILES=1."""
import base64, json, struct, zlib
from app_rig import *
app = App("Contacts", "Contacts", "/tmp/contacts-home"); shutil.rmtree(app.home, ignore_errors=True)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=app.home + "/.local/share"); BOOKS = app.home + "/.local/share/larkspur/books"
def png(w, h, f):
    raw = b"".join(b"\0" + bytes(v for x in range(w) for v in f(x / w, y / h)) for y in range(h)); part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(raw)) + part(b"IEND", b"")
face = png(240, 160, lambda x, y: (int(255 * x), int(255 * y), 140))
def book(id, name, **more): os.makedirs(f"{BOOKS}/{id}"); json.dump(dict(id=id, name=name, color="#8B5CF6", kinds=["people"], **more), open(f"{BOOKS}/{id}/about.json", "w"))
def put(b, uid, name, given, family, *more): open(f"{BOOKS}/{b}/{uid}.vcf", "w").write("\r\n".join(["BEGIN:VCARD", "VERSION:3.0", f"UID:{uid}", f"FN:{name}", f"N:{family};{given};;;", *more, "END:VCARD", ""]))
book("mine", "Personal"); book("firm", "Company", isReadOnly=True, order=1)
put("mine", "ada", "Ada Park", "Ada", "Park", "TEL;TYPE=CELL:+1 555 0100", "TEL;TYPE=WORK:+1 555 0101", "EMAIL;TYPE=HOME:ada@example.org", "ADR;TYPE=HOME:;;12 Main Street;Springfield;IL;62701;United States", "BDAY:1990-04-12", "URL:https://example.org", "NOTE:Met at the choir.\\nPlays the cello.", "X-SOMETHING:stays", "PHOTO;ENCODING=b;TYPE=PNG:" + base64.b64encode(face).decode())
put("mine", "bo", "Bo Adams", "Bo", "Adams", "ORG:Adams Boats;", "TITLE:Boat builder", "TEL;TYPE=CELL:+1 555 0200"); put("mine", "zoe", "Zoë Müller", "Zoë", "Müller", "EMAIL:zoe@example.org")
put("mine", "larch", "Larch & Co", "", "", "ORG:Larch & Co;", "X-ABShowAs:COMPANY", "TEL;TYPE=MAIN:+1 555 0300"); put("firm", "chen", "Lin Chen", "Lin", "Chen", "EMAIL;TYPE=WORK:lin@example.org")
open(f"{BOOKS}/mine/choir.vcf", "w").write("BEGIN:VCARD\r\nVERSION:3.0\r\nUID:choir\r\nFN:Choir\r\nN:Choir;;;;\r\nX-ADDRESSBOOKSERVER-KIND:group\r\nX-ADDRESSBOOKSERVER-MEMBER:urn:uuid:ada\r\nEND:VCARD\r\n")
def files(b): return sorted(f for f in os.listdir(f"{BOOKS}/{b}") if f.endswith(".vcf"))
def read(b, name): return open(f"{BOOKS}/{b}/{name}").read().replace("\r\n ", "").replace("\r\n", "\n")
def holding(text): return [(b, f) for b in sorted(os.listdir(BOOKS)) for f in files(b) if f"FN:{text}\n" in read(b, f)]
def file(text): h = holding(text); return read(*h[0]) if h else ""
ROW = ("list item", "table row", "table cell", "row header", "row")
def row(name): return [n for n in steady(app.nodes)(None, ROW) if n.get_name() == name]
def names(): return [n.get_name() for n in steady(app.nodes)(None, ROW)]
def pick(name): x, y, w, h = app.place(row(name)[0]); click(x + w / 2, y + h / 2); pump(0.4); settle()
def picture(name): settle(); pump(0.4); shot(name)
def info(part): return any(n.get_name().startswith(part) for n in steady(app.nodes)(None, BUTTON))
def fill(name, text, n=0): nodes = app.nodes(name, TEXT); x, y, w, h = app.place(nodes[n]); click(x + w / 2, y + h / 2); type_text(text); pump(0.1)
def go(part): [n for n in steady(app.nodes)(None, None) if (n.get_name() or "").startswith(part) and n.get_role_name() in ("list item", "radio button", "button", "tree item")][0].do_action(0); pump(0.4); settle()

# --- What is there
run = app.launch(); check("everybody is there", wait(lambda: row("Ada Park"), 12), steady(app.said)()); settle(); order = [n for n in names() if n in ("Bo Adams", "Lin Chen", "Larch & Co", "Zoë Müller", "Ada Park")]; check("by their last names", order == ["Bo Adams", "Lin Chen", "Larch & Co", "Zoë Müller", "Ada Park"], names()); picture("1-start")
pick("Ada Park"); check("with a card", wait(lambda: info("mobile, +1 555 0100") and info("home, 12 Main Street, Springfield, IL 62701") and info("note, Met at the choir.")), app.said()); check("and the age", info("birthday, 12 April 1990") or info("birthday, April 12, 1990"), app.said()); picture("2-card")
pick("Lin Chen"); check("one that is only to be read", wait(lambda: info("work, lin@example.org")) and not app.nodes("Edit", BUTTON), app.said())

# --- Making somebody
key(CMD, e.KEY_N); check("a new card", wait(lambda: app.nodes("First name", TEXT)), app.said()); type_text("Maya"); key(e.KEY_TAB); type_text("Torres"); picture("3-new"); fill("Phone", "+1 555 0400"); check("room for one more", wait(lambda: len(app.nodes("Phone", TEXT)) == 2), len(app.nodes("Phone", TEXT))); fill("Email", "maya@example.org"); picture("4-filled"); key(e.KEY_ENTER)
check("Return keeps it", wait(lambda: holding("Maya Torres")), files("mine")); t = file("Maya Torres"); check("with the number and the address", "TYPE=CELL:+1 555 0400" in t and "maya@example.org" in t and "N:Torres;Maya" in t, t); check("it is shown", wait(lambda: info("mobile, +1 555 0400")), app.said()); key(CMD, e.KEY_Z); check("undone", wait(lambda: not holding("Maya Torres"))); key(CMD, SHIFT, e.KEY_Z); check("done again", wait(lambda: holding("Maya Torres")))
key(CMD, e.KEY_N); wait(lambda: app.nodes("First name", TEXT)); before = files("mine"); type_text("Nobody"); key(e.KEY_ESC); pump(0.5); check("Escape forgets it", files("mine") == before and not app.nodes("First name", TEXT), files("mine"))

# --- Changing
pick("Ada Park"); key(CMD, e.KEY_L); check("the card can be changed", wait(lambda: app.nodes("Last name", TEXT)), app.said()); picture("5-edit"); nodes = app.nodes("Last name", TEXT); x, y, w, h = app.place(nodes[0]); click(x + w / 2, y + h / 2); key(CMD, e.KEY_A); type_text("Park-Lee"); app.press("Done")
check("changed", wait(lambda: "FN:Ada Park-Lee\n" in read("mine", "ada.vcf")), read("mine", "ada.vcf")[:300]); t = read("mine", "ada.vcf"); check("the rest stays as it was", all(s in t for s in ("X-SOMETHING:stays", "TEL;TYPE=CELL:+1 555 0100", "PHOTO;ENCODING=b;TYPE=PNG:", "BDAY:1990-04-12", "12 Main Street")), t[:600]); key(CMD, e.KEY_Z); check("undone, too", wait(lambda: "FN:Ada Park\n" in read("mine", "ada.vcf")))
pick("Bo Adams"); key(CMD, e.KEY_L); wait(lambda: app.nodes("Last name", TEXT)); app.press("Remove phone"); pick("Zoë Müller"); check("choosing somebody else keeps what was changed", wait(lambda: "TEL" not in read("mine", "bo.vcf")) and "ORG:Adams Boats" in read("mine", "bo.vcf"), read("mine", "bo.vcf"))
os.makedirs(app.home + "/Pictures", exist_ok=True); open(app.home + "/Pictures/zoe.png", "wb").write(face)

# --- Groups
pick("Zoë Müller"); key(CMD, SHIFT, e.KEY_N); check("a new group", wait(lambda: app.has("New Group")), app.said()); type_text("Sailing"); key(e.KEY_ENTER); check("is made", wait(lambda: holding("Sailing") and "KIND:group" in file("Sailing")), files("mine")); check("with nobody in it", wait(lambda: not row("Ada Park")), names()); picture("6-group"); go("Choir"); check("one with a member", wait(lambda: row("Ada Park") and not row("Bo Adams")), names()); key(CMD, e.KEY_1); check("all again", wait(lambda: row("Bo Adams")))

# --- Searching
key(CMD, e.KEY_F); type_text("muller"); check("found without its dots", wait(lambda: row("Zoë Müller") and not row("Ada Park")), names()); key(CMD, e.KEY_A); type_text("5550101"); check("found by the number", wait(lambda: row("Ada Park") and not row("Zoë Müller")), names()); picture("7-search"); key(e.KEY_ESC); settle()

# --- Deleting
key(CMD, e.KEY_1); settle(); pick("Maya Torres"); key(e.KEY_DELETE) if False else key(CMD, e.KEY_BACKSPACE); check("it asks first", wait(lambda: app.has("Delete “Maya Torres”?")), app.said()); picture("8-delete"); app.press("Delete"); check("deleted", wait(lambda: not holding("Maya Torres"))); key(CMD, e.KEY_Z); check("and back", wait(lambda: holding("Maya Torres")))

# --- As on the Mac now: letters, buttons below the name, more fields, My Card, smart groups, duplicates, sharing
SETTINGS = app.home + "/.config/larkspur/contacts.json"
def saved(): return json.load(open(SETTINGS)) if os.path.exists(SETTINGS) else {}
def menu(*path):
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == path[0]).do_action(0)
    for item in path[1:]:
        found = lambda: [n for m in everything(shell()) if role(m) == "menu" for n in children(m) if n.get_name() == item]
        if not wait(found): key(e.KEY_ESC); return check(f"the menu has {item}", False, [n.get_name() for m in everything(shell()) if role(m) == "menu" for n in children(m)])
        settle(); found()[-1].do_action(0); pump(0.4)
key(CMD, e.KEY_1); settle()
check("letters above the names", wait(lambda: app.has("A", ("heading",)) and app.has("P", ("heading",)) and app.has("M", ("heading",))), app.said()); check("and how many cards there are", any(t.endswith(" cards") for t in app.said()), app.said())
pick("Ada Park"); check("buttons below the name", wait(lambda: app.nodes("mail", BUTTON) and app.nodes("map", BUTTON) and app.nodes("share", BUTTON)), app.said()); picture("11-buttons")
key(CMD, e.KEY_L); wait(lambda: app.nodes("Last name", TEXT)); app.press("Add Field"); app.pick("Pronouns"); fill("Pronouns", "she/her")
app.press("Add Field"); app.pick("Related Name"); fill("Name", "Ann Park"); app.press("Add Field"); app.pick("Date"); picture("12-more-fields"); app.press("Done")
t = lambda: read("mine", "ada.vcf"); check("pronouns, a related name and a day are kept", wait(lambda: all(x in t() for x in ("PRONOUNS:she/her", "X-ABRELATEDNAMES:Ann Park", "X-ABLABEL:_$!<Mother>!$_", "X-ABDATE"))), t()[:900])
check("and shown", wait(lambda: info("mother, Ann Park") and app.has("she/her") and any(n.get_name().startswith("anniversary, ") for n in app.nodes(None, BUTTON))), app.said())
menu("Card", "Make This My Card"); check("it is my card", wait(lambda: saved().get("me") == "ada" and app.has("My Card")), saved()); picture("13-my-card")
menu("File", "New Smart Group…"); check("a sheet for a smart group", wait(lambda: app.has("Contacts that match")), app.said()); fill("Name", "With mail"); app.press("Field", None); app.pick("Email"); app.press("Test", None); app.pick("is set"); picture("14-smart-group"); app.press("OK")
check("a smart group", wait(lambda: [g["name"] for g in saved().get("smart", [])] == ["With mail"]), saved()); check("it gathers those with mail", wait(lambda: row("Zoë Müller") and row("Ada Park") and not row("Bo Adams")), names()); key(CMD, e.KEY_1); settle()
put("mine", "ada2", "Ada Park", "Ada", "Park", "EMAIL;TYPE=WORK:ada.work@example.org"); check("a second card for her", wait(lambda: len(row("Ada Park")) == 2), names())
menu("Card", "Look for Duplicates…"); check("it finds it", wait(lambda: any("duplicate of another" in t for t in app.said())), app.said()); picture("15-duplicates"); app.press("Merge")
check("merged into one", wait(lambda: not os.path.exists(f"{BOOKS}/mine/ada2.vcf") and "ada.work@example.org" in read("mine", "ada.vcf")), files("mine")); check("with all it had", "PRONOUNS:she/her" in read("mine", "ada.vcf") and "ada@example.org" in read("mine", "ada.vcf"), read("mine", "ada.vcf")[:600])
pick("Ada Park"); app.press("share"); check("sharing by mail or as a file", wait(lambda: app.has("Mail") and app.has("Save as vCard…")), app.said()); key(e.KEY_ESC); pump(0.3)

# --- Files, news, settings
os.makedirs(app.home + "/Files", exist_ok=True); open(app.home + "/Files/sam.vcf", "w").write("BEGIN:VCARD\r\nVERSION:2.1\r\nN:Lee;Sam\r\nFN:Sam Lee\r\nTEL;CELL:+1 555 0500\r\nEND:VCARD\r\n")
app.launch(app.home + "/Files/sam.vcf"); check("a file is asked about", wait(lambda: any("Add “Sam Lee”?" in t for t in app.said()), 10), app.said()); picture("9-import"); app.press("Add"); check("added", wait(lambda: holding("Sam Lee")), files("mine")); check("and shown", wait(lambda: info("mobile, +1 555 0500")), app.said())
open(app.home + "/Files/bad.vcf", "w").write("nothing"); app.launch(app.home + "/Files/bad.vcf"); check("one with nobody in it says so", wait(lambda: any("no contacts in “bad.vcf”" in t for t in app.said()), 10), app.said()); key(e.KEY_ENTER); pump(0.4)
put("mine", "late", "Ivy Late", "Ivy", "Late"); check("news from elsewhere come in", wait(lambda: row("Ivy Late")), names()); os.remove(f"{BOOKS}/mine/late.vcf"); check("and go", wait(lambda: not row("Ivy Late")), names())
key(CMD, e.KEY_COMMA); check("the settings", wait(lambda: "Contacts Settings" in app.titles()), app.titles()); check("names said with the last name first can be chosen", wait(lambda: app.has("Show first name")), app.said()); picture("10-settings"); key(CMD, e.KEY_W); pump(0.4)
key(CMD, e.KEY_Q); check("it ends", wait(lambda: run.poll() is not None, 8), run.poll()); check("well", run.poll() == 0, run.poll()); check("nothing crashed", not app.crashed(), app.crashed()); finish()
