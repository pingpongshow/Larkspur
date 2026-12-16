#!/usr/bin/env python3
"""Our browser as today's Safari: pinned tabs, tabs in the sidebar, the Favorites bar, the start page made one's own, hidden items, dark sites, tabs that close by themselves, sites as apps in the Dock. SHELL_BAR=1; LARKSPUR_APPEARANCE=dark for the dark sites."""
import http.server, threading
from app_rig import *
app = App("Browser", "Browser", "/tmp/browser-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home
CONFIG, DATA = H + "/.config/larkspur", H + "/data"
for d in (CONFIG, DATA, H + "/Pictures"): os.makedirs(d)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=H + "/.cache", SWIFT_BACKTRACE="enable=yes,color=no,interactive=no", LD_LIBRARY_PATH="/opt/larkspur/lib:/usr/lib/larkspur/webkit/lib")
DARK = os.environ.get("LARKSPUR_APPEARANCE") == "dark"
PAGES = {
    "/": "<title>First</title><meta name=theme-color content='#2e7d32'><h1>First page</h1><div id=ad style='position:fixed;left:20px;top:120px;width:300px;height:80px;background:#fc0'>Buy now</div>"
         "<a href=/second style='position:fixed;left:20px;top:240px'>second</a><a href='http://127.0.0.1:8199/third' style='position:fixed;left:20px;top:280px'>elsewhere</a>"
         "<script>setInterval(()=>{const a=document.getElementById('ad'),t=a&&a.offsetHeight?'First':'First, plain';if(document.title!=t)document.title=t},150)</script>",
    "/second": "<title>Second</title><h1>Second page</h1>", "/third": "<title>Third</title><h1>Third page</h1>",
    "/light": "<title>Light</title><body style='background:#fff;color:#000'><h1>Mostly white</h1><p>Words on white.</p><script>setInterval(()=>{const t='Light '+getComputedStyle(document.documentElement).filter.includes('invert');if(document.title!=t)document.title=t},150)</script>",
}
class Site(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = PAGES.get(self.path.split("?")[0]); self.send_response(200 if body else 404); self.send_header("Content-Type", "text/html; charset=utf-8"); data = ("<!doctype html>" + (body or "<title>Missing</title>")).encode()
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", 8199), Site).serve_forever, daemon=True).start()
S = "localhost:8199"

def titled(t, seconds=8): return wait(lambda: app.title() == t, seconds)
def go(address): key(CMD, e.KEY_L); pump(0.3); type_text(address); key(e.KEY_ENTER); pump(0.4)
def frame(): return app.frames()[-1]
def tabs(): return [n.get_name() for n in app.nodes(None, ("page tab",))]
def pinned(): return [n.get_name() for n in app.nodes(None, ("page tab",)) if n.get_description() == "Pinned"]
def stored(name):
    try: return json.load(open(CONFIG + "/" + name))
    except (OSError, ValueError): return {}
def tap(x, y): f = frame(); click(f[0] + x, f[1] + y); pump(0.2)
def in_page(n):
    """Where something of the page is: below the toolbar, the Favorites bar and the tabs."""
    f = frame(); top = 52 + (36 if tabs() else 0) + (30 if app.has("Favorites Bar", ("tool bar",)) else 0); return f[0] + n[0], f[1] + top + n[1]
def nodes(name=None, kinds=None, inside=None):
    """As the rig's, but a page that WebKit already dropped is passed over."""
    found = []
    for w in ([inside] if inside else app.tops()):
        try: found += [n for n in everything(w) if (name is None or n.get_name() == name) and (kinds is None or role(n) in kinds)]
        except Exception: pass
    return found
app.nodes = nodes
def popup(name):
    """Something in a menu that the app shows."""
    if not wait(lambda: any(n.get_name() == name for n in app.menu_items())): return check(f"the menu has {name}", False, [n.get_name() for n in app.menu_items()])
    next(n for n in reversed(app.menu_items()) if n.get_name() == name).do_action(0); pump(0.4)
def menu(title, item):
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == title).do_action(0)
    if not wait(lambda: any(n.get_name() == item for m in menus() for n in children(m))): key(e.KEY_ESC); return check(f"the menu {title} has {item}", False, [n.get_name() for m in menus() for n in children(m)])
    settle(); next(n for m in menus() for n in children(m) if n.get_name() == item).do_action(0); pump(0.4)
def menus(): return [n for n in everything(shell()) if role(n) == "menu"]
def items(title):
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == title).do_action(0)
    wait(menus); settle(); found = [n.get_name() for m in menus() for n in children(m)]; key(e.KEY_ESC); pump(0.3); return found

