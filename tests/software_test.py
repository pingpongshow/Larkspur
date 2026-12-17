#!/usr/bin/env python3
"""Software: the catalogue, installing, stopping, updating, removing, with a store that is only pretended. SHELL_BAR=1 APP="sleep infinity"."""
from app_rig import *
import http.server, platform, shutil, threading
from PIL import Image, ImageDraw
T = "/tmp/software-test"; HOME = T + "/home"; shutil.rmtree(T, ignore_errors=True); data = HOME + "/.local/share"; store = f"{data}/flatpak/appstream/flathub/{platform.machine()}"; os.makedirs(T + "/web/shots"); os.makedirs(store)
# Names of real ones, as the first page only shows those. What they say is ours.
APPS = [("org.libreoffice.LibreOffice", "LibreOffice", "Letters, tables and talks", "Office", "#1fa35a"), ("org.gimp.GIMP", "GIMP Paint", "Change pictures and paint new ones", "Graphics", "#8a6d4b"), ("org.videolan.VLC", "VLC", "Plays nearly every film and sound there is, also those that came a long time ago on a disc", "AudioVideo", "#f08a24"), ("org.blender.Blender", "Blender", "Make models and films in three dimensions", "Graphics", "#2b7bd6"), ("org.signal.Signal", "Signal", "Messages that nobody else can read", "Network", "#3a76f0"), ("net.ankiweb.Anki", "Anki", "Cards that help to remember", "Education", "#3aa0c9"), ("org.stellarium.Stellarium", "Stellarium", "The sky at night, from every place", "Education", "#27406b")] + [(f"org.example.App{n}", f"Example {n}", "One more of many", "Utility", "#777777") for n in range(60)]
def put(folder, some):
    os.makedirs(folder + "/icons/128x128"); xml = '<?xml version="1.0"?><components>'
    for i, name, summary, kind, color in some:
        im = Image.new("RGBA", (128, 128)); d = ImageDraw.Draw(im); d.rounded_rectangle((8, 8, 120, 120), 28, fill=color); d.ellipse((40, 40, 88, 88), fill="white"); im.save(f"{folder}/icons/128x128/{i}.png")
        xml += f'<component type="desktop-application"><id>{i}</id><name>{name}</name><summary>{summary}</summary><project_license>GPL-3.0</project_license><developer><name>The {name} Project</name></developer><description><p>{summary}. It has been made by many people over many years, and whoever wants to can help.</p><ul><li>Works without a network</li><li>Opens the files of others</li></ul></description><url type="homepage">https://example.org</url><categories><category>{kind}</category></categories><screenshots>' + "".join(f'<screenshot><caption>Picture {k}</caption><image type="thumbnail" width="1248" height="760">https://pictures.example/shots/{k}.png</image></screenshot>' for k in (1, 2)) + f'</screenshots><releases><release timestamp="1796860800" version="2.0"/></releases><bundle>app/{i}/any/stable</bundle></component>'
    open(folder + "/appstream.xml", "w").write(xml + "</components>")
put(store + "/aaa", APPS[:2]); os.symlink("aaa", store + "/active"); put(T + "/bbb", APPS); os.symlink("bbb", T + "/active"); put(T + "/ccc", [])
for k, color in ((1, "#5577aa"), (2, "#aa7755")): Image.new("RGB", (1248, 760), color).save(f"{T}/web/shots/{k}.png")
class Web(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a): super().__init__(*a, directory=T + "/web")
    def translate_path(self, p): return super().translate_path(p.replace("/pictures.example", ""))
    def log_message(self, *a): pass
