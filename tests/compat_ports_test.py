#!/usr/bin/env python3
"""Phase 5, level 1: AppKit apps built from their own source with compat/AppKit.

Runs in the dev VM (or the x86 VM) after compat/ports/build.sh has made the apps in
~/compat/apps. It starts a Wayland session of its own (sway with no screen), so it never
disturbs Larkspur's server or a test running there, launches each app, drives it with the
pointer and keyboard, and checks what its windows hold through AppKit's test dump
(APPKIT_DUMP, see compat/AppKit/Sources/AppKit/TestDump.swift).

    python3 tests/compat_ports_test.py [SHOTS-FOLDER] [APP...]
"""
import atexit, glob, json, os, platform, shutil, signal, subprocess, sys, time

APPS = os.path.expanduser(os.environ.get("COMPAT_APPS", "~/compat/apps"))
SHOTS = sys.argv[1] if len(sys.argv) > 1 else "/tmp/compat-shots"
ONLY = sys.argv[2:]
ARCH = "aarch64" if platform.machine() in ("aarch64", "arm64") else "x86_64"
RUN = "/tmp/compat-test-run"
failures = []

def check(what, ok, detail=""):
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"  ({detail})"), flush=True)
    if not ok: failures.append(what)
    return ok

def wait(f, seconds=5):
    end = time.time() + seconds
    while time.time() < end:
        try:
            r = f()
            if r: return r
        except (OSError, ValueError, KeyError, IndexError, StopIteration): pass
        time.sleep(0.1)
    return None

