#!/usr/bin/env python3
"""The login screen, with a pretended greetd and pretended accounts. Needs STATUS=1 without
SHELL_BAR, LARKSPUR_LOGIN=1, LARKSPUR_LOCK, and GREETD_SOCK, LARKSPUR_LOGIN_WINDOW=/tmp/shell/login-window.json
and so on in LARKSPUR_LOCK's command."""
import subprocess
from status_rig import *
def lock(): return dict(p.split("=") for p in mdbg.send("lock").split())
def login(): return next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "Login")
@steady
def seen(): return [n.get_name() or Atspi.Text.get_text(n, 0, -1) for n in everything(login()) if n.get_role_name() in ("label", "heading", "static")]
@steady
def offers(): return [n.get_name() for n in everything(login()) if "button" in n.get_role_name()]
def entry(name): return next(n for n in everything(login()) if n.get_name() == name and n.get_role_name() in ("text", "entry", "password text"))
def focused(name): return entry(name).get_state_set().contains(Atspi.StateType.FOCUSED)
def press_on(name):
    r = next(n for n in everything(login()) if n.get_name() == name and "button" in n.get_role_name()).get_extents(Atspi.CoordType.WINDOW); click(r.x + r.width / 2, r.y + 20)
def asked(): return [json.loads(l) for l in open("/tmp/shell/greetd.log")]
LOOK = "/tmp/shell/login-window.json"
if os.path.exists(LOOK): os.remove(LOOK)
def running(): return subprocess.run(["systemctl", "--user", "is-active", "larkspur"], capture_output=True, text=True).stdout.strip() == "active"

check("it waits for somebody", wait(lambda: lock()["shown"] == "1.00" and lock()["login"] == "true" and lock()["locked"] == "true", 10), lock())
check("with everybody who can log in", wait(lambda: "Robin Fields" in seen() and {"Kim Meadow", "Other…"} <= set(offers())), (seen(), offers())); calm(); shot("1-login")
check("and ways to turn the computer off", {"Sleep", "Restart", "Shut Down"} <= set(offers()), offers()); check("the password field is ready", wait(lambda: focused("Password")), None)
for keys in [(e.KEY_LEFTCTRL, e.KEY_LEFTMETA, e.KEY_Q), (e.KEY_LEFTMETA, e.KEY_SPACE), (e.KEY_LEFTMETA, SHIFT, e.KEY_Q), (e.KEY_LEFTMETA, e.KEY_Q), (e.KEY_LEFTCTRL, e.KEY_UP)]: key(*keys)
time.sleep(0.4); check("shortcuts of the desktop do nothing", running() and lock()["shown"] == "1.00", lock())
type_text("wrong"); key(e.KEY_ENTER); check("a wrong password", wait(lambda: "The password is wrong." in seen()), seen()); calm(); shot("2-wrong"); check("leaves nothing behind", asked()[-1]["type"] == "cancel_session", asked())
press_on("Other…"); check("somebody else types a name first", wait(lambda: focused("Account name")), seen()); calm(); shot("3-other"); type_text("ada"); key(e.KEY_ENTER); check("then the password", wait(lambda: focused("Password")), None)
type_text("wrong"); key(e.KEY_ENTER); check("it does not say which of them is wrong", wait(lambda: "The name or the password is wrong." in seen()), seen()); check("the name was right", [m["username"] for m in asked() if m["type"] == "create_session"][-1] == "ada", asked()); calm(); shot("4-other-wrong")
press_on("Kim Meadow"); check("a click chooses", wait(lambda: "Kim Meadow" in seen() and "Robin Fields" in offers()), (seen(), offers())); calm(); shot("5-kim")
fake("log.clear()"); press_on("Sleep"); check("sleep", wait(lambda: "suspend" in said()), said()); press_on("Restart"); press_on("Shut Down"); check("restart and shut down", wait(lambda: "reboot" in said() and "power off" in said()), said())
# --- As set in Settings › Lock Screen
json.dump({"message": "Found it? Call 555 0100", "showsPowerButtons": False, "listsUsers": False}, open(LOOK, "w")); subprocess.run(["pkill", "-9", "-x", "Login"])
check("a message for whoever finds it", wait(lambda: lock()["connected"] == "true" and "Found it? Call 555 0100" in seen(), 8), seen()); check("names are typed instead of chosen", wait(lambda: focused("Account name")) and "Kim Meadow" not in offers() and "Robin Fields" not in seen(), (seen(), offers()))
check("and no buttons to turn it off", not {"Sleep", "Restart", "Shut Down"} & set(offers()), offers()); calm(); shot("6-settings")
os.remove(LOOK)
subprocess.run(["pkill", "-9", "-x", "Login"]); check("killed, it comes back", wait(lambda: lock()["connected"] == "true" and lock()["shown"] == "1.00", 8) and wait(lambda: "Robin Fields" in seen()), lock()); calm()
wait(lambda: focused("Password")); type_text("larkspur"); key(e.KEY_ENTER); check("the right password starts the session", wait(lambda: asked()[-1]["type"] == "start_session"), asked()); check("the right one", asked()[-1]["cmd"] == ["/usr/lib/larkspur/bin/larkspur-session"], asked()[-1])
check("and the login screen makes room", wait(lambda: not running(), 6), None); check("it remembers who", open("/tmp/shell/last").read() == "dev", open("/tmp/shell/last").read())
finish()
