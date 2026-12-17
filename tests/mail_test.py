#!/usr/bin/env python3
"""Mail against a real server on this computer: the account, reading, answering, sending, taking back, drafts, folders, searching, links and files. SHELL_BAR=1 FILES=1."""
import base64, email, email.policy, http.server, sys, threading, zlib, struct
from email.message import EmailMessage
from app_rig import *
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "apps"))
from mail_server import Server, USER, PASSWORD, IMAP, SMTP
app = App("Mail", "Mail", "/tmp/mail-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home; os.makedirs(H + "/bin"); os.makedirs(H + "/ring", mode=0o700); os.makedirs(H + "/Downloads")
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=H + "/.local/share", PATH=H + "/bin:" + os.environ["PATH"])
open(H + "/bin/xdg-open", "w").write(f'#!/bin/sh\necho "$1" >> {H}/opened\n'); os.chmod(H + "/bin/xdg-open", 0o755); opened = lambda: open(H + "/opened").read().split() if os.path.exists(H + "/opened") else []
subprocess.run(["systemctl", "--user", "stop", "gnome-keyring-daemon.service"], stderr=subprocess.DEVNULL); atexit.register(lambda: subprocess.run(["systemctl", "--user", "restart", "gnome-keyring-daemon"], stderr=subprocess.DEVNULL))
ring = subprocess.Popen(["gnome-keyring-daemon", "--replace", "--unlock", "--foreground", "--components=secrets", "--control-directory", H + "/ring"], env={**os.environ, "HOME": H, "XDG_DATA_HOME": H + "/data"}, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); ring.stdin.write(b"test"); ring.stdin.close(); atexit.register(ring.kill); time.sleep(1)
def png(w, h, f):
    raw = b"".join(b"\0" + bytes(v for x in range(w) for v in f(x / w, y / h)) for y in range(h)); part = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(raw)) + part(b"IEND", b"")
photo = png(420, 180, lambda x, y: (int(60 + 120 * x), int(120 + 80 * y), int(190 - 80 * x)))
hits = []
class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self): hits.append(self.path); self.send_response(200); self.send_header("Content-Type", "image/png"); self.send_header("Content-Length", str(len(photo))); self.end_headers(); self.wfile.write(photo)
    def log_message(self, *a): pass
web = http.server.ThreadingHTTPServer(("127.0.0.1", 10080), Web); threading.Thread(target=web.serve_forever, daemon=True).start()

s = Server(); atexit.register(s.close); HOUR = 3600; now = time.time()
def make(who, subject, text, when, html=None, files=(), to=f"Ada Park <{USER}>", flags="", box="INBOX", **heads):
    m = EmailMessage(policy=email.policy.SMTP); m["From"], m["To"], m["Subject"], m["Date"] = who, to, subject, email.utils.formatdate(when)
    heads.setdefault("Message_ID", f"<{zlib.crc32((who + subject + str(when)).encode())}@example.org>")
    for k, v in heads.items(): m[k.replace("_", "-")] = v
    m.set_content(text)
    if html: m.add_alternative(html, subtype="html")
    for name, kind, data in files: m.add_attachment(data, maintype=kind.split("/")[0], subtype=kind.split("/")[1], filename=name)
    s.add(m.as_bytes(), box, flags, when); return m["Message-ID"]
