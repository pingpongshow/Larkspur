#!/usr/bin/env python3
"""Accounts on a server: added in Settings, kept the same by the service, used in the Calendar. With a real server, radicale. SHELL_BAR=1."""
import base64, datetime as dt, shutil, signal, urllib.request, urllib.error
import settings_rig
from settings_rig import *
from app_rig import App, TEXT, BUTTON, role
H = "/tmp/accounts-home"; shutil.rmtree(H, ignore_errors=True); os.makedirs(H + "/store"); PORT = 5299; URL = f"http://localhost:{PORT}"; BOOKS = "/tmp/shell/data/larkspur/books"
started = []; atexit.register(lambda: [p.kill() for p in started]); atexit.register(lambda: subprocess.run(["systemctl", "--user", "restart", "gnome-keyring-daemon"], stderr=subprocess.DEVNULL))
open(H + "/users", "w").write("maya:lavender\n"); open(H + "/config", "w").write(f"[server]\nhosts = localhost:{PORT}\n[auth]\ntype = htpasswd\nhtpasswd_filename = {H}/users\nhtpasswd_encryption = plain\ndelay = 0\n[storage]\nfilesystem_folder = {H}/store\n[logging]\nlevel = warning\n")
def server(): started.append(subprocess.Popen(["python3", "-m", "radicale", "--config", H + "/config"], stdout=open(H + "/server.log", "a"), stderr=subprocess.STDOUT)); return started[-1]
def ask(method, path, body=None, kind="text/calendar", user="maya:lavender"):
    r = urllib.request.Request(URL + path, body and body.encode(), {"Authorization": "Basic " + base64.b64encode(user.encode()).decode(), "Content-Type": kind}, method=method)
    try:
        with urllib.request.urlopen(r, timeout=5) as a: return a.status, a.read().decode()
    except urllib.error.HTTPError as x: return x.code, ""
    except OSError: return 0, ""
radicale = server(); check("a server", wait(lambda: ask("GET", "/.web")[0], 15), open(H + "/server.log").read())
today = dt.date.today()
def ics(uid, title, hour): return f"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:x\r\nBEGIN:VEVENT\r\nUID:{uid}\r\nDTSTAMP:20260101T000000Z\r\nDTSTART:{today:%Y%m%d}T{hour:02}0000\r\nDTEND:{today:%Y%m%d}T{hour + 1:02}0000\r\nSUMMARY:{title}\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
def make(path, name, kind): return ask("MKCOL", path, f'<?xml version="1.0"?><mkcol xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:R="urn:ietf:params:xml:ns:carddav" xmlns:A="http://apple.com/ns/ical/"><set><prop><resourcetype><collection/>{kind}</resourcetype><displayname>{name}</displayname></prop></set></mkcol>', "application/xml")[0]
check("with a calendar", make("/maya/plans/", "Plans", "<C:calendar/>") == 201); check("and contacts", make("/maya/people/", "People", "<R:addressbook/>") == 201)
check("an event there", ask("PUT", "/maya/plans/picnic.ics", ics("picnic", "Picnic", 12))[0] == 201); check("and somebody", ask("PUT", "/maya/people/sam.vcf", "BEGIN:VCARD\r\nVERSION:3.0\r\nUID:sam\r\nFN:Sam Lee\r\nN:Lee;Sam;;;\r\nEND:VCARD\r\n", "text/vcard")[0] == 201)

# A keyring of its own, open as after a login.
env = {**os.environ, "HOME": H, "XDG_DATA_HOME": H + "/data"}; subprocess.run(["systemctl", "--user", "stop", "gnome-keyring-daemon.service"], stderr=subprocess.DEVNULL)
ring = subprocess.Popen(["gnome-keyring-daemon", "--replace", "--unlock", "--foreground", "--components=secrets", "--control-directory", H + "/ring"], env=env, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=open(H + "/ring.log", "w")); ring.stdin.write(b"test"); ring.stdin.close(); started.append(ring); time.sleep(1.5)
subprocess.run(["systemctl", "--user", "stop", "larkspur-books"], stderr=subprocess.DEVNULL)
senv = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CONFIG_HOME": "/tmp/shell/config", "XDG_DATA_HOME": "/tmp/shell/data"}
service = subprocess.Popen([os.path.expanduser("~/larkspur/data/.build/release/larkspur-books")], env=senv, stdout=open("/tmp/books.log", "w"), stderr=subprocess.STDOUT); started.append(service); time.sleep(1)

