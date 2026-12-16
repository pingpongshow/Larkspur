"""Helpers for the tests of our apps: their windows, buttons and menus, as assistive software sees them."""
import atexit, shutil
from dock_rig import *
PLAIN.update({"/": e.KEY_SLASH, ";": e.KEY_SEMICOLON, "=": e.KEY_EQUAL, "[": e.KEY_LEFTBRACE, "]": e.KEY_RIGHTBRACE})
BUTTON = ("button", "push button"); TEXT = ("text", "entry", "text area")
def steady(f):
    """What is asked may change just then; ask again."""
    def out(*a, **k):
        end = time.time() + 5
        while True:
            try: return f(*a, **k)
            except (GLib.Error, StopIteration, IndexError, AttributeError):
                if time.time() > end: raise
                pump(0.05)
    return out
def role(n): return n.get_role_name()
class App:
    """One of our apps: `exe` is the name of its program, `name` what people see."""
    def __init__(self, exe, name, home):
        self.exe, self.names, self.home = exe, (exe, name), home
        self.env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "HOME": home, "CFFIXED_USER_HOME": home, "XDG_CONFIG_HOME": home + "/.config", "XDG_STATE_HOME": home + "/.local/state", "XDG_CURRENT_DESKTOP": "Larkspur", "SWIFT_BACKTRACE": "enable=yes,color=no,interactive=no"}
        self.log = f"/tmp/{exe}.log"; open(self.log, "w").close()
    def launch(self, *args):
        p = subprocess.Popen([os.path.expanduser(f"~/larkspur/apps/{self.exe}/.build/release/{self.exe}"), *args], env=self.env, stdout=open(self.log, "a"), stderr=subprocess.STDOUT); atexit.register(p.kill); return p
    def all(self, names=None): return [a for a in children(Atspi.get_desktop(0)) if a.get_name() in (names or self.names)]
    def tops(self): return [w for a in self.all() for w in children(a)]
    @steady
    def front(self): return next(w for w in self.tops() if w.get_state_set().contains(Atspi.StateType.ACTIVE))
    @steady
    def title(self): return self.front().get_name()
    def titles(self): return sorted(w.get_name() for w in self.tops())
    def nodes(self, name=None, kinds=None, inside=None): return [n for w in ([inside] if inside else self.tops()) for n in everything(w) if (name is None or n.get_name() == name) and (kinds is None or role(n) in kinds)]
    @steady
    def has(self, *a): return bool(self.nodes(*a))
    @steady
    def said(self): return [n.get_name() for n in self.nodes() if n.get_name()]
    def press(self, name, kinds=BUTTON):
        if not wait(lambda: self.nodes(name, kinds)): return check(f"there is a button {name}", False, self.said())
        self.nodes(name, kinds)[-1].do_action(0); pump(0.35)
    def menu_items(self): return [c for m in self.nodes(None, ("menu",)) for c in children(m)]
    def pick(self, *path):
        for name in path:
            if not wait(lambda: any(n.get_name() == name for n in self.menu_items())): return check(f"the menu has {name}", False, [n.get_name() for n in self.menu_items()])
            next(n for n in reversed(self.menu_items()) if n.get_name() == name).do_action(0); pump(0.35)
    def frames(self): return [w for w in windows() if w[5] == self.exe and w[4] not in ("hidden", "minimized")]
    @steady
    def place(self, n):
        """Where something is on the screen: x, y, width, height."""
        n.clear_cache_single(); r, top = n.get_extents(Atspi.CoordType.WINDOW), n
        while role(top) not in ("frame", "dialog", "window"): top = top.get_parent()
        size = top.get_extents(Atspi.CoordType.WINDOW); at = [w for w in self.frames() if near(w[2:4], (size.width, size.height), 1)][-1]; return at[0] + r.x, at[1] + r.y, r.width, r.height
    def in_dialog(self, name): return [n for a in self.all(("Files", "Home")) for w in children(a) for n in everything(w) if n.get_name() == name]
    def answer_dialog(self, path):
        """Goes to a folder in the dialog that the desktop shows, and saves with a name there. The ending is there already."""
        folder, name = os.path.split(path)
        check("the dialog comes", wait(lambda: self.in_dialog("Cancel"), 10)); settle(); pump(0.5)
        key(CMD, SHIFT, e.KEY_G); pump(0.5); key(CMD, e.KEY_A); type_text(folder); key(e.KEY_ENTER); pump(0.9); settle(); type_text(os.path.splitext(name)[0]); pump(0.3); shot("dialog"); key(e.KEY_ENTER); pump(0.4)
    def crashed(self):
        logs = open(self.log).read() + open(LOG).read(); return [l for l in logs.splitlines() if any(w in l for w in ("crashed", "Fatal", "ended: 132", "ended: 133", "ended: 134", "ended: 139"))]
def right_click():
    for d in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, d); mouse.syn(); time.sleep(0.04)
    pump(0.4)
def put(app, s, kind="text/plain;charset=utf-8"):
    """Copies something, as another app would."""
    p = subprocess.Popen(["wl-copy", "-f", "-t", kind], env=app.env, stdin=subprocess.PIPE); p.stdin.write(s.encode() if isinstance(s, str) else s); p.stdin.close(); atexit.register(p.kill); time.sleep(0.25)
def copied(app, kind="text/plain;charset=utf-8"):
    return subprocess.run(["wl-paste", "-n", "-t", kind], env=app.env, capture_output=True, timeout=10).stdout
