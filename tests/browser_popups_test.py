#!/usr/bin/env python3
"""Pop-up windows, as Safari has them: what a page opens by itself is kept back, the address field says so and opens it on request, and each site, or all of them, can block without notice or allow. SHELL_BAR=1."""
import http.server, threading
from app_rig import *
app = App("Browser", "Browser", "/tmp/browser-popups"); shutil.rmtree(app.home, ignore_errors=True); H = app.home
CONFIG, DATA = H + "/.config/larkspur", H + "/data"
for d in (CONFIG, DATA): os.makedirs(d)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=H + "/.cache", SWIFT_BACKTRACE="enable=yes,color=no,interactive=no", LD_LIBRARY_PATH="/opt/larkspur/lib:/usr/lib/larkspur/webkit/lib")
PAGES = {
    # Two windows by itself, a moment after it shows; one more when the button is clicked.
    "/pops": "<title>Pops</title><h1>Opens windows</h1><button id=b onclick=\"window.open('/asked')\" style='position:fixed;left:20px;top:120px;width:200px;height:60px'>Open one</button>"
             "<script>setTimeout(()=>{window.open('/second');window.open('/third')},400)</script>",
    "/second": "<title>Second</title><h1>Second page</h1>", "/third": "<title>Third</title><h1>Third page</h1>", "/asked": "<title>Asked</title><h1>Asked for</h1>",
}
class Site(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        body = PAGES.get(self.path.split("?")[0]); self.send_response(200 if body else 404); self.send_header("Content-Type", "text/html; charset=utf-8"); data = ("<!doctype html>" + (body or "<title>Missing</title>")).encode()
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", 8198), Site).serve_forever, daemon=True).start()
S = "localhost:8198"

def titled(t, seconds=8): return wait(lambda: app.title() == t, seconds)
def frame(): return app.frames()[-1]
def nodes(name=None, kinds=None, inside=None):
    """As the rig's, but a page that WebKit already dropped is passed over."""
    found = []
    for w in ([inside] if inside else app.tops()):
        try: found += [n for n in everything(w) if (name is None or n.get_name() == name) and (kinds is None or role(n) in kinds)]
        except Exception: pass
    return found
app.nodes = nodes
def tabs(): return [n.get_name() for n in app.nodes(None, ("page tab",))]
def stored(name):
    try: return json.load(open(CONFIG + "/" + name))
    except (OSError, ValueError): return {}
def site(): return (stored("browser-sites.json").get("sites") or {}).get(S, {}).get("popUps")
def popup(name):
    """Something in a menu that the app shows."""
    if not wait(lambda: any(n.get_name() == name for n in app.menu_items())): return check(f"the menu has {name}", False, [n.get_name() for n in app.menu_items()])
    next(n for n in reversed(app.menu_items()) if n.get_name() == name).do_action(0); pump(0.4)
def notice(): return next((n.get_name() for n in app.nodes(None, BUTTON) if "Pop-up Window" in n.get_name()), None)
def reload(): key(CMD, e.KEY_R); pump(1.4)

app.launch(S + "/pops"); check("a page", titled("Pops", 15), app.title()); settle()
check("what it opens by itself is kept back, and said", wait(lambda: notice() == "2 Pop-up Windows Blocked") and not tabs(), (notice(), tabs())); pump(0.4); shot("notice")
app.press("2 Pop-up Windows Blocked"); check("each can be shown", wait(lambda: any(n.get_name() == f"Show “{S}/second”" for n in app.menu_items())), [n.get_name() for n in app.menu_items()]); pump(0.3); shot("notice-menu")
popup(f"Show “{S}/second”"); check("and opens beside the page", wait(lambda: tabs() == ["Pops", "Second"]) and titled("Second"), tabs())
app.press("Pops", ("page tab",)); titled("Pops"); check("the other is still told of", wait(lambda: notice() == "Pop-up Window Blocked"), notice())

app.press("Pop-up Window Blocked"); popup("Always Allow Pop-up Windows on This Site")
check("allowing the site opens what was kept back", wait(lambda: sorted(tabs()) == ["Pops", "Second", "Third"]) and site() == "allow" and notice() is None, (tabs(), site(), notice()))
app.press("Pops", ("page tab",)); titled("Pops"); reload()
check("and what it opens later", wait(lambda: len(tabs()) == 5), tabs())
for t in [t for t in tabs() if t != "Pops"]: app.press(t, ("page tab",)); titled(t); key(CMD, e.KEY_W); pump(0.4)
check("back to one tab", wait(lambda: not tabs()), tabs())

app.press("Page Menu"); popup("Pop-up Windows"); popup("Block Without Notice")
check("a site can be kept from them without a word", wait(lambda: site() == "block"), stored("browser-sites.json"))
reload(); pump(1.0); check("so nothing opens and nothing is said", titled("Pops") and not tabs() and notice() is None, (tabs(), notice()))
f = frame(); click(f[0] + 120, f[1] + 52 + 150); check("but a window the user asks for opens", wait(lambda: "Asked" in tabs()), tabs())
key(CMD, e.KEY_W); pump(0.4); titled("Pops")

app.press("Page Menu"); popup("Pop-up Windows"); popup("Block and Notify")
check("the usual way is no choice of the site's own", wait(lambda: site() is None), stored("browser-sites.json"))
reload(); check("and tells again", wait(lambda: notice() == "2 Pop-up Windows Blocked"), notice())

key(CMD, e.KEY_COMMA); check("settings", wait(lambda: app.has("Websites", ("radio button",))), app.said()); app.press("Websites", ("radio button",))
check("say what holds for all sites", wait(lambda: app.has("Pop-up windows")), app.said()); pump(0.4); shot("settings-websites"); key(CMD, e.KEY_W); pump(0.4)
check("nothing crashed", not app.crashed(), app.crashed()[:3])
finish()
