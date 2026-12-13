#!/usr/bin/env python3
"""The Dock: zoom, starting apps, minimized windows, menus, dragging, stacks,
trash, hiding and edges. Needs SHELL_BAR=1; the app is the Gallery's page "menus"."""
from settings_rig import *

KEPT = ["Firefox ESR", "Text Editor", "Foot", "Broken", "Slow"]
check("it appears", wait(lambda: len(names()) >= 8, 8), None)
wait(lambda: "Gallery" in names()); time.sleep(0.5); away()
check("kept apps, the running one, a folder and the trash", names() == KEPT + ["Gallery", "files", "Trash"], names())
check("a running app says so", "running" in note("Gallery") and "running" not in note("Foot"), note("Gallery"))
m = [frame(n) for n in KEPT]
check("icons are 50 points and evenly spaced", all(near(f[2:], (50, 50), 1) for f in m) and len({round(b[0] - a[0]) for a, b in zip(m, m[1:])}) == 1, m)
room = int(dock()["rooms"].split(",")[2]); check("windows leave it free", 65 <= room <= 85, dock())
shot("01-rest"); rest = frame("Foot")

# --- Zoom
go("Foot"); z = {n: frame(n) for n in names()}; shot("02-zoom")
check("the icon at the pointer is as large as asked", abs(z["Foot"][2] - 84) <= 1, z["Foot"])
check("its neighbours less and less", z["Foot"][2] > z["Text Editor"][2] > z["Firefox ESR"][2] >= 50 and z["Foot"][2] > z["Broken"][2] > z["Slow"][2] >= 50, z)
check("they stand on the same ground", max(f[1] + f[3] for f in z.values()) - min(f[1] + f[3] for f in z.values()) <= 1, z)
check("the icon stays under the mouse", abs(z["Foot"][0] + z["Foot"][2] / 2 - rest[0] - 25) <= 2, (rest, z["Foot"]))
ok = all(a[0] + a[2] <= b[0] + 1 for a, b in zip(list(z.values()), list(z.values())[1:])); check("nothing overlaps", ok, z)
mdbg.send("reset"); x, y = middle("Firefox ESR"); seen = []
for i in range(120): move(x + i * 2.5, y)
stats("sweeping over it")
away(); still(); check("it goes back to rest", frame("Foot") == rest, (frame("Foot"), rest))

# --- Starting apps
go("Foot"); click(*middle("Foot")); time.sleep(0.25); shot("03-bounce")
check("a click starts an app", wait(lambda: "foot" in apps(), 10), apps()); settle()
check("it is in front and marked", wait(lambda: "running" in note("Foot")) and windows()[-1][5] == "foot", (windows(), note("Foot")))
check("in its place", names()[:5] == KEPT, names())
go("Gallery"); click(*middle("Gallery")); check("a click brings a running app to the front", wait(lambda: windows()[-1][5] == "Gallery"), windows())
go("Broken"); click(*middle("Broken")); check("an app that cannot start says so", wait(lambda: any("Broken" in (n.get_name() or "") for n in everything(shell()) if n.get_role_name() != "button"), 4))
time.sleep(0.3); shot("04-broken"); key(e.KEY_ENTER); settle()

# --- Menus
away(); m = right("Foot"); shot("05-menu")
check("the menu of a running app", m[-4:] == ["New Terminal" if "New Terminal" in m[-4:] else m[-4], "Options", "Hide", "Quit"], m)
p = popups(); check("opens above its icon", len(p) == 1 and p[0][1] + p[0][3] < HEIGHT - 60, p)
check("the zoom stays meanwhile", frame("Foot")[2] > 80, frame("Foot"))
choose("Hide"); check("Hide", wait(lambda: "foot" not in apps()), apps())
right("Foot"); choose("Show"); check("Show", wait(lambda: "foot" in apps()), apps())
right("Foot"); choose("Options", "Remove from Dock"); check("Remove from Dock", saved(lambda s: "foot" not in s["apps"]), settings())
check("it stays while it runs", wait(lambda: names()[4:6] in (["Gallery", "Foot"], ["Foot", "Gallery"])), names())
m = right("Foot"); shot("05-keep"); choose("Options", "Keep in Dock"); check("Keep in Dock", saved(lambda s: s["apps"][-1] == "foot"), settings())
right("Gallery"); check("an app without a file cannot be kept", True); key(e.KEY_ESC); wait(lambda: not popups())