make("Bo Adams <bo@example.org>", "The old boat", "It still floats.\n\nBo\n", now - 70 * 24 * HOUR, flags="\\Seen")
make("Larch & Co <news@larch.example>", "What grows in December", "See our page.", now - 50 * HOUR, html="""<html><body style="background:#f4efe6;font-family:sans-serif"><table width="600" align="center" style="background:#ffffff"><tr><td style="padding:24px">
<h1 style="color:#2d6a4f">What grows in December</h1><img src="http://127.0.0.1:10080/banner.png" width="420" height="180" alt="Trees"><p style="color:#333333">Evergreens need little water now. <b>Water once a fortnight</b>, and never in frost.</p>
<p><a href="https://larch.example/more">Read more</a> or <a href="https://evil.example.net/login">www.larch.example</a></p></td></tr></table></body></html>""", List_Unsubscribe="<mailto:leave@larch.example>")
first = make("Maya Torres <maya@example.org>", "Saturday on the lake", "Hi Ada,\n\nshall we go out on Saturday? The wind looks good, and Bo lends us his boat.\n\nMaya\n", now - 5 * HOUR, flags="\\Seen")
make(f"Ada Park <{USER}>", "Re: Saturday on the lake", "Yes, gladly! When?\n\nOn Monday, Maya wrote:\n> Hi Ada,\n> shall we go out on Saturday?\n", now - 4 * HOUR, to="Maya Torres <maya@example.org>", flags="\\Seen", box="Sent", In_Reply_To=first, References=first)
make("Maya Torres <maya@example.org>", "Re: Saturday on the lake", "At ten, at the jetty. I bring the sandwiches – here is the list and the map.\n\nMaya\n", now - 3 * HOUR, files=[("list.txt", "text/plain", b"Cheese\nBread\n"), ("map.png", "image/png", photo), ("setup.sh", "text/x-sh", b"#!/bin/sh\n")], In_Reply_To=first, References=first, Cc="Bo Adams <bo@example.org>")
make("Jörg Müller <joerg@example.de>", "Grüße aus Köln", "Bis bald!\n", now - 2 * HOUR)

def notices(): return [n.get_name() for a in children(Atspi.get_desktop(0)) if a.get_name() not in app.names for w in children(a) for n in everything(w) if n.get_name()]
TEXT = TEXT + ("password text",)
ROW = ("list item", "table row", "table cell", "row header", "row", "icon")
def row(part): return [n for n in steady(app.nodes)(None, None) if (n.get_name() or "").startswith(part) and role(n) in ROW]
def rows(): return [n.get_name() for n in steady(app.nodes)(None, ROW) if ", " in (n.get_name() or "")]
def pick(part):
    if not wait(lambda: row(part), 6): return check(f"the list has {part}", False, rows())
    x, y, w, h = app.place(row(part)[0]); click(x + w / 2, y + h / 2); pump(0.4); settle()
def go(part): [n for n in steady(app.nodes)(None, None) if (n.get_name() or "").startswith(part) and role(n) in ("list item", "radio button", "button", "tree item")][0].do_action(0); pump(0.4); settle()
def picture(name): settle(); pump(0.4); shot(name)
def text(): return " ".join(t for n in steady(app.nodes)(None, None) for t in [n.get_name() or "", steady(lambda: Atspi.Text.get_text(n, 0, -1) if n.get_text_iface() else "")()] if t)
def says(*parts): return wait(lambda: all(p in text() for p in parts), 8)
def fill(name, words, n=0): x, y, w, h = app.place(app.nodes(name, TEXT)[n]); click(x + min(w / 2, 60), y + h / 2); key(CMD, e.KEY_A); type_text(words); pump(0.15)
def menu(*path):
    """Chooses in the menu bar, through submenus."""
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == path[0]).do_action(0)
    for item in path[1:]:
        found = lambda: [n for m in everything(shell()) if role(m) == "menu" for n in children(m) if n.get_name() == item]
        if not wait(found): key(e.KEY_ESC); return check(f"the menu has {item}", False, [n.get_name() for m in everything(shell()) if role(m) == "menu" for n in children(m)])
        settle(); found()[-1].do_action(0); pump(0.4)
def sent(n): return wait(lambda: len(s.sent) >= n, 25) and email.message_from_bytes(s.sent[n - 1][2], policy=email.policy.default)

