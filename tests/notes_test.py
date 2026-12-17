#!/usr/bin/env python3
"""Notes: writing, styles, checklists, Math Notes, tags, folders, pinning, searching, the gallery, Recently Deleted,
locking, importing and exporting, and notes kept in a mail account. SHELL_BAR=1 FILES=1."""
import json, sqlite3, email, email.policy
from email.message import EmailMessage
from app_rig import *
sys.path.insert(0, os.path.dirname(__file__) + "/apps")
from mail_server import Server, USER, PASSWORD, IMAP, SMTP
SHIFTED.update({"*": e.KEY_8, "%": e.KEY_5})
app = App("Notes", "Notes", "/tmp/notes-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home; os.makedirs(H + "/ring", mode=0o700); os.makedirs(H + "/Documents")
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=H + "/.local/share")
DB = H + "/.local/share/larkspur/notes/notes.db"

def notes():
    if not os.path.exists(DB): return []
    c = sqlite3.connect(DB); rows = c.execute("SELECT id, folder, title, snippet, pinned, locked, deleted, tags, body, remote FROM notes").fetchall(); c.close(); return rows
def note(title): return next((r for r in notes() if r[2] == title), None)
def body(title): r = note(title); return r[8] if r else ""
def says(title):
    try: return json.loads(body(title))["text"]["text"]
    except Exception: return ""
def folders(): c = sqlite3.connect(DB); rows = c.execute("SELECT id, name, account, parent FROM folders").fetchall(); c.close(); return rows
ROW = ("list item",)
def rows(): return [n.get_name() for n in steady(app.nodes)(None, ROW) if n.get_name()]
def row(part): return [n for n in steady(app.nodes)(None, ROW) if (n.get_name() or "").startswith(part)]
def go(part): side(part)[0].do_action(0); pump(0.4); settle()
def pick(part):
    if not wait(lambda: row(part), 6): return check(f"the list has {part}", False, rows())
    x, y, w, h = app.place(row(part)[0]); click(x + w / 2, y + h / 2); pump(0.4); settle()
def context(part, *path):
    x, y, w, h = app.place(row(part)[0]); click(x + w / 2, y + h / 2); right_click(); pump(0.4); app.pick(*path); settle()
def menu(*path):
    """Chooses in the menu bar, through submenus."""
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == path[0]).do_action(0)
    for item in path[1:]:
        found = lambda: [n for m in everything(shell()) if role(m) == "menu" for n in children(m) if n.get_name() == item]
        if not wait(found): key(e.KEY_ESC); return check(f"the menu has {item}", False, [n.get_name() for m in everything(shell()) if role(m) == "menu" for n in children(m)])
        settle(); found()[-1].do_action(0); pump(0.4)
def fill(label, text):
    f = [n for n in steady(app.nodes)(label, TEXT + ("password text",))]
    if not f: return check(f"there is a field {label}", False, app.said())
    f[-1].grab_focus() if hasattr(f[-1], "grab_focus") else None; x, y, w, h = app.place(f[-1]); click(x + w / 2, y + h / 2); key(CMD, e.KEY_A); type_text(text)
def side(part): return [n for n in steady(app.nodes)(None, ("button", "push button", "radio button")) if (n.get_name() or "").startswith(part)]
def picture(name): settle(); pump(0.4); shot(name)
def kept(title, *parts, time=6): return wait(lambda: note(title) is not None and all(p in body(title) for p in parts), time)

# --- A first note
run = app.launch(); check("it starts", wait(lambda: app.has("Notes", ("frame",)) or "Notes" in app.titles(), 12), app.titles()); settle(); picture("1-empty")
check("with a folder for notes", wait(lambda: any(f[1] == "Notes" for f in folders())), folders())
key(CMD, e.KEY_N); pump(0.4); type_text("Weekend Trip"); key(e.KEY_ENTER); type_text("Pack light and leave early.")
check("kept as it is written", kept("Weekend Trip", "Pack light"), notes()); check("in the list by its title", wait(lambda: row("Weekend Trip")), rows())
check("its first line is a title", kept("Weekend Trip", '"k":"title"'), body("Weekend Trip")[:400])
check("the rest is the preview", wait(lambda: note("Weekend Trip")[3].startswith("Pack light")), note("Weekend Trip"))