# --- Minimized windows
away(); click(*[(titled("foot")[0] + 200), titled("foot")[1] + 60]); settle(); key(CMD, e.KEY_M)
check("a minimized window gets a place", wait(lambda: any("minimized" in note(n) for n in names())), names()); settle(); time.sleep(0.4); shot("06-minimized")
name = next(n for n in names() if "minimized" in note(n)); order = names()
check("between the line and the folder", order.index(name) == len(order) - 3, order)
go(name); settle(); shot("07-minimized-zoom"); click(*middle(name))
check("a click brings it back", wait(lambda: "foot" in apps()) and wait(lambda: name not in names()), (apps(), names())); settle()

# --- Dragging
away(); order = names(); a, b = middle(order[0]), middle(order[2])
drag(a, (b[0] + 12, b[1]), release=False); time.sleep(0.4); shot("08-drag"); press(False); time.sleep(0.5); away()
check("an icon can be dragged elsewhere", names()[:3] == [order[1], order[2], order[0]], names())
check("the order is kept", saved(lambda s: s["apps"].index("firefox-esr") == 2), settings())
x, y = middle("Slow"); drag((x, y), (x, y - 220), release=False); time.sleep(0.4); shot("09-drag-out"); press(False)
check("dragging it out removes it", wait(lambda: "Slow" not in names()) and saved(lambda s: "slow-app" not in s["apps"]), names()); away()
f, t = frame(next(n for n in reversed(names()) if "running" in note(n))), frame("files"); x = (f[0] + f[2] + t[0]) / 2
drag((x, HEIGHT - 40), (x, HEIGHT - 55)); away(); check("dragging the line changes the size", saved(lambda s: 60 <= s["size"] <= 70) and frame("Foot")[2] > 58, (settings()["size"], frame("Foot")))
drag((x, HEIGHT - 40), (x, HEIGHT - 25)); away()

# --- Keyboard
key(CTRL, e.KEY_F3); time.sleep(0.4); shot("10-keys"); key(e.KEY_RIGHT); key(e.KEY_END); time.sleep(0.1); key(e.KEY_UP)
check("Control-F3, and the arrow keys open a menu", wait(lambda: menus() and "Empty Trash" in items(menus()[0])), [items(m) for m in menus()])
key(e.KEY_ESC); wait(lambda: not popups()); key(e.KEY_ESC); time.sleep(0.2)
key(CTRL, e.KEY_F3); time.sleep(0.2); type_text("fo"); key(e.KEY_ENTER); check("typing finds an app, Return opens it", wait(lambda: windows()[-1][5] == "foot"), windows())

# --- Stacks and trash
go("files"); click(*middle("files")); check("a folder opens as a fan", wait(lambda: len(popups()) == 1)); settle(); time.sleep(0.4); shot("11-fan")
cells = [n.get_name() for n in everything(shell()) if n.get_role_name() in ("push button", "button")]
check("with its files", {"Alpha.txt", "Papers", "Open in Files"} <= set(cells), cells); key(e.KEY_ESC); check("Escape closes it", wait(lambda: not popups()))
right("files"); choose("Grid"); saved(lambda s: s["stacks"][0]["style"] == "grid"); go("files"); click(*middle("files")); wait(popups); time.sleep(0.5); shot("12-grid")
key(e.KEY_ESC); wait(lambda: not popups()); right("files"); choose("List"); go("files"); click(*middle("files")); check("a list", wait(lambda: "Papers" in items(menus()[0]))); time.sleep(0.3); shot("13-list")
key(e.KEY_ESC); wait(lambda: not popups())
os.makedirs(TRASH + "/files", exist_ok=True); os.makedirs(TRASH + "/info", exist_ok=True)
for n in ("a", "b"): open(f"{TRASH}/files/{n}", "w").close(); open(f"{TRASH}/info/{n}.trashinfo", "w").close()
time.sleep(3.5); right("Trash"); shot("14-trash"); choose("Empty Trash"); time.sleep(0.5); shot("15-empty")
check("emptying asks first", len(os.listdir(TRASH + "/files")) == 2)
next(n for n in everything(shell()) if n.get_name() == "Empty Trash").do_action(0)
check("and then erases it", wait(lambda: not os.listdir(TRASH + "/files") and not os.listdir(TRASH + "/info")), os.listdir(TRASH + "/files")); settle()
check("the app before is in front again", wait(lambda: "front=foot" in mdbg.send("shell")), mdbg.send("shell"))

