#!/usr/bin/env python3
"""Software Update: looking, installing, what is told, and going back, with updates that are only pretended. SHELL_BAR=1 STATUS=1."""
from settings_rig import *
STATE = os.environ.get("LARKSPUR_UPDATE_STATE", "/tmp/shell/update/update.json"); os.makedirs(os.path.dirname(STATE), exist_ok=True)
for f in (STATE, STATE + ".asked"):
    if os.path.exists(f): os.remove(f)
os.environ.update(LARKSPUR_UPDATE_TOOL=os.path.expanduser("~/larkspur/tests/apps/fake_update.py"), LARKSPUR_UPDATE_STATE=STATE)
def asked(): return [json.loads(l) for l in open(STATE + ".asked")] if os.path.exists(STATE + ".asked") else []
def state(**more): json.dump(dict(kind="current", version="", notes="", size=0, part=0, checked=time.time(), problem="", returned="", other="") | more, open(STATE + ".t", "w")); os.rename(STATE + ".t", STATE)
def has(text): return any(text in t for t in texts())
def press(name): settings_node(name, "button" if any(n.get_role_name() == "button" for n in all_nodes()) else "push button").get_action_iface().do_action(0); pump(0.4)

start_settings("update"); check("nobody has looked", wait(lambda: has("Nobody has looked yet."), 8), texts()); settle(); shot("1-first")
press("Look Now"); check("it looks", wait(lambda: has("0.2.1 is available")), texts()); check("with its size", has("1.6 GB") or has("1.7 GB"), texts()); check("and what is new", has("Mail sorts")); settle(); shot("2-available")
check("without a word about a version before", not has("Go Back…"))
press("Update Now"); check("it installs", wait(lambda: has("Installing Larkspur 0.2.1")), texts()); check("and tells how far", wait(lambda: has("50%") or has("60%"), 8), texts()); shot("3-installing")
check("then a restart finishes it", wait(lambda: has("is installed."), 12), texts()); settle(); shot("4-ready"); check("it was asked once", [a[0] for a in asked()] == ["larkspur-update-look", "larkspur-update-change"], asked())
press("Restart…"); check("the menu bar asks first", wait(lambda: any("restart your computer" in t for w in window_names() for t in text_of(w))), window_names()); settle(); shot("5-restart"); key(e.KEY_ESC); settle()
state(other="0.1.0"); check("the version before is there", wait(lambda: has("Go Back…"), 5), texts()); press("Go Back…"); check("it asks", wait(lambda: has("Go back to Larkspur 0.1.0?")), texts()); settle(); shot("6-back"); key(e.KEY_ESC); pump(0.5); check("Escape does nothing", not any("goBack" in str(a) for a in asked()), asked())
state(returned="0.2.1"); check("one that did not start is told", wait(lambda: has("did not start."), 5), texts()); settle(); shot("7-returned")
state(problem="The server for updates can’t be reached."); check("a problem is told", wait(lambda: has("can’t be reached"), 5), texts()); settle(); shot("8-problem")
n = len(asked()); settings_node("Install updates").get_action_iface().do_action(0); check("a switch is kept", wait(lambda: any(a[1] and a[1].get("settings", {}).get("_0", {}).get("installs") for a in asked()[n:])), asked()[n:])
check("Settings is still there", not ended()); finish()