# --- Adding it
start_settings("accounts"); check("the page", wait(lambda: "Other Server" in texts()), texts()); check("nothing there yet", "Accounts" not in texts(), texts()); shot("1-page")
cal_nodes = lambda: [n for n in all_nodes() if role(n) in TEXT + ("password text",)]
do("Other Server"); check("it asks for three things", wait(lambda: len([n for n in cal_nodes() if n.get_name() in ("Server", "User Name", "Password")]) == 3), texts()); settle(); pump(0.3)
type_text(URL); key(e.KEY_TAB); type_text("maya"); key(e.KEY_TAB); type_text("wrong"); settle(); shot("2-add"); key(e.KEY_ENTER)
check("a wrong password is told", wait(lambda: any("password is not right" in t for t in texts()), 15), texts()); settle(); pump(0.3); shot("3-wrong"); type_text("lavender"); key(e.KEY_ENTER)
accounts = lambda: file("accounts").get("accounts", []); check("with the right one it is added", wait(lambda: len(accounts()) == 1, 15), texts()); a = (accounts() or [{}])[0]; check("with both", a.get("calendars") and a.get("contacts"), a); check("without the password in the file", "lavender" not in open(f"{CONFIG}/accounts.json").read())
kept = subprocess.run(["secret-tool", "lookup", "application", "larkspur", "account", a.get("id", "")], capture_output=True, text=True).stdout; check("but in the keyring", kept == "lavender", kept)
def book(name):
    for b in os.listdir(BOOKS):
        try: i = json.load(open(f"{BOOKS}/{b}/about.json"))
        except (OSError, ValueError): continue
        if i["name"] == name and not i.get("isDeleted"): return f"{BOOKS}/{b}"
def mine(name): b = book(name); return sorted(f for f in os.listdir(b) if not f.startswith(".") and f != "about.json") if b else []
check("the service fetches what is there", wait(lambda: mine("Plans") == ["picnic.ics"] and mine("People") == ["sam.vcf"], 20), (os.listdir(BOOKS), open("/tmp/books.log").read())); check("and says when", wait(lambda: any("up to date" in t for t in texts()), 10), texts()); settle(); pump(0.4); shot("4-added")

# --- Used by the Calendar
def to(name):
    """Between the two apps."""
    if next((w[5] for w in reversed(windows()) if w[4] not in ("hidden", "minimized")), "") != name: key(CMD, e.KEY_TAB); pump(0.8); settle()
def options(): to("Settings"); do("Options for localhost"); settle(); pump(0.3)
sets = App("Settings", "Settings", "/tmp/accounts-settings")
def calendar(): to("Calendar")
cal = App("Calendar", "Calendar", "/tmp/accounts-calendar"); cal.env.update(XDG_CONFIG_HOME="/tmp/shell/config", XDG_DATA_HOME="/tmp/shell/data", LANG="en_US.UTF-8"); os.makedirs(cal.home, exist_ok=True)
run = cal.launch(); chips = lambda part: [n for n in cal.nodes(None, BUTTON) if n.get_name().startswith(part)]
check("the Calendar has it", wait(lambda: chips("Picnic"), 12), cal.said()); chips("Picnic")[0].do_action(0); pump(0.6); settle(); key(CMD, e.KEY_A); type_text("Picnic by the lake"); key(e.KEY_ENTER)
check("a change goes to the server", wait(lambda: "SUMMARY:Picnic by the lake" in ask("GET", "/maya/plans/picnic.ics")[1], 15), ask("GET", "/maya/plans/picnic.ics")[1])
ask("PUT", "/maya/plans/swim.ics", ics("swim", "Swimming", 8)); options(); settle(); pump(0.3); shot("5-options"); sets.pick("Refresh Now"); check("a new one comes from there", wait(lambda: chips("Swimming"), 15), cal.said())
calendar(); chips("Swimming")[0].do_action(0); pump(0.6); settle(); cal.press("Delete"); check("deleted there too", wait(lambda: ask("GET", "/maya/plans/swim.ics")[0] == 404, 15))
# Without the server: changes wait for it.
radicale.terminate(); radicale.wait(); calendar(); chips("Picnic")[0].do_action(0); pump(0.6); settle(); key(CMD, e.KEY_A); type_text("Picnic at home"); key(e.KEY_ENTER); check("while the server is away that is told", wait(lambda: any("does not answer" in t for t in texts()), 15), texts()); settle(); pump(0.3); shot("6-away")
server(); wait(lambda: ask("GET", "/.web")[0], 10); options(); pump(0.3); sets.pick("Refresh Now"); check("once it is back it gets the change", wait(lambda: "SUMMARY:Picnic at home" in ask("GET", "/maya/plans/picnic.ics")[1], 15), ask("GET", "/maya/plans/picnic.ics")[1]); check("and all is well", wait(lambda: not any("does not answer" in t for t in texts()), 10), texts())

# --- Less, and nothing of it
options(); pump(0.3); sets.pick("Contacts"); check("it asks first", wait(lambda: "Stop Using" in texts()), texts()); do("Stop Using", role=None); check("the contacts are gone here", wait(lambda: not book("People"))); check("and still there", ask("GET", "/maya/people/sam.vcf")[0] == 200)
options(); pump(0.3); sets.pick("Remove Account…"); check("removing it asks too", wait(lambda: "Remove" in texts()), texts()); settle(); pump(0.2); shot("7-remove"); do("Remove"); check("all of it is gone here", wait(lambda: not accounts() and not book("Plans")), accounts()); check("and all is on the server", ask("GET", "/maya/plans/picnic.ics")[0] == 200)
check("the password too", wait(lambda: not subprocess.run(["secret-tool", "lookup", "application", "larkspur", "account", a.get("id", "")], capture_output=True, text=True).stdout)); check("what was here before stays", book("Home") and book("Reminders") and book("Contacts"), os.listdir(BOOKS))
check("the service is well", service.poll() is None and "rash" not in open("/tmp/books.log").read(), open("/tmp/books.log").read()); run.terminate(); finish()
