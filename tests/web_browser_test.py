#!/usr/bin/env python3
"""Our browser: pages, tabs, addresses, finding, reading, groups, downloads, passwords, questions of pages, private windows, what is kept. SHELL_BAR=1."""
import base64, http.server, json, ssl, threading
from app_rig import *
from trackpad import Trackpad
app = App("Browser", "Browser", "/tmp/browser-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home
CONFIG, DATA, DOWN = H + "/.config/larkspur", H + "/data", H + "/Downloads"
for d in (CONFIG, DATA, DOWN): os.makedirs(d)
os.makedirs(H + "/ring", mode=0o700)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=H + "/.cache", XDG_CONFIG_HOME=H + "/.config", LARKSPUR_PROTECTED="localhost", LARKSPUR_SUGGEST="http://localhost:8199/words", SWIFT_BACKTRACE="enable=yes,color=no,interactive=no", LD_LIBRARY_PATH="/opt/larkspur/lib:/usr/lib/larkspur/webkit/lib")
subprocess.run(["systemctl", "--user", "stop", "gnome-keyring-daemon.service"], stderr=subprocess.DEVNULL); atexit.register(lambda: subprocess.run(["systemctl", "--user", "restart", "gnome-keyring-daemon"], stderr=subprocess.DEVNULL))
ring = subprocess.Popen(["gnome-keyring-daemon", "--replace", "--unlock", "--foreground", "--components=secrets", "--control-directory", H + "/ring"], env={**os.environ, "HOME": H, "XDG_DATA_HOME": DATA}, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); ring.stdin.write(b"test"); ring.stdin.close(); atexit.register(ring.kill)