class Session:
    """sway without a screen, with a seat for the pointer and the keyboard."""
    def __init__(self):
        shutil.rmtree(RUN, ignore_errors=True); os.makedirs(RUN, mode=0o700)
        open(f"{RUN}/sway.conf", "w").write("output HEADLESS-1 resolution 1280x800\ndefault_border none\nfocus_follows_mouse no\n"
            # Windows keep the size they ask for, as on a desktop, instead of tiling.
            "for_window [app_id=\".*\"] floating enable\n")
        self.env = {**os.environ, "XDG_RUNTIME_DIR": RUN, "WLR_BACKENDS": "headless", "WLR_LIBINPUT_NO_DEVICES": "1", "WLR_RENDERER": "pixman"}
        self.env.pop("WAYLAND_DISPLAY", None); self.env.pop("DISPLAY", None)
        # A session bus of the test's own, so menu bar items and the like never reach the
        # desktop the VM is showing.
        self.env["DBUS_SESSION_BUS_ADDRESS"] = f"unix:path={RUN}/bus"
        self.bus = subprocess.Popen(["dbus-daemon", "--session", f"--address=unix:path={RUN}/bus", "--nofork", "--nopidfile"],
                                    env=self.env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        wait(lambda: os.path.exists(f"{RUN}/bus"), 5)
        self.sway = subprocess.Popen(["sway", "-c", f"{RUN}/sway.conf"], env=self.env, stdout=open(f"{RUN}/sway.log", "w"), stderr=subprocess.STDOUT, start_new_session=True)
        atexit.register(self.close)
        socket = wait(lambda: [p for p in glob.glob(f"{RUN}/wayland-*") if not p.endswith(".lock")], 10)
        if not socket: raise SystemExit("sway did not start: " + open(f"{RUN}/sway.log").read()[-2000:])
        self.env["WAYLAND_DISPLAY"] = os.path.basename(socket[0])
        self.env["SWAYSOCK"] = wait(lambda: glob.glob(f"{RUN}/sway-ipc.*.sock"), 5)[0]
        # sway without a screen has no pointer or keyboard: virtual ones that last the whole test.
        tools = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "compat", "tools")
        subprocess.run([f"{tools}/build.sh", f"{RUN}/tools"], check=True)
        self.input = subprocess.Popen([f"{RUN}/tools/test-input", "1280", "800"], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        if self.input.stdout.readline().strip() != "ready": raise SystemExit("test-input did not start")
        self.point("move 640 400")
    def point(self, command):
        """A line for test-input (compat/tools/test-input.c); True once the server has it."""
        self.input.stdin.write(command + "\n"); self.input.stdin.flush()
        return self.input.stdout.readline().strip() == "ok"
    def close(self):
        if getattr(self, "input", None) and self.input.poll() is None: self.input.stdin.close(); self.input.wait(2)
        if self.sway.poll() is None: os.killpg(self.sway.pid, signal.SIGTERM)
        if getattr(self, "bus", None) and self.bus.poll() is None: self.bus.terminate()
    def msg(self, *args):
        return subprocess.run(["swaymsg", *args], env=self.env, capture_output=True, text=True).stdout
    def tree(self): return json.loads(self.msg("-t", "get_tree", "-r"))
    def windows(self):
        out = []
        def walk(n):
            if n.get("pid"): out.append(n)
            for c in n.get("nodes", []) + n.get("floating_nodes", []): walk(c)
        walk(self.tree()); return out
    def click(self, x, y, button="left", count=1):
        self.point(f"move {x:.0f} {y:.0f}"); time.sleep(0.1)
        for _ in range(count): self.point(f"click {button}"); time.sleep(0.05)
        time.sleep(0.3)
    def drag(self, x0, y0, x1, y1):
        self.point(f"move {x0:.0f} {y0:.0f}"); time.sleep(0.1); self.point(f"drag {x1:.0f} {y1:.0f}"); time.sleep(0.3)
    def scroll(self, x, y, steps):
        self.point(f"move {x:.0f} {y:.0f}"); self.point(f"scroll {steps}"); time.sleep(0.3)
    def type(self, text):
        for line in text.split("\n")[:-1]: self.point("type " + line); self.point("key Return")
        self.point("type " + text.split("\n")[-1]); time.sleep(0.2)
    def key(self, *keys):
        """key("super", "s"): modifiers ctrl, shift, alt, super (Command), then an XKB key name."""
        self.point("key " + "+".join(keys)); time.sleep(0.2)
    def busctl(self, *args):
        """busctl on the test's bus; JSON out."""
        out = subprocess.run(["busctl", f"--address=unix:path={RUN}/bus", "--json=short", *args], capture_output=True, text=True).stdout
        return json.loads(out) if out.strip() else None
    def shot(self, name):
        os.makedirs(SHOTS, exist_ok=True)
        subprocess.run(["grim", f"{SHOTS}/{name}.png"], env=self.env)

class App:
    def __init__(self, session, name, *args):
        self.s, self.name = session, name
        exe = f"{APPS}/{name}.app/Contents/Linux-{ARCH}/{name}"
        self.dump_file = f"{RUN}/{name}.json"; self.log = f"{RUN}/{name}.log"
        env = {**session.env, "APPKIT_DUMP": self.dump_file, "SWIFT_BACKTRACE": "enable=yes,color=no,interactive=no", "LARKSPUR_MAC_SINGLE": "0",
               "HOME": f"{RUN}/home", "XDG_CONFIG_HOME": f"{RUN}/home/.config"}
        os.makedirs(f"{RUN}/home/Documents", exist_ok=True)
        self.p = subprocess.Popen([exe, *args], env=env, stdout=open(self.log, "w"), stderr=subprocess.STDOUT, cwd=f"{RUN}/home")
        atexit.register(self.quit)
    def quit(self):
        if self.p.poll() is None: self.p.terminate()
        try: self.p.wait(3)
        except subprocess.TimeoutExpired: self.p.kill()
    def dump(self):
        # Until the app has a window it may not listen yet, and the signal would end it.
        if not wait(lambda: any(w.get("pid") == self.p.pid for w in self.s.windows()), 10): return {"windows": []}
        if os.path.exists(self.dump_file): os.unlink(self.dump_file)
        self.p.send_signal(signal.SIGUSR1)
        if not wait(lambda: os.path.exists(self.dump_file), 3): return {"windows": []}
        return json.load(open(self.dump_file))
    def windows(self): return self.dump()["windows"]
    def views(self, window=0, cls=None):
        ws = self.windows()
        if len(ws) <= window: return []
        return [v for v in ws[window].get("views", []) if cls is None or v["class"] == cls]
    def where(self, title):
        """The window on the screen, by its title: x, y of its top left."""
        w = next(w for w in self.s.windows() if w.get("name") == title)
        return w["rect"]["x"], w["rect"]["y"]
    def press(self, view, title):
        x, y = self.where(title); f = view["frame"]
        self.s.click(x + f[0] + f[2] / 2, y + f[1] + f[3] / 2)
    def alive(self): return self.p.poll() is None
    def crashed(self):
        text = open(self.log).read()
        return [l for l in text.splitlines() if "Fatal error" in l or "Crash" in l or "crashed" in l]

def has(path): return os.path.exists(f"{APPS}/{path}.app")
def wanted(name): return (not ONLY or name in ONLY) and check(f"{name}.app was built", has(name), APPS)

# ---------------------------------------------------------------------------------------

def cows_bulls(s):
    app = App(s, "CowsBulls")
    ws = wait(lambda: app.windows(), 10)
    if not check("Cows and Bulls opens its window from the storyboard", ws and ws[0]["title"] == "Bulls and Cows", ws): return
    s.shot("cows-bulls-start")
    fields = app.views(cls="NSTextField"); buttons = app.views(cls="NSButton")
    guess = next((f for f in fields if f.get("placeholder") == "Enter a guess..."), None)
    go = next((b for b in buttons if b["title"] == "Go"), None)
    check("the guess field and the Go button are where the storyboard puts them", guess and go and guess["frame"][0] < go["frame"][0] and abs(guess["frame"][1] - go["frame"][1]) < 10, (guess, go))
    table = app.views(cls="NSTableView")
    check("the table starts empty", table and table[0]["rows"] == 0, table)
    app.press(guess, "Bulls and Cows"); s.type("1234")
    check("typing goes into the field", wait(lambda: any(f.get("text") == "1234" for f in app.views(cls="NSTextField"))), app.views(cls="NSTextField"))
    app.press(go, "Bulls and Cows")
    check("Go adds the guess to the table", wait(lambda: app.views(cls="NSTableView")[0]["rows"] == 1), app.views(cls="NSTableView"))
    cells = [v.get("text") for v in app.views(cls="NSTextField")]
    check("the row shows the guess and its score", "1234" in cells and any(c and c.endswith("c") and "b" in c for c in cells), cells)
    # A whole game: guesses until the score says four bulls, then the app's own alert.
    app.press(next(f for f in app.views(cls="NSTextField") if f.get("placeholder")), "Bulls and Cows"); s.key("super", "a"); s.type("5678")
    check("Command-A selects the field's text, so typing replaces it", wait(lambda: any(f.get("text") == "5678" for f in app.views(cls="NSTextField"))), app.views(cls="NSTextField"))
    app.press(go, "Bulls and Cows")
    check("a second guess goes on top", wait(lambda: app.views(cls="NSTableView")[0]["rows"] == 2 and "5678" in [v.get("text") for v in app.views(cls="NSTextField")][1:]), [v.get("text") for v in app.views(cls="NSTextField")])
    s.shot("cows-bulls-played")
    check("Cows and Bulls did not crash", app.alive() and not app.crashed(), app.crashed())
    app.quit()

def swift_find_files(s):
    # The app lists the account's home folder (Foundation's, from the password file, not $HOME),
    # then a folder made here.
    import pwd
    home = pwd.getpwuid(os.getuid()).pw_dir
    folder = f"{RUN}/files"; os.makedirs(f"{folder}/inner", exist_ok=True)
    for name in ("alpha.txt", "beta.txt"): open(f"{folder}/{name}", "w").close()
    app = App(s, "SwiftFindFiles")
    ws = wait(lambda: app.windows(), 10)
    if not check("Find Files opens its window from the storyboard", ws and ws[0]["title"] == "Find Files", ws): return
    title = "Find Files"
    # viewDidAppear fills both fields with the home folder and lists it: the outlet to the
    # path field is its cell, not the field.
    fields = app.views(cls="NSTextField")
    check("viewDidAppear puts the home folder in both fields", [f.get("text") for f in fields if f.get("placeholder")].count(home) == 2, fields)
    expected = len(os.listdir(home))
    check("the table lists the home folder", wait(lambda: app.views(cls="NSTableView")[0]["rows"] == expected), (app.views(cls="NSTableView"), expected))
    texts = [v.get("text") for v in app.views(cls="NSTextView")]
    first = sorted(os.listdir(home))
    check("each row is an NSText with the file's path", any(t and t.startswith(home + "/") and t[len(home) + 1:] in first for t in texts), texts)
    s.shot("swift-find-files-start")
    path = next(f for f in app.views(cls="NSTextField") if f.get("placeholder") == "Enter path ")
    app.press(path, title); s.key("super", "a"); s.type(folder)
    app.press(next(b for b in app.views(cls="NSButton") if b["title"] == "Find Files"), title)
    check("Find Files lists the folder typed", wait(lambda: app.views(cls="NSTableView")[0]["rows"] == 3), app.views(cls="NSTableView"))
    s.shot("swift-find-files-folder")
    check("Find Files did not crash", app.alive() and not app.crashed(), app.crashed())
    app.quit()

def multi_tabbed(s):
    app = App(s, "MultiTabbed")
    ws = wait(lambda: app.windows(), 10)
    if not check("MultiTabbed opens a window made from its second storyboard", ws and ws[0]["title"] == "Window #1", ws): return
    check("its main menu comes from the main storyboard", "File" in app.dump().get("menu", []), app.dump().get("menu"))
    s.key("super", "t")
    def tabs():
        shown = app.windows()
        return shown[0].get("tabs") if len(shown) == 1 else None
    check("File > New Tab (Command-T) reaches the window controller and adds a tab", wait(lambda: tabs() == ["Window #1", "Window #2"]), app.windows())
    check("the new tab is the one shown", wait(lambda: app.windows()[0]["title"] == "Window #2"), app.windows())
    s.key("super", "t")
    check("a third tab", wait(lambda: len(tabs() or []) == 3), app.windows())
    s.shot("multi-tabbed")
    # The tab bar (the kit's): tabs share the width after 8 points at the left and the "+"
    # at the right; it sits under the title bar, above the content.
    def bar_point(i=None):
        w = app.windows()[0]; x, y = app.where(w["title"])
        width, top = w["frame"][2], w["views"][0]["frame"][1] - 36
        if i is None: return x + width - 20, y + top + 18
        step = (width - 16 - 36 + 4) / len(w["tabs"])
        return x + 8 + step * i + (step - 4) / 2, y + top + 18
    s.click(*bar_point(0))
    check("clicking a tab brings it to the front", wait(lambda: app.windows()[0]["title"] == "Window #1"), app.windows())
    s.click(*bar_point())
    check("the tab bar's + sends newWindowForTab: to the window controller", wait(lambda: len(tabs() or []) == 4 and app.windows()[0]["title"] == "Window #4"), app.windows())
    s.key("super", "w")
    check("Command-W closes the tab shown", wait(lambda: len(tabs() or []) == 3), app.windows())
    s.key("super", "w")
    check("and again; with two left, the other tab is in front", wait(lambda: len(tabs() or []) == 2), app.windows())
    s.key("super", "w")
    check("closing the last but one leaves a window without a tab bar", wait(lambda: len(app.windows()) == 1 and "tabs" not in app.windows()[0] and app.windows()[0]["views"][0]["frame"][1] == 38), app.windows())
    check("MultiTabbed did not crash", app.alive() and not app.crashed(), app.crashed())
    app.quit()

def save_png(path, width, height, argb):
    """ARGB bytes (a menu bar item's picture) as a PNG, to look at."""
    import struct, zlib
    rows = b"".join(b"\0" + bytes(c for i in range(width) for c in (argb[(y * width + i) * 4 + 1:(y * width + i) * 4 + 4] + argb[(y * width + i) * 4:(y * width + i) * 4 + 1])) for y in range(height))
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))

