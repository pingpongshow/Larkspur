"""Helpers for the tests of Files: what its windows show, as assistive software sees it."""
import shutil
from dock_rig import *
HOME = "/tmp/files-home"; DOCS = HOME + "/Documents"
def steady(f):
    """Views come and go while one looks at them."""
    def out(*a, **k):
        end = time.time() + 4
        while True:
            try: return f(*a, **k)
            except (GLib.Error, StopIteration, IndexError, AttributeError):
                if time.time() > end: raise
                pump(0.05)
    return out
def files(): return next(a for a in children(Atspi.get_desktop(0)) if a.get_name() in ("Files", "Home"))
def texts(): return steady(lambda: [n.get_name() for n in everything(files()) if n.get_name()] + [n.get_description() for n in everything(files()) if n.get_description()])()
def role(n): return n.get_role_name()
def window(title=None):
    """The one in front, or that with a title."""
    found = [w for w in children(files()) if title is None or w.get_name() == title]
    active = [w for w in found if w.get_state_set().contains(Atspi.StateType.ACTIVE)]
    return (active or found)[0]
@steady
def titles(): return sorted(w.get_name() for w in children(files()))
def node(name, kind=None, inside=None): return next(n for n in everything(inside or window()) if n.get_name() == name and (kind is None or role(n) == kind))
def has(name, kind=None, inside=None):
    try: node(name, kind, inside); return True
    except StopIteration: return False
def lists(inside=None): return [n for n in everything(inside or window()) if role(n) in ("list", "list box") and n.get_name() not in ("Places", "Path")]
def rows(which=-1): return [n for n in children(lists()[which]) if role(n) in ("list item",)]
@steady
def shown(which=-1): return [n.get_name().split(", ")[0] for n in rows(which)]
def item(name, which=None): return next(n for i in ([which] if which is not None else range(len(lists()))) for n in rows(i) if n.get_name().split(", ")[0] == name)
@steady
def selected(which=-1): return [n.get_name().split(", ")[0] for n in rows(which) if n.get_state_set().contains(Atspi.StateType.SELECTED)]
def frame_at():
    w = [w for w in windows() if w[5] in ("Files", "org.larkspur.Files") and w[4] not in ("hidden", "minimized")][-1]; return w[:4]
def spot(n, dx=0.5, dy=0.5):
    n.clear_cache_single(); r, at = n.get_extents(Atspi.CoordType.WINDOW), frame_at()
    return at[0] + r.x + r.width * dx, at[1] + r.y + r.height * dy
@steady
def icon(name): return spot(item(name), 0.5, 0.3)
@steady
def place(name): return spot(node(name, "list item", node("Places")), 0.3)
def right_click(p):
    move(*p); time.sleep(0.05)
    for d in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, d); mouse.syn(); time.sleep(0.04)
    wait(menus_open); pump(0.15)
def menus_open(): return [n for n in everything(files()) if role(n) == "menu"]
def pick(*path):
    for title in path:
        if not wait(lambda: any(n.get_name() == title for m in menus_open() for n in children(m))): return check(f"the menu has {title}", False, [[c.get_name() for c in children(m)] for m in menus_open()])
        next(n for m in reversed(menus_open()) for n in children(m) if n.get_name() == title).do_action(0); pump(0.3)
def press_button(name): wait(lambda: node(name, "button")) or print("no button", name); node(name, "button").do_action(0); pump(0.3)
def on_disk(path): return os.path.lexists(path)
def names_in(path): return sorted(os.listdir(path))
def carry(a, b, *held, hold=0, seconds=0.5):
    """Drag with keys held before the end."""
    drag(a, b, seconds, release=False); time.sleep(0.15)
    for k in held: keyboard.write(e.EV_KEY, k, 1); keyboard.syn(); time.sleep(0.15)
    if hold: pump(hold)
    move(b[0] + 1, b[1]); time.sleep(0.15); press(False); time.sleep(0.1)
    for k in held: keyboard.write(e.EV_KEY, k, 0); keyboard.syn()
    pump(0.4)
def call(member, *args): return subprocess.run(["gdbus", "call", "--session", "--dest", "org.freedesktop.FileManager1", "--object-path", "/org/freedesktop/FileManager1", "--method", "org.freedesktop.FileManager1." + member, *args], capture_output=True, text=True)
find = steady(item)
def search_service():
    """One of its own for the test's home, as the usual one looks into that of the user."""
    import atexit
    env = {**os.environ, "HOME": HOME, "XDG_CACHE_HOME": "", "XDG_CONFIG_HOME": ""}
    service = subprocess.Popen([os.path.expanduser("~/larkspur/services/search/target/release/larkspur-search")], env=env, stderr=open("/tmp/search.log", "w"))
    atexit.register(service.kill)
    time.sleep(1.5)
    return service