# --- A site of our own
WORDS = "The river bends twice before the mill, and nobody remembers which bend came first, or who built the mill and why it stands empty. " * 4
PAGES = {
    "/": "<title>First</title><body><h1>First page</h1><p>needle and thread, needle and pin</p><p><a id=a href=/second style='position:fixed;left:20px;top:200px'>second</a><a target=_blank href=/third style='position:fixed;left:20px;top:240px'>third</a></p>",
    "/second": "<title>Second</title><h1>Second page</h1>", "/third": "<title>Third</title><h1>Third page</h1>", "/fourth": "<title>Fourth</title><h1>Fourth page</h1>",
    "/article": f"<title>Mill</title><nav><a href=/>home</a></nav><article><h1>The Mill</h1>{''.join(f'<p>{WORDS}</p>' for _ in range(5))}<script>document.title='Mill'</script><img src=x onerror=\"fetch('/leak?'+document.querySelectorAll('.from').length)\"></article>",
    "/login": "<title>Login</title><form action=/in method=post><input name=u autocomplete=username style='position:fixed;left:20px;top:20px'><input name=p type=password style='position:fixed;left:20px;top:60px'><button>In</button></form><script>addEventListener('input',()=>{document.title='Login '+document.forms[0].u.value+' '+document.forms[0].p.value.length});document.title='Login '+(typeof larkspurFill)</script>",
    "/in": "<title>Inside</title><h1>Inside</h1>",
    "/new": "<title>New</title><form action=/in method=post><input name=u style='position:fixed;left:20px;top:20px'><input id=p type=password autocomplete=new-password style='position:fixed;left:20px;top:60px'><input id=q type=password style='position:fixed;left:20px;top:100px'></form><script>addEventListener('input',()=>{const a=p.value;document.title='New '+a.length+' '+(a===q.value)})</script>",
    "/ask": "<title>Ask</title><script>addEventListener('keydown',e=>{if(e.key=='a')alert('Boo');if(e.key=='c')document.title='Answer '+confirm('Sure?');if(e.key=='p')document.title='Answer '+prompt('Name?','Ada');if(e.key=='g')navigator.geolocation.getCurrentPosition(()=>document.title='Place yes',()=>document.title='Place no');if(e.key=='o'){open('/second')};if(e.key=='w'){const w=open('');w.document.write('<title>Written</title><h1>Written here</h1>')};if(e.key=='f')document.documentElement.requestFullscreen()});document.addEventListener('fullscreenchange',()=>document.title=document.fullscreenElement?'Full':'Not full');setTimeout(()=>{open('/third')},300)</script>",
    "/file": "<title>File</title><a href='file:///etc/passwd' style='position:fixed;left:20px;top:20px'>local</a><script>fetch('file:///etc/passwd').then(()=>document.title='Read it').catch(()=>document.title='Could not')</script>",
    "/cookie": "<title>?</title><script>document.title=document.cookie?'Known':'Stranger';document.cookie='k=1;max-age=9999'</script>",
}
PAGES["/guarded"] = "<title>Asking</title><script>navigator.requestMediaKeySystemAccess('com.widevine.alpha',[{}]).then(()=>document.title='Yes',e=>document.title=e.name)</script>"
PAGES["/alive"] = "<title>Alive</title><script>setInterval(()=>fetch('/beat'+location.search),200)</script>"; PAGES["/beat"] = "ok"
PAGES["/evil"] = "<title>Evil</title><input name=u autocomplete=username style='position:fixed;left:20px;top:20px'><input name=p type=password style='position:fixed;left:20px;top:60px'><script>addEventListener('keydown',e=>{if(e.key=='F8'){document.title='Going';location='http://127.0.0.1:8199/hang'}});addEventListener('input',()=>{document.title='Got '+document.querySelector('[type=password]').value})</script>"
PAGES["/wide"] = f"<title></title><h1>Larger</h1><p>{WORDS * 4}</p><script>addEventListener('resize',()=>document.title='Wide '+innerWidth);document.title='Wide '+innerWidth</script>"
asked = []
class Site(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self): self.rfile.read(int(self.headers.get("Content-Length", 0))); self.do_GET()
    def do_GET(self):
        path = self.path.split("?")[0]; asked.append(self.path)
        if path == "/data.bin": self.send_response(200); self.send_header("Content-Type", "application/octet-stream"); self.send_header("Content-Disposition", 'attachment; filename="../../.evil name.bin"'); self.send_header("Content-Length", "100000"); self.end_headers(); self.wfile.write(b"x" * 100000); return
        if path == "/secret" and self.headers.get("Authorization") != "Basic " + base64.b64encode(b"ann:pw").decode(): self.send_response(401); self.send_header("WWW-Authenticate", 'Basic realm="Club"'); self.send_header("Content-Length", "0"); self.end_headers(); return
        body = PAGES.get(path, "<title>Secret</title>" if path == "/secret" else None)
        if path == "/hang": time.sleep(7)
        if path.startswith("/words"): self.send_response(200); self.end_headers(); self.wfile.write(json.dumps(["x", ["page turner", "page of cups"]]).encode()); return
        if path == "/search": body = "<title>Results</title>"
        self.send_response(200 if body else 404); self.send_header("Content-Type", "text/html; charset=utf-8"); data = ("<!doctype html>" + (body or "<title>Missing</title>")).encode(); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
site = http.server.ThreadingHTTPServer(("127.0.0.1", 8199), Site); threading.Thread(target=site.serve_forever, daemon=True).start()
safe = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), Site); context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", H + "/key.pem", "-out", H + "/cert.pem", "-days", "2", "-subj", "/CN=localhost"], stderr=subprocess.DEVNULL, check=True)
context.load_cert_chain(H + "/cert.pem", H + "/key.pem"); safe.socket = context.wrap_socket(safe.socket, server_side=True); threading.Thread(target=safe.serve_forever, daemon=True).start()
S = "localhost:8199"

def titled(t, seconds=8): return wait(lambda: app.title() == t, seconds)
def go(address): key(CMD, e.KEY_L); pump(0.3); type_text(address); key(e.KEY_ENTER); pump(0.4)
def frame(): return app.frames()[-1]
def at_page(x, y):
    """A place in the page, below the toolbar and the tabs."""
    f = frame(); bar = 52 + (36 if len(tabs()) > 1 else 0); return f[0] + x, f[1] + bar + y
def tap(x, y): click(*at_page(x, y)); pump(0.15)
def tabs(): return [n.get_name() for n in app.nodes(None, ("page tab",))]
def stored(name, folder=None):
    try: return json.load(open((folder or CONFIG) + "/" + name))
    except (OSError, ValueError): return {}