# --- Styles and lists
key(e.KEY_ENTER); key(CMD, SHIFT, e.KEY_L); type_text("Passport"); key(e.KEY_ENTER); type_text("Tickets"); key(e.KEY_ENTER); type_text("Sun cream")
check("a checklist", kept("Weekend Trip", "Passport", "Sun cream", '"k":"checklist"'), body("Weekend Trip")[:600])
key(CMD, SHIFT, e.KEY_U); check("checked off from the menu", kept("Weekend Trip", '"c":true'), body("Weekend Trip")[-600:])
key(e.KEY_ENTER); key(e.KEY_ENTER); type_text("- "); type_text("Swim"); check("a dash begins a list", kept("Weekend Trip", '"k":"dash"'), body("Weekend Trip")[-400:])
key(e.KEY_ENTER); key(e.KEY_ENTER); key(CMD, e.KEY_B); type_text("Budget"); key(CMD, e.KEY_B); check("bold", kept("Weekend Trip", "Budget", '"b":true'), body("Weekend Trip")[-500:])
picture("2-writing")

# --- Math Notes
key(e.KEY_ENTER); type_text("hotel = 240"); key(e.KEY_ENTER); type_text("hotel / 2 + 15 ="); pump(0.4); picture("3-math")
key(e.KEY_TAB); check("the result is offered, and taken", wait(lambda: "hotel / 2 + 15 = 135" in says("Weekend Trip")), says("Weekend Trip")[-200:])
key(e.KEY_ENTER); type_text("20% of 50 ="); key(e.KEY_TAB); check("percentages", wait(lambda: "20% of 50 = 10" in says("Weekend Trip")), says("Weekend Trip")[-200:])

# --- Tags
key(e.KEY_ENTER); type_text("#travel and #summer ")
check("tags are found", wait(lambda: "travel" in (note("Weekend Trip") or [""] * 8)[7] and "summer" in note("Weekend Trip")[7]), note("Weekend Trip"))
check("and listed at the side", wait(lambda: side("#travel") and side("All Tags")), app.said())
key(CMD, e.KEY_N); type_text("Shopping"); key(e.KEY_ENTER); type_text("Milk, bread #home"); check("a second note", kept("Shopping", "Milk"))
go("#travel"); check("a tag shows its notes", wait(lambda: rows() and all(r.startswith("Weekend Trip") for r in rows())), rows()); picture("4-tag")
go("All Tags"); check("all tagged notes", wait(lambda: len(rows()) == 2), rows())

# --- Folders, pinning and order
go("Notes"); key(CMD, SHIFT, e.KEY_N); check("a name for the folder", wait(lambda: app.has("Name", TEXT)), app.said()); key(CMD, e.KEY_A); type_text("Holidays"); key(e.KEY_ENTER)
check("a new folder", wait(lambda: any(f[1] == "Holidays" for f in folders())), folders()); check("shown at once, empty", wait(lambda: app.has("No Notes") or not rows()), rows())
go("Notes"); context("Weekend Trip", "Move To", "Holidays")
check("moved", wait(lambda: note("Weekend Trip")[1] == next(f[0] for f in folders() if f[1] == "Holidays")), note("Weekend Trip")); check("and gone from here", wait(lambda: not row("Weekend Trip")), rows())
go("Holidays"); check("there", wait(lambda: row("Weekend Trip")), rows())
key(CMD, e.KEY_N); type_text("Packing list"); pump(0.8); go("Holidays"); context("Weekend Trip", "Pin Note")
check("pinned", wait(lambda: note("Weekend Trip")[4] == 1), note("Weekend Trip")); check("above the others", wait(lambda: app.has("Pinned") and rows()[0].startswith("Weekend Trip")), rows()); picture("5-pinned")