app.launch(S + "/"); check("a page", titled("First", 15), app.title()); settle()
check("the bar takes the page's colour, and one tab has no row", not tabs(), tabs()); shot("color")
key(CMD, e.KEY_T); pump(0.4); type_text(S + "/second"); key(e.KEY_ENTER); check("two tabs", wait(lambda: tabs() == ["First", "Second"]), tabs())

# --- Pinned tabs
menu("Window", "Pin Tab"); check("a pinned tab comes first", wait(lambda: tabs() == ["Second", "First"]) and pinned() == ["Second"], (tabs(), pinned())); pump(0.4); shot("pinned")
WINDOWS = DATA + "/larkspur/browser/windows.json"
check("and is kept so", wait(lambda: os.path.exists(WINDOWS) and '"isPinned":true' in open(WINDOWS).read().replace(" ", ""), 5), open(WINDOWS).read()[:300] if os.path.exists(WINDOWS) else None)
key(CMD, SHIFT, e.KEY_RIGHTBRACE); titled("First"); click(*in_page((60, 285))); check("a link to another site from an unpinned tab stays there", titled("Third"), app.title()); key(CMD, e.KEY_LEFTBRACE); titled("First", 10)
key(CMD, SHIFT, e.KEY_LEFTBRACE); titled("Second"); go("127.0.0.1:8199/third"); titled("Third")
check("one can still type where a pinned tab goes", pinned() == ["Third"], (tabs(), pinned()))
key(CMD, e.KEY_LEFTBRACE); titled("Second"); key(CMD, e.KEY_W); check("a pinned tab closes only when asked", wait(lambda: tabs() == ["First"] or not tabs()), tabs())
check("what closed is in History", "Recently Closed" in items("History"))
key(CMD, SHIFT, e.KEY_T); check("and comes back pinned", wait(lambda: pinned() == ["Second"]), (tabs(), pinned()))

# --- Tabs in the sidebar
menu("View", "Show Tabs in Sidebar"); check("tabs are in the sidebar", wait(lambda: app.has("Tab Groups")) and wait(lambda: tabs() == ["Second", "First"]), (tabs(), app.said()[-20:])); pump(0.6); shot("sidebar-tabs")
check("it is kept", stored("browser.json").get("tabsInSidebar") is True, stored("browser.json"))
app.press("New Tab", BUTTON); check("a new tab from there", wait(lambda: len(tabs()) == 3) and titled("New Tab"), tabs()); key(CMD, e.KEY_W); wait(lambda: len(tabs()) == 2)
menu("View", "Show Tabs Above the Page"); check("and above the page again", wait(lambda: not app.has("Tab Groups")) and wait(lambda: tabs() == ["Second", "First"]), tabs())

# --- The Favorites bar
key(CMD, SHIFT, e.KEY_B); check("the Favorites bar says what it is for", wait(lambda: app.has("Favorites are shown here. Add one with Command-D.")), app.said()[-12:])
app.press("First", ("page tab",)); check("a tab chosen", titled("First"), (app.title(), tabs())); key(CMD, e.KEY_D); pump(0.6); key(e.KEY_ENTER); check("a favourite is on it", wait(lambda: app.has("First", BUTTON)), app.said()[-12:]); pump(0.4); shot("favorites-bar")
go(S + "/second"); titled("Second"); app.press("First", BUTTON); check("and opens", titled("First"), app.title())
check("the bar stays shown", stored("browser.json").get("showsFavoritesBar") is True)

# --- Hiding distracting items
app.press("Page Menu"); popup("Hide Distracting Items…"); pump(1.6)
move(*in_page((150, 160))); pump(0.8); shot("hide-pick"); click(*in_page((150, 160))); check("it goes at once", titled("First, plain"), app.title()); key(e.KEY_ESC); pump(0.3)
def hidden(): return (stored("browser-sites.json").get("sites") or {}).get(S, {}).get("hidden") or []
check("and is remembered for the site", wait(lambda: hidden() == ["#ad"]), stored("browser-sites.json"))
key(CMD, e.KEY_R); check("so it stays away", wait(lambda: app.title() == "First, plain"), app.title())
app.press("Page Menu"); popup("Show Hidden Items"); check("until shown again", wait(lambda: not hidden()) and titled("First"), (app.title(), stored("browser-sites.json")))

# --- Dark sites
if DARK:
    go(S + "/light"); check("a light page as it is", titled("Light false"), app.title())
    check("in the dark, a light site can be dark", wait(lambda: app.has("Use Dark Mode on This Site", BUTTON)), app.said()[-12:]); shot("dark-offer")
    app.press("Use Dark Mode on This Site"); check("and is", titled("Light true"), app.title()); pump(0.5); shot("dark-site")
    check("which is kept", (stored("browser-sites.json").get("sites") or {}).get(S, {}).get("dark") is True, stored("browser-sites.json"))
    check("and can be undone", wait(lambda: app.has("Show This Site Light", BUTTON))); app.press("Show This Site Light"); check("light again", titled("Light false"), app.title())