def files(name): return [os.path.join(d, f) for d, _, fs in os.walk(H) for f in fs if f == name]
def kept(name): f = files(name); return json.load(open(f[0])) if f else None

# --- Pages
app.launch(); check("a window with the start page", wait(lambda: app.title() == "New Tab", 15), app.titles()); settle(); shot("start")
go(S + "/"); check("a typed address opens", titled("First"), app.title()); shot("page")
tap(40, 210); check("a link", titled("Second"), app.title())
key(CMD, e.KEY_LEFTBRACE); check("back", titled("First")); key(CMD, e.KEY_RIGHTBRACE); check("forward", titled("Second"))
key(CMD, e.KEY_LEFTBRACE); titled("First"); n = len(asked); key(CMD, e.KEY_R); check("reload asks again", wait(lambda: len(asked) > n))
go("localhost:8197/x"); check("a page that does not come", wait(lambda: app.has("Try Again")), app.said()); shot("problem"); key(CMD, e.KEY_LEFTBRACE); check("the one before is still there", titled("First") and wait(lambda: not app.has("Try Again")), app.title())
go("https://localhost:8443/login"); check("a site that can't prove who it is", wait(lambda: app.has("Visit Anyway", BUTTON)), app.said()); shot("certificate"); app.press("Go Back"); check("leaves one where one was", titled("First") and not app.has("Visit Anyway"), app.title())

# --- Tabs
tap(40, 250); check("a link for a new window opens a tab", wait(lambda: tabs() == ["First", "Third"]), tabs()); check("and shows it", titled("Third"))
key(CMD, e.KEY_T); pump(0.4); type_text(S + "/fourth"); key(e.KEY_ENTER); check("a new tab", wait(lambda: tabs() == ["First", "Third", "Fourth"]), tabs()); shot("tabs")
key(CMD, SHIFT, e.KEY_RIGHTBRACE); check("the next tab is the first", titled("First")); key(CMD, SHIFT, e.KEY_LEFTBRACE); check("and back", titled("Fourth"))
key(CMD, e.KEY_W); check("a tab closes", wait(lambda: tabs() == ["First", "Third"]), tabs()); key(CMD, SHIFT, e.KEY_T); check("and comes back", wait(lambda: tabs() == ["First", "Third", "Fourth"]) and titled("Fourth"), tabs())
key(CMD, SHIFT, e.KEY_BACKSLASH); check("all tabs at once", wait(lambda: app.has("Tabs")), app.said()); pump(0.6); shot("overview"); key(e.KEY_LEFT); key(e.KEY_LEFT); pump(0.2); key(e.KEY_ENTER); check("the keys choose one", titled("First"))
key(CMD, e.KEY_W); key(CMD, e.KEY_W); check("one tab is left without a row", wait(lambda: not tabs()) and len(app.frames()) == 1, tabs())

# --- Addresses
key(CMD, e.KEY_T); pump(0.3); type_text("page"); check("words of the search engine", wait(lambda: app.has("page turner")), app.said()); pump(0.6); shot("suggestions"); key(e.KEY_ESC); key(CMD, e.KEY_W); pump(0.3)
key(CMD, e.KEY_T); pump(0.3); type_text("localhost"); pump(0.5); n = len(asked); key(e.KEY_ENTER); check("a known site is completed", wait(lambda: "/" in asked[n:]), asked[n:]); key(CMD, e.KEY_W); pump(0.4)

# --- Finding
go(S + "/"); titled("First"); key(CMD, e.KEY_F); pump(0.4); type_text("needle"); check("finding counts", wait(lambda: app.has("2 matches")), app.said()); shot("find"); key(e.KEY_ESC); check("and ends", wait(lambda: not app.has("2 matches")))

# --- Reading
go(S + "/article"); titled("Mill"); n = len(asked); check("an article can be read", wait(lambda: app.has("Show Reader", BUTTON)), app.said()); key(CMD, SHIFT, e.KEY_R); check("without everything else", wait(lambda: app.has("Hide Reader", BUTTON))); pump(0.8); shot("reader")
check("nothing of it runs", "/leak?0" in asked and "/leak?1" not in asked, asked[-3:]); key(CMD, SHIFT, e.KEY_R); check("and back", wait(lambda: app.has("Show Reader", BUTTON)))