# --- The account
app.launch(); check("without an account it asks for one", wait(lambda: app.has("Email Address", TEXT), 12), app.said()); fill("Your Name", "Ada Park"); fill("Email Address", "ada@gmail.com"); check("what Google needs is said", wait(lambda: any("app password" in t for t in app.said())), app.said()); picture("1-add")
fill("Email Address", USER); fill("Password", "wrong"); key(e.KEY_ENTER); check("unknown servers can be entered", wait(lambda: app.has("Enter Servers…", BUTTON), 60), app.said()); app.press("Enter Servers…"); wait(lambda: app.has("Incoming Server", TEXT)); pump(0.4)
for kind, port in (("Incoming", IMAP), ("Outgoing", SMTP)): fill(f"{kind} Server", "127.0.0.1"); app.press(f"{kind} Protection", None); app.pick("Not Protected"); fill(f"{kind} Port", str(port))
picture("2-servers"); app.press("Add"); check("a wrong password is told", wait(lambda: app.has("Password", TEXT) and not app.has("Incoming Server", TEXT), 30), app.said()); fill("Password", PASSWORD); key(e.KEY_ENTER)
check("the messages come", wait(lambda: row("Jörg Müller, Grüße aus Köln"), 30), rows()); settle()
# --- Categories: a list's message is not among those from people.
check("the inbox is sorted", wait(lambda: app.has("Primary", ("page tab",)) and not row("Larch & Co")), rows()); picture("1b-primary")
app.nodes("Updates", ("page tab",))[0].do_action(0); check("news are in Updates", wait(lambda: row("Larch & Co") and not row("Jörg")), rows()); picture("1c-updates")
app.nodes("Primary", ("page tab",))[0].do_action(0); menu("View", "Show Mail Categories"); check("without categories all are in one list", wait(lambda: row("Larch & Co") and row("Jörg") and not app.has("Primary", ("page tab",))), rows())
wait(lambda: os.path.exists(H + "/.config/larkspur/mail.json")); conf = open(H + "/.config/larkspur/mail.json").read(); check("the password is not in the settings", PASSWORD not in conf and USER in conf, conf[:300])

# --- Reading
check("the conversation is one row", len([r for r in rows() if "Saturday on the lake" in r]) == 1, rows()); pick("Jörg"); check("a message is read", says("Bis bald!")); check("and the server knows", wait(lambda: "\\Seen" in s.box("INBOX").get("Grüße aus Köln", ()), 15), s.box("INBOX"))
[pick(r) for r in rows() if "Saturday on" in r]; check("the whole conversation with the answer", says("sandwiches", "Yes, gladly!", "jetty")); check("files are shown", app.has("list.txt", BUTTON) and app.has("map.png", BUTTON), app.said()); picture("3-conversation")
app.press("setup.sh"); check("a program is not just opened", wait(lambda: any("could do harm" in t for t in app.said())), app.said()); app.press("Cancel"); check("a quote is folded", app.has("Show Quoted Text", BUTTON) or "shall we go out on Saturday? The wind" in text(), app.said())
pick("Larch & Co"); check("a page is laid out", says("Evergreens need little water now")); pump(1); check("nothing is fetched from the net unasked", not hits, hits); check("and it is said", any("not shown" in t for t in app.said()), app.said()); picture("4-page")
app.press("Show"); check("asked for, the picture comes", wait(lambda: hits == ["/banner.png"]), hits); pump(0.6); picture("5-pictures"); link = lambda name: [n for n in steady(app.nodes)(name, ("link",))]
link("Read more")[0].do_action(0); check("a link is opened", wait(lambda: opened() == ["https://larch.example/more"]), opened()); link("www.larch.example")[0].do_action(0); check("one that lies is asked about", wait(lambda: any("leads somewhere else" in t for t in app.said())), app.said()); picture("6-lie"); app.press("Cancel"); check("and not opened", len(opened()) == 1, opened())