# --- The start page
key(CMD, e.KEY_T); titled("New Tab"); check("the start page", wait(lambda: app.has("Favorites") and app.has("Often Visited")), app.said()[-20:])
app.press("Customize Start Page"); check("it can be changed", wait(lambda: app.has("Often Visited", ("switch", "toggle button", "check box")) or app.has("Background")), app.said()[-20:]); pump(0.4); shot("start-customize")
switch = [n for n in app.nodes("Recently Closed") if role(n) not in ("label", "heading", "text")]; switch[-1].do_action(0) if switch else None
check("a section goes", wait(lambda: stored("browser.json").get("start", {}).get("closed") is False), stored("browser.json").get("start"))
look = stored("browser.json"); look["start"] = {**look.get("start", {}), "background": "wallpaper"}; json.dump(look, open(CONFIG + "/browser.json", "w")); pump(1.2)
pump(0.8); shot("start-wallpaper"); key(e.KEY_ESC); check("Escape puts it away", wait(lambda: not app.has("Background")), None); key(CMD, e.KEY_W); pump(0.3)

# --- Settings for tabs
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: app.has("Tabs", ("radio button",))), app.said()); app.press("Tabs", ("radio button",)); check("a page for tabs", wait(lambda: app.has("Close tabs")), app.said()); pump(0.4); shot("settings-tabs"); key(CMD, e.KEY_W); pump(0.4)

# --- Old tabs close by themselves, but not pinned ones
app.press("Second", ("page tab",)); titled("Second"); pump(1.6); key(CMD, e.KEY_Q); wait(lambda: not app.frames()); pump(0.8)
def age(o):
    if isinstance(o, dict):
        if "seen" in o: o["seen"] = 1_000_000
        for v in o.values(): age(v)
    elif isinstance(o, list):
        for v in o: age(v)
g = json.load(open(WINDOWS)); age(g); json.dump(g, open(WINDOWS, "w"))
look = stored("browser.json"); look.update(closesTabs=1, opens="tabs"); json.dump(look, open(CONFIG + "/browser.json", "w"))
app.launch(); check("back with its tabs", wait(lambda: len(tabs()) >= 2, 12), tabs()); key(CMD, e.KEY_T); pump(0.4); type_text(S + "/third"); key(e.KEY_ENTER); titled("Third")
check("old ones close, but pinned and shown ones stay", wait(lambda: pinned() == ["Second"] and "First" not in tabs(), 45), tabs())
key(CMD, e.KEY_Q); wait(lambda: not app.frames())

# --- A site in the Dock
look = stored("browser.json"); look.update(closesTabs=0, opens="window"); json.dump(look, open(CONFIG + "/browser.json", "w"))
app.launch(S + "/second"); titled("Second", 12); menu("File", "Add to Dock…"); check("it asks for a name", wait(lambda: app.has("Add", BUTTON)), app.said()[-10:]); shot("add-to-dock")
key(CMD, e.KEY_A); type_text("Seconds"); app.press("Add")
entry = DATA + "/applications/org.larkspur.WebApp.seconds.desktop"
check("an app is made", wait(lambda: os.path.exists(entry)), os.listdir(DATA + "/applications") if os.path.exists(DATA + "/applications") else None)
text = open(entry).read() if os.path.exists(entry) else ""
check("with its own program, name and picture", "Name=Seconds" in text and "StartupWMClass=webapp-seconds" in text and os.path.exists(DATA + "/larkspur/web-apps/seconds/icon.png"), text)
check("and kept in the Dock", "org.larkspur.WebApp.seconds" in json.dumps(json.load(open(H + "/.config/larkspur/dock.json"))) if os.path.exists(H + "/.config/larkspur/dock.json") else False)
key(CMD, e.KEY_Q); wait(lambda: not app.frames())
web = App("webapp-seconds", "Seconds", H); web.env = app.env
p = subprocess.Popen([DATA + "/larkspur/web-apps/seconds/webapp-seconds", "--web-app", "seconds"], env=app.env, stdout=open(app.log, "a"), stderr=subprocess.STDOUT); atexit.register(p.kill)
check("it opens as an app of its own", wait(lambda: any(w[5] == "webapp-seconds" for w in windows()), 15), windows())
check("with its site and no tabs or address", wait(lambda: web.has("Second page") or web.title() == "Second", 10) and not web.has("Page Menu") and not web.nodes(None, ("page tab",)), web.said()[-12:]); settle(); pump(0.6); shot("web-app")
check("and its own cookies and history", os.path.isdir(DATA + "/larkspur/web-apps/seconds/data"))
p.terminate(); p.wait(5)
check("nothing crashed", not app.crashed(), app.crashed()[:3])
finish()