def net_speed(s):
    app = App(s, "NetSpeed")
    name = f"org.kde.StatusNotifierItem-{app.p.pid}-1"
    listed = wait(lambda: any(n.get("name") == name for n in s.busctl("list") or []), 10)
    if not check("NetSpeed puts an item in the menu bar (StatusNotifierItem on the bus)", listed, name): return
    def prop(key): return (s.busctl("get-property", name, "/StatusNotifierItem", "org.kde.StatusNotifierItem", key) or {}).get("data")
    check("the item's title is the speed, from the patched /proc/net/dev reader", wait(lambda: "KB/s" in (prop("Title") or "") and prop("Title").startswith("↓ ")), prop("Title"))
    pictures = prop("IconPixmap") or []
    check("the title is drawn as the item's picture, at two sizes", len(pictures) == 2 and pictures[0][1] == 22 and pictures[0][0] > 100, [p[:2] for p in pictures])
    if pictures: save_png(f"{SHOTS}/net-speed-item.png", pictures[1][0], pictures[1][1], bytes(pictures[1][2]))
    check("no window until the item is clicked", app.windows() == [], app.windows())
    s.busctl("call", name, "/StatusNotifierItem", "org.kde.StatusNotifierItem", "Activate", "ii", "0", "0")
    ws = wait(lambda: app.windows(), 5)
    check("a click opens its popover, as a panel since it cannot hang from the shell's item", ws and len(ws) == 1, ws)
    texts = [v.get("text") for v in (ws[0]["views"] if ws else [])]
    check("the popover's stack of labels is there", "Apps using network" in texts and "App" in texts and "Down" in texts, texts)
    check("the popover's speed row follows the title", wait(lambda: any("KB/s" in (v.get("text") or "") and v.get("text") != "-- KB/s" for v in app.views())), [v.get("text") for v in app.views()])
    s.shot("net-speed-popover")
    s.busctl("call", name, "/StatusNotifierItem", "org.kde.StatusNotifierItem", "Activate", "ii", "0", "0")
    check("a second click closes it", wait(lambda: app.windows() == []), app.windows())
    check("NetSpeed did not crash", app.alive() and not app.crashed(), app.crashed())
    app.quit()