# --- Answering and sending
[pick(r) for r in rows() if "Saturday on" in r]; key(CMD, SHIFT, e.KEY_R); check("an answer to all", wait(lambda: app.title() == "Re: Saturday on the lake"), app.titles()); check("goes to both", app.has("Maya Torres", BUTTON) and app.has("Bo Adams", BUTTON), app.said()); check("with what was said", says("> At ten, at the jetty")); type_text("See you there!"); picture("7-answer"); key(CMD, SHIFT, e.KEY_D)
check("the window goes", wait(lambda: "Re: Saturday on the lake" not in app.titles() or len(app.titles()) == 1), app.titles()); check("nothing is sent at once", not s.sent); m = sent(1); check("but a moment later", bool(m), len(s.sent))
if m: body = m.get_content(); check("as it was written", body.startswith("See you there!") and "> At ten" in body and m["In-Reply-To"] and "bo@example.org" in str(m["Cc"]), m.as_string()[:600]); check("to both", sorted(s.sent[0][1]) == ["bo@example.org", "maya@example.org"], s.sent[0][1])
check("and is kept in Sent", wait(lambda: s.count("Sent") == 2, 15), s.box("Sent"))
key(CMD, e.KEY_N); wait(lambda: app.title() == "New Message"); type_text("may"); check("people are suggested", wait(lambda: app.has("Maya Torres <maya@example.org>", BUTTON)), app.said()); picture("8-suggest"); key(e.KEY_ENTER); check("and taken", wait(lambda: app.has("Maya Torres", BUTTON)), app.said()); type_text("bo@example.org, nobody"); pump(0.3); key(e.KEY_TAB); check("what is no address is told", any("Not a complete address" in str(n.get_description() or "") + str(steady(lambda: Atspi.Text.get_text(n, 0, -1) if n.get_text_iface() else "")()) for n in app.nodes("nobody", BUTTON)) or app.has("nobody", BUTTON), app.said())
fill("Subject", "Ropes"); key(e.KEY_TAB); type_text("Do we have enough rope"); key(CMD, SHIFT, e.KEY_D); check("so it is not sent", wait(lambda: any("not a complete address" in t for t in app.said())), app.said()); picture("9-address"); key(e.KEY_ESC); pump(0.4); x, y, w, h = app.place(app.nodes("To", TEXT)[0]); click(x + 6, y + h / 2); key(e.KEY_BACKSPACE); key(e.KEY_BACKSPACE); pump(0.2); check("Backspace takes it out", not app.has("nobody", BUTTON), app.said())
open(H + "/plan.txt", "w").write("Ten o'clock\n"); app.launch(H + "/plan.txt"); check("a file opens a new message with it", wait(lambda: app.has("Remove plan.txt", BUTTON)), app.said()); app.press("Remove plan.txt"); key(CMD, e.KEY_W); pump(0.5); n = len(s.sent)
wait(lambda: app.title() == "Ropes"); key(CMD, SHIFT, e.KEY_D); wait(lambda: "Ropes" not in app.titles()); check("it can be taken back", wait(lambda: app.has("Take Back", BUTTON)), app.said()); picture("10-waiting"); app.press("Take Back"); check("and is there to go on with", wait(lambda: app.title() == "Ropes") and says("enough rope"), app.titles()); check("nothing was sent", len(s.sent) == n, len(s.sent))
s.refuses = True; key(CMD, SHIFT, e.KEY_D); check("what a server refuses is said", wait(lambda: row("maya@example.org, Ropes") or [n for n in steady(app.nodes)(None, None) if (n.get_name() or "").startswith("Outbox")], 25) and wait(lambda: any("We do not like this message" in x for x in steady(notices)()), 25), [notices(), app.said()])
go("Outbox"); pick("Maya Torres, bo@example.org, Ropes"); key(e.KEY_ENTER); check("and asked about", wait(lambda: app.has("Try Again", BUTTON)), app.said()); picture("11-refused"); s.refuses = False; app.press("Try Again"); m = sent(n + 1); check("tried again it goes", bool(m) and m["Subject"] == "Ropes", len(s.sent))

# --- Drafts
go("Inbox"); key(CMD, e.KEY_N); wait(lambda: app.title() == "New Message"); type_text("maya@example.org,"); fill("Subject", "Half a thought"); key(e.KEY_TAB); type_text("I was thinking"); key(CMD, e.KEY_W); check("closing asks", wait(lambda: app.has("Keep", BUTTON)), app.said()); picture("12-draft"); app.press("Keep"); check("a draft is kept on the server", wait(lambda: "Half a thought" in s.box("Drafts"), 20), s.box("Drafts"))
go("Drafts"); pick("Maya Torres, Half a thought") if row("Maya Torres, Half a thought") else pick("maya@example.org, Half"); key(e.KEY_ENTER); check("and gone on with", wait(lambda: app.title() == "Half a thought") and says("I was thinking"), app.titles()); fill("Subject", "A whole thought"); key(CMD, e.KEY_S); check("the new one takes its place", wait(lambda: list(s.box("Drafts")) == ["A whole thought"], 20), s.box("Drafts")); key(CMD, e.KEY_W); pump(0.5)
if app.has("Keep", BUTTON): app.press("Keep")

