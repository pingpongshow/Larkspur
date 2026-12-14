#!/usr/bin/env python3
"""Privacy & Security: encryption on and off, with a disk that is only pretended. SHELL_BAR=1 STATUS=1."""
from settings_rig import *
import settings_rig
DISK = "/tmp/shell/disk.json"
if os.path.exists(DISK): os.remove(DISK)
os.environ.update(LARKSPUR_DISK_TOOL=os.path.expanduser("~/larkspur/tests/apps/fake_disk.py"), FAKE_DISK=DISK)
def disk(): return json.load(open(DISK))
def has(text): return any(text in t for t in texts())
def press(name): settings_node(name, "button" if any(n.get_role_name() == "button" for n in all_nodes()) else "push button").get_action_iface().do_action(0); pump(0.4)
def field(text): key(CMD, e.KEY_A); type_text(text); pump(0.1)

start_settings("privacy"); check("it is off", wait(lambda: has("Turn On…"), 8), texts()); settle(); shot("1-off")
press("Turn On…"); check("it asks for a password", wait(lambda: has("Encrypt this disk?"))); check("a long one without a chip", has("at least 12")); settle(); shot("2-password")
field("short"); key(e.KEY_TAB); field("short"); press("Continue"); check("a short one is refused", wait(lambda: has("few words are good"))); check("and the question stays", has("Encrypt this disk?"))
key(e.KEY_LEFTSHIFT, e.KEY_TAB); field("a longer password"); key(e.KEY_TAB); field("a longer password"); press("Continue"); check("then the recovery key", wait(lambda: has("Write down the recovery key.")), texts()); settle(); shot("3-key")
check("nothing has happened yet", not disk()["on"]); check("it must be noted", not settings_node("Turn On").get_state_set().contains(Atspi.StateType.SENSITIVE)); settings_node("I have written it down").get_action_iface().do_action(0); pump(0.3); press("Turn On"); check("it turns on", wait(lambda: disk()["on"] and has("Turn Off…")), disk()); settle(); shot("4-on")
check("with the key that was shown", len(disk()["recovery"]) == 71 and disk()["password"] == "a longer password", disk())
press("New Key…"); wait(lambda: has("Make a new recovery key?")); old = disk()["recovery"]; field("a longer password"); press("Continue"); wait(lambda: has("Write down the new recovery key.")); settings_node("I have written it down").get_action_iface().do_action(0); pump(0.2); press("Use This Key"); check("a new recovery key", wait(lambda: disk()["recovery"] != old), disk())
pump(0.5); press("Make Recovery Drive"); check("a recovery drive", wait(lambda: has("Make a recovery drive?")), texts()); settle(); shot("5-drive"); field("wrong"); press("Make"); check("a wrong password is told", wait(lambda: has("not the password"))); field("a longer password"); press("Make"); check("it is made", wait(lambda: disk()["drive"] and has("One opens the disk.")), disk()); settle(); shot("6-drive")
press("Turn Off…"); wait(lambda: has("Turn off encryption?")); settle(); shot("7-turn-off"); field("a longer password"); key(e.KEY_ENTER); pump(0.6); check("Return does not turn it off", disk()["on"]); press("Turn Off"); check("the button does", wait(lambda: not disk()["on"] and has("Turn On…")), disk())

# --- Somebody forgot the password
json.dump(dict(on=True, drive=False, openedWith="recovery-key", password="lost one", recovery=old), open(DISK, "w")); settings_rig.app.kill(); settings_rig.app.wait(); os.environ["FAKE_DISK_CHIP"] = "1"; start_settings("privacy")
check("it offers a new password", wait(lambda: has("Choose a new password")), texts()); settle(); shot("8-forgotten"); press("Choose…"); wait(lambda: has("Choose a new password.")); key(e.KEY_LEFTSHIFT, e.KEY_TAB); key(e.KEY_LEFTSHIFT, e.KEY_TAB); field("lark42"); key(e.KEY_TAB); field("lark42"); key(e.KEY_TAB); field(old); settle(); shot("9-new"); press("Change"); check("the recovery key is enough for it, and with a chip it may be short", wait(lambda: disk()["password"] == "lark42"), disk()); check("then it is quiet again", wait(lambda: not has("If you forgot the password")), texts())
check("Settings is still there", not ended()); finish()
