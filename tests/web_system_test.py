#!/usr/bin/env python3
"""Our browser and the rest of the system: notifications of sites, bookmarks from and to other browsers, which browser opens links. SHELL_BAR=1 STATUS=1."""
import http.server, threading
from app_rig import *
app = App("Browser", "Browser", "/tmp/browser-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home
CONFIG, DATA, DOWN = H + "/.config", H + "/data", H + "/Downloads"
for d in (CONFIG + "/larkspur", DATA, DOWN): os.makedirs(d)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=H + "/.cache", LD_LIBRARY_PATH="/opt/larkspur/lib:/usr/lib/larkspur/webkit/lib")
PAGES = {
    "/notes": "<title>Notes</title><script>addEventListener('keydown',async e=>{if(e.key=='a')document.title='Asked '+await Notification.requestPermission();if(e.key=='n'){const n=new Notification('New <b>message</b>',{body:'From Ada & Bob'});n.onclick=()=>document.title='Pressed'}if(e.key=='s'){const n=new Notification('Short one');setTimeout(()=>n.close(),2500)}})</script><h1>Notes</h1>",
    "/second": "<title>Second</title><h1>Second</h1>"}
class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        page = PAGES.get(self.path); self.send_response(200 if page else 404); self.send_header("Content-Type", "text/html; charset=utf-8"); self.end_headers(); self.wfile.write((page or "").encode())
    def log_message(self, *a): pass
threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", 8199), Site).serve_forever, daemon=True).start()
S = "localhost:8199"
def titled(t, seconds=8): return wait(lambda: app.title() == t, seconds)
def go(address): key(CMD, e.KEY_L); pump(0.3); type_text(address); key(e.KEY_ENTER); pump(0.4)
def tap(x, y): f = app.frames()[-1]; click(f[0] + x, f[1] + 52 + y); pump(0.2)
@steady
def banners(): return [n for a in children(Atspi.get_desktop(0)) for w in children(a) if w.get_name() == "Notifications" for n in everything(w) if role(n) == "list item"]
def menu(title, item):
    """Something in the menu bar of the desktop."""
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == title).do_action(0)
    wait(lambda: any(item in items(m) for m in menus())); settle(); next(n for m in menus() for n in children(m) if n.get_name() == item).do_action(0); pump(0.3)

os.makedirs(DATA + "/applications"); shutil.copy(os.path.expanduser("~/larkspur/image/session/files/org.larkspur.Browser.desktop"), DATA + "/applications/")
# Another one is in use until then.
open(DATA + "/applications/other.desktop", "w").write("[Desktop Entry]\nType=Application\nName=Other\nExec=/usr/bin/true %U\nMimeType=x-scheme-handler/http;x-scheme-handler/https;text/html;\n")
open(CONFIG + "/mimeapps.list", "w").write("[Default Applications]\n" + "".join(f"{k}=other.desktop\n" for k in ("x-scheme-handler/http", "x-scheme-handler/https", "text/html")))
app.launch(S + "/notes"); check("a page", titled("Notes"), app.title()); tap(300, 300)
# --- Notifications
key(e.KEY_A); check("a site has to ask", wait(lambda: app.has("Don’t Allow", BUTTON)), app.said()); shot("ask"); app.press("Allow"); check("and may then", titled("Asked granted"), app.title())
key(e.KEY_N); check("it is shown", wait(banners), None); shot("banner"); said = " ".join(f"{n.get_name()} {n.get_description()}" for n in banners()); check("with its words as they are, and whose it is", "New <b>message</b>" in said and "From Ada & Bob" in said and "localhost" in said, said)
key(CMD, e.KEY_T); pump(0.4); type_text(S + "/second"); key(e.KEY_ENTER); titled("Second")
if banners(): banners()[0].do_action(0)
check("a click on it leads to the page", wait(lambda: app.title() == "Pressed"), app.title())
wait(lambda: not banners())
key(e.KEY_S); check("one that the page takes back", wait(banners), None); check("goes away", wait(lambda: not banners(), 4), None)

# --- Links of other apps
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: app.has("Opens with")), app.said()); listed = CONFIG + "/mimeapps.list"
check("another is used for links", app.has("Use for Links", BUTTON)); app.press("Use for Links")
check("it is used for links", wait(lambda: app.has("Is used for links")), app.said()); check("which other apps find", "x-scheme-handler/https=org.larkspur.Browser.desktop" in (open(listed).read() if os.path.exists(listed) else ""), listed); shot("links"); key(CMD, e.KEY_W); pump(0.4)

# --- Bookmarks of other browsers
open(DOWN + "/old.html", "w").write('<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<DL><p>\n<DT><H3>News &amp; More</H3>\n<DL><p>\n<DT><A HREF="http://localhost:8199/second">The Second</A>\n</DL><p>\n</DL><p>\n')
menu("File", "Import Bookmarks…"); check("a dialog to find them", wait(lambda: app.in_dialog("Cancel"), 10)); settle(); pump(0.5)
key(CMD, SHIFT, e.KEY_G); pump(0.5); key(CMD, e.KEY_A); type_text(DOWN); key(e.KEY_ENTER); pump(0.9); settle(); shot("import")
file = next((n for n in app.in_dialog("old.html")), None) or next((n for a in app.all(("Files", "Home")) for w in children(a) for n in everything(w) if n.get_name().startswith("old.html")), None)
check("the file is there", file is not None)
if file: file.do_action(0); pump(0.3); key(e.KEY_ENTER); pump(0.8)
KEPT = CONFIG + "/larkspur/bookmarks.json"
def words(): return "".join(open(os.path.join(d, f), errors="replace").read() for d, _, fs in os.walk(H) for f in fs if f.lower().startswith("bookmarks") and f.endswith(".json"))
check("they are taken over", wait(lambda: "The Second" in words() and "News & More" in words()), words()[:300])
menu("File", "Export Bookmarks…"); app.answer_dialog(H + "/Downloads/mine.html"); out = DOWN + "/mine.html"
check("and can be given on", wait(lambda: os.path.exists(out) and "The Second" in open(out).read() and "News &amp; More" in open(out).read()), os.listdir(DOWN))
check("nothing crashed", not app.crashed(), app.crashed()[:3])
finish()
