#!/usr/bin/env python3
"""Extensions of the browser: added from a download, their scripts in pages, messages and ports to the background,
what they keep, their button with its badge and popup, menus, blocking rules, alarms, options and turning off. SHELL_BAR=1."""
import hashlib, http.server, io, json, threading, zipfile
from app_rig import *
app = App("Browser", "Browser", "/tmp/browser-ext-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home
CONFIG, DATA, DOWN = H + "/.config/larkspur", H + "/data", H + "/Downloads"
for d in (CONFIG, DATA, DOWN): os.makedirs(d)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=H + "/.cache", XDG_CONFIG_HOME=H + "/.config", LARKSPUR_WEB_CONSOLE="1", SWIFT_BACKTRACE="enable=yes,color=no,interactive=no", LD_LIBRARY_PATH="/opt/larkspur/lib:/usr/lib/larkspur/webkit/lib")
S = "localhost:8299"
EXT = DATA + "/larkspur/browser/extensions"
def ext_id(name): return "".join(chr(ord("a") + int(c, 16)) for c in hashlib.sha256(("larkspur:" + name).encode()).hexdigest()[:32])

# --- An extension that uses most of what there is
TESTER = {
    "manifest.json": json.dumps({
        "manifest_version": 3, "name": "__MSG_name__", "version": "1.2", "default_locale": "en", "description": "__MSG_about__",
        "permissions": ["storage", "tabs", "scripting", "alarms", "contextMenus", "declarativeNetRequest", "webRequest"],
        "host_permissions": [f"http://{S}/*"],
        "background": {"service_worker": "bg.js"},
        "content_scripts": [{"matches": [f"http://{S}/*"], "exclude_matches": [f"http://{S}/plain*"], "js": ["content.js"], "css": ["content.css"]}],
        "action": {"default_popup": "popup.html", "default_title": "Tester button", "default_icon": {"32": "icon.png"}},
        "options_page": "options.html",
        "web_accessible_resources": [{"resources": ["shared.txt"], "matches": [f"http://{S}/*"]}],
        "declarative_net_request": {"rule_resources": [{"id": "r1", "enabled": True, "path": "rules.json"}]},
    }, indent=1).replace('"description"', '// a comment\n "description"'),
    "_locales/en/messages.json": json.dumps({"name": {"message": "Tester"}, "about": {"message": "Tries everything"}, "greet": {"message": "Hi $WHO$", "placeholders": {"who": {"content": "$1"}}}}),
    "bg.js": """
chrome.runtime.onInstalled.addListener(d => { chrome.storage.local.set({installed: d.reason}); chrome.action.setBadgeText({text: "3"}); chrome.action.setBadgeBackgroundColor({color: "#2060ff"});
  chrome.contextMenus.create({id: "say", title: "Say %s", contexts: ["selection"]}); });
chrome.runtime.onMessage.addListener((m, sender, respond) => {
  if (m.hello) { chrome.storage.local.get({n: 0}).then(({n}) => chrome.storage.local.set({n: n + 1}).then(() => respond({answer: chrome.i18n.getMessage("greet", "you") + " " + (n + 1) + " " + (sender.tab ? new URL(sender.tab.url).pathname : "?")}))); return true; }
  if (m.alarm) { chrome.alarms.create("tick", {delayInMinutes: 0.01}); respond("set"); }
});
chrome.runtime.onConnect.addListener(port => port.onMessage.addListener(m => port.postMessage("echo " + m)));
chrome.alarms.onAlarm.addListener(a => chrome.storage.local.set({alarm: a.name}));
chrome.contextMenus.onClicked.addListener((info, tab) => chrome.scripting.executeScript({target: {tabId: tab.id}, func: t => { document.title = "Menu " + t; return 7; }, args: [info.selectionText]}));
chrome.tabs.onUpdated.addListener((id, change, tab) => { if (change.status === "complete" && tab.url && tab.url.endsWith("/watched"))
  chrome.scripting.executeScript({target: {tabId: id}, func: () => document.title}).then(r => chrome.scripting.executeScript({target: {tabId: id}, func: t => document.title = "Watched " + t, args: [r[0].result]})); });
""",
    "content.js": """
document.documentElement.dataset.tester = "here";
if (location.pathname === "/hello") chrome.runtime.sendMessage({hello: 1}).then(r => document.title = "Ext " + r.answer);
if (location.pathname === "/port") { const p = chrome.runtime.connect({name: "x"}); p.onMessage.addListener(m => document.title = m); p.postMessage("ping"); }
if (location.pathname === "/kept") chrome.storage.local.get(null).then(all => document.title = "Kept " + all.installed + " " + all.n + " " + (typeof chrome.tabs));
if (location.pathname === "/alarm") { chrome.storage.onChanged.addListener(c => { if (c.alarm) document.title = "Alarm " + c.alarm.newValue; }); chrome.runtime.sendMessage({alarm: 1}); }
""",
    "content.css": "h1 { color: rgb(1, 2, 3) !important }",
    "popup.html": "<!doctype html><title>Popup</title><body style='width:260px;height:90px;margin:0;background:#fd8'><p id=p>Popup</p><script src=popup.js></script>",
    "popup.js": "chrome.tabs.query({active: true, currentWindow: true}).then(([t]) => chrome.scripting.executeScript({target: {tabId: t.id}, func: () => document.title = 'From popup'}));",
    "options.html": "<!doctype html><title>Options</title><script src=options.js></script>",
    "options.js": "chrome.storage.local.get('installed').then(v => document.title = 'Options ' + v.installed + ' ' + chrome.runtime.id.length);",
    "shared.txt": "shared words", "secret.txt": "secret words",
    "rules.json": json.dumps([{"id": 1, "priority": 1, "action": {"type": "block"}, "condition": {"urlFilter": "/blocked.js", "resourceTypes": ["script"]}},
                              {"id": 2, "priority": 2, "action": {"type": "allow"}, "condition": {"urlFilter": "/blocked.js?ok", "resourceTypes": ["script"]}}]),
}
def png(color):
    import struct, zlib
    raw = b"".join(b"\0" + bytes(color) * 32 for _ in range(32))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