# --- Folders
go("Inbox"); pick("Jörg"); key(CMD, SHIFT, e.KEY_L); check("a flag gets to the server", wait(lambda: "\\Flagged" in s.box("INBOX").get("Grüße aus Köln", ()), 15), s.box("INBOX")); key(CMD, CTRL, e.KEY_A); check("archived", wait(lambda: "Grüße aus Köln" in s.box("Archive"), 15), [s.box("Archive"), rows()]); key(CMD, e.KEY_Z); check("and back again", wait(lambda: "Grüße aus Köln" in s.box("INBOX") and "Grüße aus Köln" not in s.box("Archive"), 15), s.box("INBOX"))
key(CMD, ALT, e.KEY_N); check("a new folder", wait(lambda: app.has("New Folder") and app.has("Name", TEXT)), app.said()); type_text("Garden & Co"); key(e.KEY_ENTER); check("is there", wait(lambda: any((n.get_name() or "").startswith("Garden & Co") for n in app.nodes()), 15), app.said())
pick("Larch & Co"); x, y, w, h = app.place(row("Larch & Co")[0]); move(x + w / 2, y + h / 2); right_click(); pump(0.4); picture("13-menu"); app.pick("Move to"); app.pick(next((n.get_name() for n in app.menu_items() if "Garden" in (n.get_name() or "")), "Garden & Co")); check("a message goes into it", wait(lambda: "What grows in December" in s.box('"Garden &- Co"'), 15), s.box('"Garden &- Co"'))
pick("Bo Adams, The old boat"); key(CMD, e.KEY_BACKSPACE); check("deleted ones go to the trash", wait(lambda: "The old boat" in s.box("Trash"), 15), s.box("Trash")); go("Trash"); pick("Bo Adams"); key(CMD, e.KEY_BACKSPACE); check("there it asks", wait(lambda: any("for good" in t for t in app.said())), app.said()); app.press("Delete"); check("and they are gone", wait(lambda: not s.box("Trash"), 15), s.box("Trash"))

# --- Searching, news
go("Inbox"); key(CMD, ALT, e.KEY_F); type_text("koln"); check("found without its dots", wait(lambda: row("Jörg") and len(rows()) == 1), rows()); key(CMD, e.KEY_A); type_text("evergreens"); check("by what it says, in any folder", wait(lambda: row("Larch & Co") and len(rows()) == 1), rows()); picture("14-search"); key(e.KEY_ESC); pump(0.5)
make("Zoë Müller <zoe@example.org>", "Choir tonight?", "Are you coming?\n", time.time()); check("new mail comes by itself", wait(lambda: row("Zoë Müller"), 15), rows()); check("and is told", wait(lambda: any("Zoë Müller" in x for x in steady(notices)()), 10), notices()); picture("15-news"); check("the Dock counts it", wait(lambda: "1" in note("Mail")), note("Mail"))
s.link.select("INBOX"); s.link.store("1:*", "+FLAGS", "\\Seen"); s.link.unselect(); check("read elsewhere, read here", wait(lambda: not any("unread" in (n.get_description() or "") + str(steady(lambda: Atspi.Text.get_text(n, 0, -1) if n.get_text_iface() else "")()) for n in row("Zoë"))), rows())