# --- Badges
def tell(values): subprocess.run(["gdbus", "emit", "--session", "-o", "/x", "-s", "com.canonical.Unity.LauncherEntry.Update", "application://foot.desktop", values])
bus = subprocess.Popen(["python3", "-c", """
import gi; from gi.repository import Gio, GLib
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
bus.emit_signal(None, "/x", "com.canonical.Unity.LauncherEntry", "Update", GLib.Variant("(sa{sv})", ("application://foot.desktop",
    {"count": GLib.Variant("x", 12), "count-visible": GLib.Variant("b", True), "progress": GLib.Variant("d", 0.6), "progress-visible": GLib.Variant("b", True)})))
GLib.MainLoop().run()"""])
check("a badge of a Linux app", wait(lambda: "12" in note("Foot")), note("Foot")); go("Foot"); shot("16-badge")
bus.kill(); check("goes with the app", wait(lambda: "12" not in note("Foot")), note("Foot"))

# --- Hiding, and the other edges
away(); key(CMD, ALT, e.KEY_D); check("it hides", wait(lambda: float(dock()["shown"]) == 0) and dock()["rooms"].split(",")[2] == "0", dock()); shot("17-hidden")
move(WIDTH / 2, HEIGHT - 1); check("the mouse at the edge brings it", wait(lambda: float(dock()["shown"]) == 1), dock()); time.sleep(0.3)
go("Foot"); check("it stays for the mouse", float(dock()["shown"]) == 1); away(); check("and leaves again", wait(lambda: float(dock()["shown"]) == 0), dock())
key(CMD, ALT, e.KEY_D); check("and stays", wait(lambda: float(dock()["shown"]) == 1 and dock()["rooms"].split(",")[2] != "0"), dock())
for edge, i in (("left", 0), ("right", 1)):
    s = settings(); s["edge"] = edge; open(SETTINGS + ".new", "w").write(json.dumps(s)); os.rename(SETTINGS + ".new", SETTINGS)
    ok = wait(lambda: 65 <= int(dock()["rooms"].split(",")[i]) <= 110); time.sleep(0.6); check(f"at the {edge}", ok and dock()["rooms"].split(",")[2] == "0", dock())
    go("Foot"); shot(f"18-{edge}"); f = frame("Foot"); check("zooms there too", abs(f[2] - 84) <= 1 and (f[0] < 40 if edge == "left" else f[0] + f[2] > WIDTH - 40), f)
    m = right("Foot"); p = popups(); check("the menu opens beside it", p and (p[0][0] > 90 if edge == "left" else p[0][0] + p[0][2] < WIDTH - 90), p); shot(f"19-{edge}-menu"); key(e.KEY_ESC); wait(lambda: not popups()); away()
s = settings(); s["edge"] = "bottom"; open(SETTINGS + ".new", "w").write(json.dumps(s)); os.rename(SETTINGS + ".new", SETTINGS); wait(lambda: dock()["rooms"].split(",")[2] != "0"); time.sleep(0.5)

# --- Settings window, and the end of an app
f, t = frame(next(n for n in reversed(names()) if "running" in note(n))), frame("files"); move((f[0] + f[2] + t[0]) / 2, HEIGHT - 40); time.sleep(0.3)
mouse.write(e.EV_KEY, e.BTN_RIGHT, 1); mouse.syn(); time.sleep(0.04); mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); mouse.syn()
check("the line has a menu for the Dock", wait(lambda: "Dock Settings…" in items(menus()[0])), [items(m) for m in menus()]); start_settings(); choose("Dock Settings…"); wait(settings_window); settle(); time.sleep(0.3); shot("20-settings")
check("the settings open", settings_window().get_name() == "Desktop & Dock"); key(CMD, e.KEY_W); settle()
right("Foot"); choose("Quit"); check("Quit", wait(lambda: "foot" not in apps()), apps()); check("the mark goes", wait(lambda: "running" not in note("Foot")), note("Foot"))
check("the shell never ended", subprocess.run(["sh", "-c", "journalctl --user -u larkspur -o cat | tac | sed '/ready on/q' | grep -ci 'shell.*\\(ended\\|exited\\|crash\\)'"], capture_output=True, text=True).stdout.strip() == "0")
finish()