# --- Searching
key(CMD, ALT, e.KEY_F); type_text("bread"); check("found by what it says", wait(lambda: rows() and all(r.startswith("Shopping") for r in rows())), rows()); picture("6-search"); key(e.KEY_ESC); settle()

# --- The gallery
key(CMD, e.KEY_2); check("as a gallery", wait(lambda: row("Weekend Trip")), rows()); picture("7-gallery"); key(CMD, e.KEY_1); settle()

# --- Recently Deleted
go("Holidays"); pick("Packing list"); menu("Edit", "Delete")
check("to Recently Deleted", wait(lambda: note("Packing list") and note("Packing list")[6] is not None), note("Packing list")); check("which is shown", wait(lambda: side("Recently Deleted")), app.said())
go("Recently Deleted"); check("with it", wait(lambda: row("Packing list")), rows()); context("Packing list", "Recover"); check("and back", wait(lambda: note("Packing list")[6] is None), note("Packing list"))

# --- Locking
go("Holidays"); pick("Weekend Trip"); menu("File", "Lock Note"); check("a password is made first", wait(lambda: app.has("Verify", TEXT + ("password text",))), app.said()); picture("8-password")
fill("Password", "otter-42"); fill("Verify", "otter-42"); fill("Hint", "an animal"); app.press("Set Password")
check("locked", wait(lambda: note("Weekend Trip")[5] == 1), note("Weekend Trip")); check("what it says is sealed", "Passport" not in body("Weekend Trip") and "Pack light" not in body("Weekend Trip"), body("Weekend Trip")[:200])
check("and not in the list", wait(lambda: note("Weekend Trip")[3] == ""), note("Weekend Trip"))
menu("File", "Close All Locked Notes"); check("closed", wait(lambda: app.has("This note is locked.")), app.said()); picture("9-locked")
fill("Password", "wrong"); key(e.KEY_ENTER); check("a wrong password is told", wait(lambda: app.has("The password is wrong.")), app.said())
fill("Password", "otter-42"); key(e.KEY_ENTER); check("opened with the right one", wait(lambda: not app.has("This note is locked.")), app.said())
menu("File", "Remove Lock"); check("the lock taken off", wait(lambda: note("Weekend Trip")[5] == 0 and "Passport" in body("Weekend Trip")), note("Weekend Trip"))

# --- Importing and exporting
open(H + "/Documents/Recipe.md", "w").write("# Pancakes\n\nMix **flour** and *milk*.\n\n- [ ] eggs\n- [x] sugar\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n")
second = subprocess.run([os.path.expanduser("~/larkspur/apps/Notes/.build/release/Notes"), H + "/Documents/Recipe.md"], env=app.env, timeout=20)
check("a Markdown file comes in", kept("Pancakes", "flour", "eggs", '"k":"checklist"'), [r[2] for r in notes()]); check("with its table", wait(lambda: '"cells"' in body("Pancakes")), body("Pancakes")[-300:])
check("and is shown", wait(lambda: row("Pancakes")), rows()); picture("10-imported")
menu("File", "Export as", "Markdown…"); app.answer_dialog(H + "/Documents/Out.md")
check("written as Markdown", wait(lambda: os.path.exists(H + "/Documents/Out.md") and "# Pancakes" in open(H + "/Documents/Out.md").read()), os.listdir(H + "/Documents"))
out = open(H + "/Documents/Out.md").read() if os.path.exists(H + "/Documents/Out.md") else ""
check("with its styles and lists", "**flour**" in out and "- [ ] eggs" in out and "- [x] sugar" in out and "| a | b |" in out, out)