web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web); threading.Thread(target=web.serve_forever, daemon=True).start()
def state(**k): old = json.load(open(T + "/state.json")) if os.path.exists(T + "/state.json") else {}; json.dump({**old, **k}, open(T + "/state.json", "w"))
def now(): return json.load(open(T + "/state.json"))
def asked(): return open(T + "/asked").read().splitlines()
state(installed={"net.ankiweb.Anki": "1.0", "org.example.Gone": "0.9"}, updates=["net.ankiweb.Anki"], broken=["org.signal.Signal"], offline=False)
app = App("Software", "Software", HOME); app.env |= dict(LARKSPUR_APPS_TOOL=os.path.expanduser("~/larkspur/tests/apps/fake_apps.py"), FAKE_APPS=T, LARKSPUR_SOFTWARE_WEB=f"http://127.0.0.1:{web.server_port}", XDG_DATA_HOME=data)
def tiles(): return [n.get_name() for n in app.nodes(None, ("list item",))]
def note(name): n = next((n for n in app.nodes(None, ("list item",)) if n.get_name() == name), None); return n and n.get_description()
def has(text): return any(text in s for s in app.said())
app.launch(); check("the old list comes at once, then the new one", wait(lambda: "Blender" in tiles(), 12), tiles()); settle(); pump(0.8); shot("1-discover"); check("in groups", app.has("Make Something", ("heading",)) or has("Make Something"), app.said()); check("it knows what is here", "Update" in (note("Anki") or ""), note("Anki"))
app.press("Drawing & Photos"); check("a group has only its own", wait(lambda: sorted(tiles()) == ["Blender", "GIMP Paint"], 4), tiles())
app.press("GIMP Paint", ("list item",)); check("a page opens", wait(lambda: app.has("Install", ("button", "push button")), 5), app.said()); check("it says what the app may reach", wait(lambda: has("Reads and changes all your files"), 5), app.said()); pump(1); settle(); shot("2-page"); check("with pictures", any("Picture 1 of 2" in s for s in app.said()), app.said())
app.press("Next Picture"); check("and the next one", wait(lambda: any("Picture 2 of 2" in s for s in app.said()), 4)); app.press("Install"); check("installing shows how far it is", wait(lambda: any(s.startswith("Installing, ") for s in app.said()), 4), app.said()); pump(0.6); shot("3-installing")
app.press("Stop"); check("it can be stopped", wait(lambda: app.has("Install", ("button", "push button")), 5) and "org.gimp.GIMP" not in now()["installed"], now())
app.press("Install"); check("and done after all", wait(lambda: app.has("Open", ("button", "push button")) and "org.gimp.GIMP" in now()["installed"], 8), app.said()); settle(); shot("4-installed")
app.press("Remove…"); check("removing asks", wait(lambda: has("Remove “GIMP Paint”?"), 4), app.said()); settle(); shot("5-remove"); app.press("Remove"); check("and it goes", wait(lambda: "org.gimp.GIMP" not in now()["installed"] and app.has("Install", ("button", "push button")), 8), now())
def capsule(word, name): return next((n for n in app.nodes(word, ("button", "push button")) if n.get_description() == name), None)
app.press("Back"); app.press("Drawing & Photos"); check("each card has Get, as on the Mac", wait(lambda: capsule("Get", "GIMP Paint") and capsule("Get", "Blender"), 4), app.said()[-30:]); settle(); shot("5b-get")
capsule("Get", "GIMP Paint").get_action_iface().do_action(0); check("Get installs it from the card", wait(lambda: "org.gimp.GIMP" in now()["installed"] and capsule("Open", "GIMP Paint"), 8), (now(), app.said()[-20:])); settle(); shot("5c-open")
app.press("Updates"); check("one update", wait(lambda: tiles() == ["Anki"], 4), tiles()); settle(); shot("6-updates"); app.press("Update All"); check("it is done", wait(lambda: not tiles() and now()["installed"]["net.ankiweb.Anki"] == "2.0", 8), (tiles(), now())); check("and the page says so", has("All apps are up to date.") or any((n.get_description() or "") == "All apps are up to date." for n in app.nodes("Apps")), app.said())
app.press("Installed"); check("also one that the store has no more", wait(lambda: sorted(tiles()) == ["Anki", "GIMP Paint", "Gone"], 4), tiles())
key(CMD, e.KEY_F); type_text("sky"); check("search looks at what they say of themselves", wait(lambda: tiles() == ["Stellarium"], 4), tiles()); settle(); shot("7-search"); key(e.KEY_ESC); pump(0.4)
app.press("Internet"); wait(lambda: tiles() == ["Signal"], 4); app.press("Signal", ("list item",)); wait(lambda: app.has("Install", ("button", "push button")), 4); app.press("Install"); check("a problem is told", wait(lambda: has("“Signal” can’t be installed.") and has("The package is damaged."), 6), app.said()); settle(); shot("8-problem"); key(e.KEY_ENTER); pump(0.4)
state(offline=True); app.press("Updates"); pump(0.3); app.press("Look for Updates"); check("without a network it says so, and keeps its list", wait(lambda: any("Flathub can’t be reached" in (n.get_description() or "") + (n.get_name() or "") for n in app.nodes()), 6), app.said()); app.press("All Apps"); check("with all apps", wait(lambda: "Example 1" in tiles(), 4), tiles()[:5])
check("nothing crashed", not app.crashed(), app.crashed()); finish()