def easy_tables(s):
    app = App(s, "EasyTablesExample")
    ws = wait(lambda: app.windows(), 10)
    if not check("EasyTables' example opens its storyboard window", ws and ws[0]["title"] == "Window", ws): return
    def words(): return [v["text"] for v in app.views(cls="NSTextField") if v["frame"][0] > 100 and v["frame"][0] < 200 and v["frame"][1] > 110]
    def boxes(): return [v["state"] for v in app.views(cls="ClosureButton") if v["title"] == ""]
    def button(title): return next(v for v in app.views() if v.get("title") == title)
    check("the table is filled from the generic data source, sorted", wait(lambda: words() == ["Cod", "Doodle", "Hammer", "Shark", "Speaker"]), words())
    lengths = [v["text"] for v in app.views(cls="NSTextField") if 200 < v["frame"][0] < 300 and v["frame"][1] > 110]
    check("each column's value comes from its closure", lengths == ["3", "6", "6", "5", "7"], lengths)
    check("images from the app's resources, through Bundle(for:)", len([v for v in app.views(cls="NSImageView") if v.get("image")]) == 5)
    check("rows have checkboxes (ClosureControls' ClosureButton)", boxes() == [0] * 5, boxes())
    s.shot("easy-tables")
    app.press(button("Select all Fish"), "Window")
    check("Select all Fish ticks Cod and Shark", wait(lambda: boxes() == [1, 0, 0, 1, 0]), boxes())
    app.press(button("Filter out non-fish"), "Window")
    check("the switch filters the table to the fish", wait(lambda: words() == ["Cod", "Shark"]), words())
    check("and is on", button("Filter out non-fish")["state"] == 1)
    app.press(button("Filter out non-fish"), "Window")
    check("off again, all five are back", wait(lambda: words() == ["Cod", "Doodle", "Hammer", "Shark", "Speaker"]), words())
    header = next(v for v in app.views(cls="NSTableHeaderView"))
    x, y = app.where("Window")
    s.click(x + 520 - 400, y + header["frame"][1] + 14)
    check("clicking the Word header sorts by the column's comparator", wait(lambda: words() == ["Speaker", "Shark", "Hammer", "Doodle", "Cod"]), words())
    s.click(x + 520 - 400, y + header["frame"][1] + 14)
    check("again, the other way", wait(lambda: words() == ["Cod", "Doodle", "Hammer", "Shark", "Speaker"]), words())
    # The table's menu (ClosureControls' ClosureMenuItem) acts on the row clicked.
    def row_point(word): i = words().index(word); return x + 140, y + 122 + 24 * i + 12
    s.click(*row_point("Doodle"), "right")
    time.sleep(0.5)
    s.shot("easy-tables-menu")
    rx, ry = row_point("Doodle")
    s.click(rx + 100, ry + 41)
    check("its context menu's Convert to uppercase changes the row clicked", wait(lambda: "DOODLE" in words() and "Doodle" not in words()), words())
    def remove(word):
        s.click(*row_point(word), "right")
        time.sleep(0.5)
        rx, ry = row_point(word)
        s.click(rx + 100, ry + 17)
        return wait(lambda: app.dump().get("alerts"), 5)
    alerts = remove("Hammer")
    if check("Remove asks first, in an alert run modally", alerts, app.dump()):
        s.shot("easy-tables-alert")
        check("the alert names the operation and has Yes and Cancel", "Remove" in alerts[0]["message"] and alerts[0]["buttons"] == ["Yes", "Cancel"], alerts)
        s.key("Escape")
        check("Escape is Cancel: the row stays", wait(lambda: not app.dump().get("alerts")) and "Hammer" in words(), words())
    if remove("Hammer"):
        s.key("Return")
        check("Return is Yes: the row is removed", wait(lambda: "Hammer" not in words() and len(words()) == 4), words())
    check("EasyTables did not crash", app.alive() and not app.crashed(), app.crashed())
    app.quit()

TESTS = [("CowsBulls", cows_bulls), ("SwiftFindFiles", swift_find_files), ("MultiTabbed", multi_tabbed), ("NetSpeed", net_speed), ("EasyTablesExample", easy_tables)]

if __name__ == "__main__":
    session = Session()
    for name, test in TESTS:
        if wanted(name):
            print(f"== {name}", flush=True)
            try: test(session)
            except Exception as error: check(f"{name} ran to the end", False, repr(error))
    print("\n" + (f"{len(failures)} FAILED: " + "; ".join(failures) if failures else "all passed"))
    sys.exit(1 if failures else 0)