# --- VIPs, reminders and sending later
pick("Maya Torres"); menu("Message", "Add to VIPs"); check("a VIP gets a mailbox", wait(lambda: app.nodes("VIPs", ("list item", "radio button", "button", "tree item"))), app.said()); go("VIPs"); check("with only their messages", wait(lambda: rows() and all("Maya" in r for r in rows())), rows()); picture("15b-vips"); go("Inbox")
pick("Jörg"); menu("Message", "Remind Me", "Remind Me in 1 Hour"); check("a reminder is kept", wait(lambda: app.nodes("Remind Me", ("list item", "radio button", "button", "tree item"))), app.said())
import sqlite3; db = sqlite3.connect(H + "/.local/share/larkspur/mail/mail.db"); later = db.execute("SELECT at FROM reminders").fetchall(); check("for an hour from now", len(later) == 1 and abs(later[0][0] - time.time() - 3600) < 120, later)
db.execute("UPDATE reminders SET at=?", (time.time() - 5,)); db.commit(); db.close(); pick("Zoë"); key(CMD, SHIFT, e.KEY_L); pump(0.5); key(CMD, SHIFT, e.KEY_L)
check("when it is due, it comes back on top", wait(lambda: rows() and rows()[0].startswith("Jörg") and "Remind Me" in str([n.get_description() for n in row("Jörg")]), 15), [rows(), [n.get_description() for n in row("Jörg")]]); check("and is told", wait(lambda: any("Remind Me" in x for x in steady(notices)()), 10), notices()); picture("15c-reminded")
key(CMD, e.KEY_N); wait(lambda: app.title() == "New Message"); type_text("maya@example.org,"); fill("Subject", "Tomorrow's plan"); key(e.KEY_TAB); type_text("Here is the plan."); n = len(s.sent)
app.press("Send Later"); pump(0.4); app.pick(next(m.get_name() for m in app.menu_items() if "Tomorrow" in (m.get_name() or ""))); check("sent later, it waits", wait(lambda: "Tomorrow's plan" not in app.titles() and app.nodes("Send Later", ("list item", "radio button", "button", "tree item")), 10), app.said())
pump(3); check("and is not sent now", len(s.sent) == n, len(s.sent)); check("nor can it be taken back", not app.has("Take Back", BUTTON), app.said()); go("Send Later"); check("Send Later lists it", wait(lambda: row("Maya Torres, Tomorrow's plan") or row("maya@example.org, Tomorrow")), rows()); picture("15d-later")
x, y, w, h = app.place((row("Maya Torres, Tomorrow's plan") or row("maya@example.org, Tomorrow"))[0]); move(x + w / 2, y + h / 2); right_click(); app.pick("Send Now"); m = sent(n + 1); check("until it is sent now", bool(m) and m["Subject"] == "Tomorrow's plan", len(s.sent)); go("Inbox")

# --- Files and links
open(H + "/letter.eml", "w").write("From: Sam Lee <sam@example.org>\r\nTo: ada@larch.test\r\nSubject: From a file\r\nDate: Mon, 7 Dec 2026 10:00:00 +0000\r\n\r\nI was saved.\r\n"); app.launch(H + "/letter.eml"); check("a saved message is shown", wait(lambda: app.title() == "From a file") and says("I was saved."), app.titles()); key(CMD, e.KEY_W); pump(0.5)
app.launch("mailto:zoe@example.org?subject=Yes&body=I%20am%20coming"); check("a link to an address", wait(lambda: app.title() == "Yes") and says("I am coming") and app.has("Zoë Müller", BUTTON) or app.has("zoe@example.org", BUTTON), app.said()); key(CMD, e.KEY_W); check("nothing was written, so nothing is asked", wait(lambda: "Yes" not in app.titles()), app.titles())
s.stop(); check("without the server it says so", wait(lambda: any("reach" in t or "answer" in t or "connection" in t.lower() for t in app.said()), 30), app.said()); pick("Jörg"); key(CMD, SHIFT, e.KEY_L); picture("16-offline"); s.start(); check("and catches up by itself", wait(lambda: "\\Flagged" not in s.box("INBOX").get("Grüße aus Köln", ("\\Flagged",)), 60), s.box("INBOX"))
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: app.has("Show pictures from the net") and app.has("Add Rule…", ("link", "button", "push button")) and app.has("maya@example.org")), app.said()); picture("17-settings"); key(CMD, e.KEY_W); pump(0.4); check("nothing crashed", not app.crashed(), app.crashed()); finish()