# --- Notes in a mail account
subprocess.run(["systemctl", "--user", "stop", "gnome-keyring-daemon.service"], stderr=subprocess.DEVNULL); atexit.register(lambda: subprocess.run(["systemctl", "--user", "restart", "gnome-keyring-daemon"], stderr=subprocess.DEVNULL))
ring = subprocess.Popen(["gnome-keyring-daemon", "--replace", "--unlock", "--foreground", "--components=secrets", "--control-directory", H + "/ring"], env={**os.environ, "HOME": H, "XDG_DATA_HOME": H + "/data"}, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); ring.stdin.write(b"test"); ring.stdin.close(); atexit.register(ring.kill); time.sleep(1)
subprocess.run(["secret-tool", "store", "--label=Larch", "application", "larkspur", "account", "mail:larch"], input=PASSWORD.encode(), check=True)
s = Server(); atexit.register(s.close)
server = lambda host, port: {"host": host, "port": port, "safety": "none", "user": USER}
json.dump({"accounts": [{"id": "larch", "title": "Larch", "name": "Ada Park", "email": USER, "imap": server("127.0.0.1", IMAP), "smtp": server("127.0.0.1", SMTP), "signature": "", "isOn": True, "keepsSent": True, "others": []}]}, open(H + "/.config/larkspur/mail.json", "w"))
m = EmailMessage(policy=email.policy.SMTP); m["From"], m["Subject"], m["Date"] = f"Ada <{USER}>", "From the Phone", email.utils.formatdate(time.time() - 3600)
m["X-Uniform-Type-Identifier"], m["X-Universally-Unique-Identifier"] = "com.apple.mail-note", "6F1C2B3A-0000-4000-8000-ABCDEF012345"
m.set_content("<html><body><div>From the Phone</div><div>Written <b>elsewhere</b></div></body></html>", subtype="html"); s.link.create("Notes"); s.add(m.as_bytes(), "Notes")
key(CMD, e.KEY_COMMA); check("the settings", wait(lambda: "Notes Settings" in app.titles()), app.titles()); check("with the mail account", wait(lambda: app.has("Larch")), app.said()); picture("11-settings")
[n for n in app.nodes("Larch") if role(n) in ("toggle button", "switch", "check box")][0].do_action(0); key(CMD, e.KEY_W); pump(0.4)
check("notes from the server come", wait(lambda: note("From the Phone") and "elsewhere" in body("From the Phone"), 30), [r[2] for r in notes()])
check("the account at the side", wait(lambda: side("All in Larch")), app.said()); go("All in Larch"); check("with its note", wait(lambda: row("From the Phone")), rows()); picture("12-account")
key(CMD, e.KEY_N); type_text("Written here"); key(e.KEY_ENTER); type_text("goes there")
def on_server():
    try:
        if not s.count("Notes"): return []
        s.link.select("Notes", readonly=True); got = [email.message_from_bytes(d[1], policy=email.policy.default) for d in s.link.fetch("1:*", "(BODY.PEEK[])")[1] if isinstance(d, tuple)]; s.link.unselect(); return got
    except Exception as x: return [str(x)]
check("and go there", wait(lambda: any(not isinstance(x, str) and x["Subject"] == "Written here" and x["X-Uniform-Type-Identifier"] == "com.apple.mail-note" for x in on_server()), 30), [x if isinstance(x, str) else x["Subject"] for x in on_server()])
check("as Apple writes them", any("goes there" in (x.get_body(("html",)).get_content() if x.get_body(("html",)) else "") for x in on_server() if not isinstance(x, str) and x["Subject"] == "Written here"), [x if isinstance(x, str) else x["Subject"] for x in on_server()])

key(CMD, e.KEY_Q); check("it ends", wait(lambda: run.poll() is not None, 8), run.poll()); check("well", run.poll() == 0, run.poll()); check("nothing crashed", not app.crashed(), app.crashed()); finish()