# --- Bookmarks and the sidebar
key(CMD, e.KEY_D); pump(0.6); key(e.KEY_ENTER); check("a bookmark", wait(lambda: any(m["address"].endswith("/article") for m in (kept("bookmarks.json") or {}).get("favorites", []))), kept("bookmarks.json"))
key(CMD, SHIFT, e.KEY_D); check("something for later", wait(lambda: (kept("bookmarks.json") or {}).get("later")), kept("bookmarks.json"))
key(CMD, SHIFT, e.KEY_L); check("the sidebar", wait(lambda: app.has("Tab Groups")), app.said()); pump(0.5); shot("sidebar"); app.press("History", ("radio button",)); check("where one was", wait(lambda: app.has("First", ("list item",))), app.said()); shot("history")
app.press("Bookmarks", ("radio button",)); app.press("New Group…", ("list item",)); pump(0.4); type_text("Trip"); key(e.KEY_ENTER); check("a group begins empty", titled("New Tab"), app.title()); go(S + "/second"); check("and has tabs of its own", titled("Second")); pump(1.4)
app.press("Tabs", ("list item",)); check("the others come back", titled("Mill"), app.title()); app.press("Trip", ("list item",)); check("and its own again", titled("Second"), app.title()); shot("group"); app.press("Tabs", ("list item",)); titled("Mill"); key(CMD, SHIFT, e.KEY_L); pump(0.6)

# --- Downloads
go(S + "/data.bin"); check("a file, with a name that leads nowhere", wait(lambda: os.listdir(DOWN) == ["evil name.bin"], 8), os.listdir(DOWN)); check("all of it", wait(lambda: os.path.getsize(DOWN + "/evil name.bin") == 100000)); app.press("Downloads"); check("and it is listed", wait(lambda: app.has("evil name.bin")), app.said()); pump(0.4); shot("downloads"); key(e.KEY_ESC)

# --- Passwords
go(S + "/login"); check("pages don't see our scripts", titled("Login undefined"), app.title()); tap(60, 30); pump(0.4); type_text("ann"); key(e.KEY_TAB); type_text("river42"); titled("Login ann 7"); key(e.KEY_ENTER)
check("the password can be kept", wait(lambda: app.has("Keep", BUTTON)), app.said()); shot("keep"); titled("Inside"); app.press("Keep")
def secret(): return subprocess.run(["secret-tool", "lookup", "application", "larkspur-browser", "host", S, "user", "ann"], capture_output=True, text=True).stdout
check("in the keyring", wait(lambda: secret() == "river42"), secret()); check("and in no file", not subprocess.run(["grep", "-rl", "river42", H], capture_output=True, text=True).stdout.strip())
go(S + "/login"); titled("Login undefined"); tap(60, 30); check("it is offered", wait(lambda: any(n.get_name() == "ann" for n in app.menu_items()))); shot("fill"); app.pick("ann"); check("and filled in", titled("Login ann 7"), app.title())
key(e.KEY_ENTER); titled("Inside"); pump(1); check("what is known is not asked again", not app.has("Keep", BUTTON))
go(S + "/new"); titled("New"); tap(60, 70); check("a strong one for a new account", wait(lambda: any(n.get_name().startswith("Use Strong") for n in app.menu_items()))); [n for n in app.menu_items() if n.get_name().startswith("Use Strong")][0].do_action(0); check("in both fields", titled("New 20 true"), app.title())
subprocess.run(["secret-tool", "store", "--label=there", "application", "larkspur-browser", "host", "localhost:8443", "user", "there"], input=b"gold")
go("https://localhost:8443/login"); app.press("Visit Anyway"); check("one can go there", titled("Login undefined"), app.title()); tap(60, 70); pump(1.2); check("but gets no password out", not any(n.get_name() == "there" for n in app.menu_items())); shot("unsafe")
NOTE = "Films and songs on “localhost:8443” may not play"
def noted(): return any(NOTE in s for s in app.said())
go("https://localhost:8443/guarded"); check("a service with protected films gets a note", wait(noted), app.said()[-12:]); pump(0.5); shot("protected"); key(e.KEY_ESC); check("that goes", wait(lambda: not noted()))
go("https://localhost:8443/guarded?2"); pump(1.5); check("and comes only once", not noted(), app.said()[-8:])
# A page that begins to open another site is still itself until that one answers.
subprocess.run(["secret-tool", "store", "--label=bank", "application", "larkspur-browser", "host", "127.0.0.1:8199", "user", "banker"], input=b"gold")
go(S + "/evil"); titled("Evil"); tap(300, 300); key(e.KEY_F8); titled("Going"); pump(0.6); tap(60, 70); pump(1); check("no password of another site is offered", not any(n.get_name() == "banker" for n in app.menu_items())); shot("evil"); key(e.KEY_ESC); check("and then the other one comes", titled("Missing", 10), app.title())
go(S + "/evil"); titled("Evil"); go("127.0.0.1:8199/hang"); pump(0.5); tap(60, 70); pump(1.2); check("nor while one waits for what one typed", not any(n.get_name() == "banker" for n in app.menu_items())); shot("evil2"); key(e.KEY_ESC); check("until it is there", titled("Missing", 10), app.title()); go(S + "/second"); titled("Second")
go(S + "/secret"); check("a site asks who one is", wait(lambda: app.has("Sign In", BUTTON)), app.said()); type_text("ann"); key(e.KEY_TAB); type_text("pw"); key(e.KEY_ENTER); check("and lets one in", titled("Secret"), app.title())