def package(files, top=""):
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        for name, text in files.items(): z.writestr(top + name, text)
        z.writestr(top + "icon.png", png((230, 90, 40)))
    return out.getvalue()
XPI = package(TESTER, "tester/")
# Chrome's own kind: a header of version 3 before the zip.
SECOND = {"manifest.json": json.dumps({"manifest_version": 2, "name": "Second", "version": "0.1", "permissions": ["https://example.org/*"], "content_scripts": [{"matches": ["<all_urls>"], "js": ["c.js"]}]}), "c.js": "addEventListener('load', () => setTimeout(() => document.title += ' second', 500));"}
CRX = b"Cr24" + (3).to_bytes(4, "little") + (4).to_bytes(4, "little") + b"\0\0\0\0" + package(SECOND)

PAGES = {
    "/hello": "<title>Hello</title><h1>Hello</h1>", "/port": "<title>Port</title>", "/kept": "<title>Kept</title>", "/alarm": "<title>Waiting</title>",
    "/styled": "<title>Styled</title><h1>Head</h1><script>addEventListener('load',()=>document.title='Color '+getComputedStyle(document.querySelector('h1')).color+' '+(document.documentElement.dataset.tester||'none'))</script>",
    "/plain": "<title>Plain</title><h1>Head</h1><script>addEventListener('load',()=>setTimeout(()=>document.title='Plain '+(document.documentElement.dataset.tester||'none'),300))</script>",
    "/blocked": "<title>?</title><script>let n=0;const s=t=>{n++;if(n==2)document.title=t.join(' ')};const r=[];for(const q of ['','?ok']){const e=document.createElement('script');e.src='/blocked.js'+q;e.onload=()=>{r.push('loaded'+q);s(r)};e.onerror=()=>{r.push('blocked'+q);s(r)};document.head.append(e)}</script>",
    "/blocked.js": "", "/watched": "<title>Seen</title>",
    "/words": "<title>Words</title><p style='font-size:40px;margin:30px'>river mill</p>",
    "/tester.xpi": None, "/second.crx": None,
}
asked = []
class Site(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        path = self.path.split("?")[0]; asked.append(self.path)
        if path in ("/tester.xpi", "/second.crx"):
            data = XPI if path == "/tester.xpi" else CRX
            self.send_response(200); self.send_header("Content-Type", "application/x-xpinstall" if path.endswith("xpi") else "application/x-chrome-extension"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        if path == "/shared":
            body = f"<title>?</title><script>Promise.all(['shared.txt','secret.txt'].map(f=>fetch('larkspur-extension://{ext_id('__MSG_name__')}/'+f).then(r=>r.text()).catch(()=>'no'))).then(r=>document.title=r.join(' / '))</script>"
        else: body = PAGES.get(path)
        kind = "text/javascript" if path.endswith(".js") else "text/html; charset=utf-8"
        data = (body if path.endswith(".js") else "<!doctype html>" + (body or "<title>Missing</title>")).encode()
        self.send_response(200 if body is not None else 404); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
site = http.server.ThreadingHTTPServer(("127.0.0.1", 8299), Site); threading.Thread(target=site.serve_forever, daemon=True).start()

def titled(t, seconds=8): return wait(lambda: app.title() == t, seconds)
def go(address): key(CMD, e.KEY_L); pump(0.3); type_text(address); key(e.KEY_ENTER); pump(0.4)
def frame(): return app.frames()[-1]
def state():
    try: return json.load(open(EXT + "/state.json"))
    except (OSError, ValueError): return {}
TID = ext_id("__MSG_name__")

app.launch(); check("a window", wait(lambda: app.title() == "New Tab", 15), app.titles()); settle()
check("no extension buttons at first", not app.has("Tester button"), app.said())

# --- Added from a download
go(S + "/tester.xpi"); check("a downloaded extension is offered", wait(lambda: app.has("Add “Tester”?"), 10), app.said()[-10:])
check("with what it may do, and what is missing here", any("Read and change what you see and enter on localhost" in s and "webRequest" in s for s in app.said()), app.said()[-6:])
pump(0.4); shot("ask"); app.press("Add Extension")
check("it is added", wait(lambda: state().get(TID, {}).get("isEnabled") is True), state())
check("in a folder of its own", os.path.isfile(f"{EXT}/{TID}/manifest.json") and os.path.isfile(f"{EXT}/{TID}/bg.js"), os.listdir(EXT))
check("its button is in the toolbar", wait(lambda: app.has("Tester button")), app.said()); pump(1.2); shot("button")

# --- In pages
go(S + "/styled"); check("its style and script are in the page", titled("Color rgb(1, 2, 3) here"), app.title())
go(S + "/plain"); check("but not where it is left out", titled("Plain none"), app.title())
go(S + "/hello"); check("a message to the background is answered, with its words", titled("Ext Hi you 1 /hello"), app.title())
key(CMD, e.KEY_R); check("and what it keeps grows", titled("Ext Hi you 2 /hello"), app.title())
go(S + "/port"); check("ports go both ways", titled("echo ping"), app.title())
go(S + "/kept"); check("content scripts read what is kept, and have no tabs", titled("Kept install 2 undefined"), app.title())
go(S + "/alarm"); check("an alarm rings and is heard in the page, after half a minute at the least", titled("Alarm tick", 45), app.title())
go(S + "/blocked"); check("its rules block, and allow", titled("blocked loaded?ok") or titled("loaded?ok blocked"), app.title())
check("what is blocked is never asked for", "/blocked.js" not in asked and "/blocked.js?ok" in asked, [a for a in asked if "blocked" in a])
go(S + "/shared"); check("sites get only the files it shares", titled("shared words / no"), app.title())
go(S + "/watched"); check("it hears of tabs and runs scripts in them", titled("Watched Seen"), app.title())

# --- Its button
go(S + "/hello"); titled("Ext Hi you 3 /hello"); app.press("Tester button"); check("its popup acts on the tab", titled("From popup"), app.title()); pump(0.8); shot("popup")
from PIL import Image
def popup_size():
    """The yellow of the popup's page, below its button, and how far it goes."""
    img = Image.open(OUT + "/popup.png").convert("RGB"); w, h = img.size; scale = w / 1280
    yellow = [(x, y) for y in range(0, h, 2) for x in range(w // 2, w, 2) if all(abs(a - b) < 8 for a, b in zip(img.getpixel((x, y)), (255, 221, 136)))]
    if not yellow: return (0, 0)
    xs, ys = [p[0] for p in yellow], [p[1] for p in yellow]; return ((max(xs) - min(xs)) / scale, (max(ys) - min(ys)) / scale)
size = popup_size(); check("the popup is as large as its page asks", abs(size[0] - 260) < 12 and 90 <= size[1] < 125, size); key(e.KEY_ESC); pump(0.4)

# --- Its menu
go(S + "/words"); titled("Words"); f = frame(); x, y = f[0] + 60, f[1] + 52 + 50; click(x, y, times=2); pump(0.3); right_click(); check("its menu item has the words", wait(lambda: any(n.get_name() == "Say river" for n in app.menu_items())), [n.get_name() for n in app.menu_items()]); shot("menu")
app.pick("Say river"); check("and runs in the page", titled("Menu river"), app.title())

# --- Options and settings
key(CMD, e.KEY_COMMA); wait(lambda: app.has("Opens with")); app.press("Extensions", ("radio button",)); check("settings list it", wait(lambda: any(s.startswith("Tester  1.2") for s in app.said())), app.said()); pump(0.4); shot("settings")
app.press("Options"); check("its options page opens in a tab and uses its API", wait(lambda: app.title() == "Options install 32" or "Options install 32" in app.titles(), 8), app.titles())
key(CMD, e.KEY_W); pump(0.4)

# --- A second one, from Chrome's kind of file; none in private windows
go(S + "/second.crx"); check("a file of Chrome is offered too", wait(lambda: app.has("Add “Second”?"), 10), app.said()[-6:]); app.press("Add Extension")
SID = ext_id("Second"); check("and added", wait(lambda: SID in state()), state())
go(S + "/hello"); check("both work at once", wait(lambda: app.title() == "Ext Hi you 4 /hello second", 8), app.title())
key(CMD, SHIFT, e.KEY_N); wait(lambda: app.has("Private Window")); pump(0.4); go(S + "/styled"); check("private windows have no extensions", titled("Color rgb(0, 0, 0) none"), app.title()); key(CMD, e.KEY_W); pump(0.5)

# --- Off and on, and gone
key(CMD, e.KEY_COMMA); wait(lambda: app.has("Use Tester")); app.press("Use Tester", ("toggle button", "check box", "switch")); check("turned off", wait(lambda: state()[TID]["isEnabled"] is False) and wait(lambda: not app.has("Tester button")), state()[TID])
key(CMD, e.KEY_W); pump(0.3); go(S + "/styled"); check("then it does nothing", titled("Color rgb(0, 0, 0) none"), app.title())
key(CMD, e.KEY_Q); check("it ends", wait(lambda: not app.frames())); pump(0.8)
s = state(); s[TID]["isEnabled"] = True; json.dump(s, open(EXT + "/state.json", "w"))
app.launch(); wait(lambda: app.frames(), 15); settle(); go(S + "/kept"); check("the next time it starts again and keeps what it kept", titled("Kept install 4 undefined"), app.title())
key(CMD, e.KEY_COMMA); wait(lambda: app.has("Use Tester")); app.press("Extensions", ("radio button",)); pump(0.3)
[b for b in app.nodes("Remove…", BUTTON)][0].do_action(0); check("removing asks", wait(lambda: app.has("Do you want to remove “Second”?") or app.has("Do you want to remove “Tester”?")), app.said()[-5:]); app.press("Remove")
check("and removes it with what it kept", wait(lambda: len(state()) == 1), state())
key(CMD, e.KEY_Q); wait(lambda: not app.frames())
check("nothing crashed", not app.crashed(), app.crashed()[:3])
finish()
