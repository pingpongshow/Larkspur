"""Helpers for tests of the Settings app. It runs with the settings of the test session, not with those of the user."""
import atexit, json, os, subprocess
from status_rig import *
CONFIG = "/tmp/shell/config/larkspur"
app = None
# Also after a test that stops half-way.
atexit.register(lambda: app and app.poll() is None and app.kill())
def start_settings(page=None):
    """The shell then finds it running, instead of starting one of its own."""
    global app
    subprocess.run(["systemctl", "--user", "stop", "larkspur-settings"], stderr=subprocess.DEVNULL)
    env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CONFIG_HOME": "/tmp/shell/config", "XDG_DATA_HOME": "/tmp/shell/data"}
    if os.path.exists("/tmp/shell/system-bus"): env |= {"DBUS_SYSTEM_BUS_ADDRESS": "unix:path=/tmp/shell/system-bus", "LARKSPUR_BACKLIGHT": "/tmp/shell/backlight"}
    app = subprocess.Popen([os.path.expanduser("~/larkspur/apps/Settings/.build/release/Settings")] + ([page] if page else ["--background"]), env=env, stdout=open("/tmp/settings.log", "w"), stderr=subprocess.STDOUT)
    if page: wait(settings_window, 8); settle(); time.sleep(0.3)
    else: time.sleep(0.8)
def ended(): return app.poll() is not None
def root():
    d = Atspi.get_desktop(0)
    return next((a for i in range(d.get_child_count()) if (a := d.get_child_at_index(i)) and a.get_name() == "Settings"), None)
@steady
def settings_window(): r = root(); return next((n for n in children(r)), None) if r else None
@steady
def all_nodes(): return [n for w in children(root()) for n in everything(w)]
@steady
def texts(): return [n.get_name() for n in all_nodes() if n.get_name()]
PLAIN = ("label", "static", "text", "heading")
def settings_node(name, role=None):
    return steady(lambda: next(n for n in all_nodes() if n.get_name() == name and (n.get_role_name() == role if role else n.get_role_name() not in PLAIN)))()
IN_GENERAL = ("About", "Software Update", "Storage", "Login Items", "Language & Region", "Date & Time")
def open_page(title):
    """As on the Mac, some pages are found through General."""
    if title in IN_GENERAL:
        settings_node("General", "list item").get_action_iface().do_action(0); settle(); time.sleep(0.35); settle()
        settings_node(title, "push button" if any(n.get_role_name() == "push button" for n in all_nodes() if n.get_name() == title) else "button").get_action_iface().do_action(0)
    else: settings_node(title, "list item").get_action_iface().do_action(0)
    settle(); time.sleep(0.35); settle()
def do(name, role=None): settings_node(name, role).get_action_iface().do_action(0); pump(0.3)
def spot(name, role=None):
    n = settings_node(name, role); n.clear_cache_single(); r = n.get_extents(Atspi.CoordType.WINDOW); w = next(w for w in reversed(windows()) if "Settings" in w[5] or w[5] == "Settings")
    return w[0] + r.x + r.width / 2, w[1] + r.y + r.height / 2
def click_on(name, role=None): click(*spot(name, role)); pump(0.35)
def set_value(name, v): settings_node(name, "slider").get_value_iface().set_current_value(v); pump(0.2)
def file(name):
    try: return json.load(open(f"{CONFIG}/{name}.json"))
    except (OSError, ValueError): return {}
def stored(name, test): return wait(lambda: test(file(name)), 4)
def pick(name, text):
    """Chooses from a button with a menu."""
    do(name); wait(popups); pump(0.3); m = next(n for n in all_nodes() if n.get_role_name() == "menu"); found = [n for n in children(m) if (n.get_name() or "").startswith(text)]
    check(f"{name} offers {text}", bool(found), items(m)); found[0].get_action_iface().do_action(0); wait(lambda: not popups()); settle()