# --- What pages want
go(S + "/ask"); titled("Ask"); pump(1.2); check("a window nobody asked for does not open", not tabs(), tabs()); tap(300, 300); key(e.KEY_A); check("a message says whose it is", wait(lambda: app.has(f"“{S}” says:")), app.said()); shot("alert"); key(e.KEY_ENTER); pump(0.5)
key(e.KEY_C); wait(lambda: app.has("Sure?")); key(e.KEY_ESC); check("no", titled("Answer false"), app.title()); key(e.KEY_P); wait(lambda: app.has("Name?")); key(e.KEY_ENTER); check("a word", titled("Answer Ada"), app.title())
key(e.KEY_G); check("a place is asked for", wait(lambda: app.has("Don’t Allow", BUTTON)), app.said()); shot("permission"); app.press("Don’t Allow"); check("and not given", titled("Place no"), app.title()); key(e.KEY_C); wait(lambda: app.has("Sure?")); key(e.KEY_ENTER); titled("Answer true"); key(e.KEY_G); check("which is remembered", titled("Place no"), app.title())
size = frame()[2:4]; key(e.KEY_F); check("a page fills the screen", wait(lambda: frame()[2] > size[0]), frame()); check("and knows it", titled("Full"), app.title()); pump(0.5); shot("full"); key(e.KEY_ESC); check("until Escape", wait(lambda: frame()[2:4] == size), frame()); check("and knows that", titled("Not full"), app.title())
key(e.KEY_O); check("a window one asked for is a tab", wait(lambda: len(tabs()) == 2), tabs()); key(CMD, e.KEY_W); pump(0.4)
key(e.KEY_W); check("one that the page writes itself", titled("Written") and not app.has("Often Visited"), app.title()); pump(0.4); shot("written"); key(CMD, e.KEY_W); pump(0.4)
go(S + "/file"); check("files can't be read", titled("Could not"), app.title()); tap(40, 30); pump(1); check("nor opened", app.title() == "Could not", app.title())

# --- Two fingers
go(S + "/"); titled("First"); go(S + "/second"); titled("Second"); move(*at_page(500, 200)); pad = Trackpad(); pump(0.6); pad.swipe(45, 0, seconds=0.5); check("two fingers go back", titled("First"), app.title()); pad.swipe(-45, 0, seconds=0.5); check("and forward", titled("Second"), app.title()); pad.swipe(6, 0, seconds=0.3); pump(0.8); check("a little is not enough", app.title() == "Second", app.title())

go(S + "/wide"); check("as wide as the window", titled(f"Wide {int(frame()[2])}"), app.title()); wide = int(frame()[2]); move(*at_page(400, 200)); pad.pinch(20, 40, seconds=0.5); check("two fingers apart make it larger", wait(lambda: app.title().startswith("Wide") and int(app.title().split()[1]) < wide * 0.7), app.title()); pump(0.6); shot("larger"); key(CMD, e.KEY_0); check("and Command-0 as it was", titled(f"Wide {wide}"), app.title())

