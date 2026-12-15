#!/usr/bin/env python3
"""Phase 5, level 1: Mac apps built from their own source with compat/AppKit.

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
        open(f"{RUN}/sway.conf", "w").write("output HEADLESS-1 resolution 1280x800\ndefault_border none\nfocus_follows_mouse no\n")
        self.env = {**os.environ, "XDG_RUNTIME_DIR": RUN, "WLR_BACKENDS": "headless", "WLR_LIBINPUT_NO_DEVICES": "1", "WLR_RENDERER": "pixman"}
        self.env.pop("WAYLAND_DISPLAY", None); self.env.pop("DISPLAY", None)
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
    check("a second guess goes on top", wait(lambda: app.views(cls="NSTableView")[0]["rows"] == 2) and "5678" in [v.get("text") for v in app.views(cls="NSTextField")][1:], [v.get("text") for v in app.views(cls="NSTextField")])
    s.shot("cows-bulls-played")
    check("Cows and Bulls did not crash", app.alive() and not app.crashed(), app.crashed())
    app.quit()

TESTS = [("CowsBulls", cows_bulls)]

if __name__ == "__main__":
    session = Session()
    for name, test in TESTS:
        if wanted(name):
            print(f"== {name}", flush=True)
            try: test(session)
            except Exception as error: check(f"{name} ran to the end", False, repr(error))
    print("\n" + (f"{len(failures)} FAILED: " + "; ".join(failures) if failures else "all passed"))
    sys.exit(1 if failures else 0)