go(S + "/guarded"); check("protected films get a proper no", titled("NotSupportedError"), app.title()); check("and no question on sites that only ask", not app.has("Stay Here"), app.said()[-8:])

# --- What is closed is gone, with its sound. One finished program may wait for the next page of the site, but does nothing.
def engines(): return int(subprocess.run(["pgrep", "-cx", "WPEWebProcess"], capture_output=True, text=True).stdout or 0)
def beats(seconds=1.5): n = len(asked); pump(seconds); return sorted({a for a in asked[n:] if a.startswith("/beat")})
go(S + "/second"); titled("Second")
for i in range(5): key(CMD, e.KEY_T); pump(0.3); type_text(S + f"/alive?{i}"); key(e.KEY_ENTER); titled("Alive"); pump(0.3)
during = engines(); check("pages go on in the background", len(beats()) == 5, beats())
for _ in range(4): key(CMD, e.KEY_W); pump(0.4)
pump(1); check("closed ones do nothing more", beats() == ["/beat?0"], beats())
key(CMD, e.KEY_W); pump(1.5); check("nor does the last, before anything else happens", beats() == [], beats()); check("and their programs end", wait(lambda: engines() <= during - 3, 8), (during, engines()))
key(CMD, e.KEY_N); pump(0.6); type_text(S + "/alive?window"); key(e.KEY_ENTER); titled("Alive"); pump(0.5); key(CMD, e.KEY_W); pump(1.5); check("nor a closed window", len(app.frames()) == 1 and beats() == [], (beats(), app.titles()))

# --- Private windows
go(S + "/cookie"); titled("Stranger"); go(S + "/cookie"); check("a site knows one again", titled("Known"), app.title()); key(CMD, SHIFT, e.KEY_N); check("a private window", wait(lambda: len(app.frames()) == 2) and wait(lambda: app.has("Private Window")), app.titles()); pump(0.4); go(S + "/cookie"); check("is a stranger", titled("Stranger"), app.title()); shot("private")
go(S + "/third?hidden"); titled("Third"); key(CMD, e.KEY_W); check("closed", wait(lambda: len(app.frames()) == 1)); pump(1.5); check("nothing of it is kept", not subprocess.run(["grep", "-rla", "third?hidden", DATA, CONFIG, H + "/.cache"], capture_output=True, text=True).stdout.strip())

# --- Settings, and the next time
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: app.has("Opens with")), app.said()); pump(0.4); shot("settings")
for page, word in (("Passwords", S), ("Privacy", "Block followers"), ("Websites", S), ("General", "Opens with")): app.press(page, ("radio button",)); check(f"its page {page}", wait(lambda: app.has(word)), app.said()); pump(0.3); shot("settings-" + page.lower())
key(CMD, e.KEY_W); pump(0.4); json.dump({**stored("browser.json"), "opens": "tabs"}, open(CONFIG + "/browser.json", "w")); pump(0.8); go(S + "/second"); titled("Second"); key(CMD, e.KEY_T); pump(0.3); type_text(S + "/fourth"); key(e.KEY_ENTER); titled("Fourth"); pump(1.6)
for _ in range(3): key(CMD, e.KEY_N); pump(0.5); type_text("ab"); key(CMD, e.KEY_W); pump(0.3)
key(CMD, e.KEY_Q); check("it ends", wait(lambda: not app.frames())); pump(1); app.launch(); check("the tabs come back", wait(lambda: tabs() == ["Second", "Fourth"], 12) and titled("Fourth"), tabs())
app.launch(S + "/third"); check("links of other apps open here", titled("Third"), app.title()); app.launch("--private-window"); check("and a private window from the Dock", wait(lambda: app.has("Private Window")), app.titles()); n = len(app.frames()); app.launch("--new-window"); check("or a new one", wait(lambda: len(app.frames()) == n + 1), app.titles()); key(CMD, e.KEY_Q); wait(lambda: not app.frames())
check("nothing crashed", not app.crashed(), app.crashed()[:3])
finish()
