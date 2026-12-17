#!/usr/bin/env python3
"""Settings › Lock Screen: what the login window and the lock screen show for everybody. SHELL_BAR=1 STATUS=1."""
import os
LOOK = "/tmp/shell/login-window.json"
os.environ["LARKSPUR_LOGIN_WINDOW"] = LOOK
from settings_rig import *
if os.path.exists(LOOK): os.remove(LOOK)
def look(): return json.load(open(LOOK)) if os.path.exists(LOOK) else {}

start_settings("lock"); check("Lock Screen", wait(lambda: "Show message when locked" in texts()), texts())
check("as on the Mac", all(t in texts() for t in ("When Switching User", "Login window shows", "Show the Sleep, Restart and Shut Down buttons")), texts())
do("Show message when locked")
check("it asks for the message", wait(lambda: any(n.get_name() == "Message" for n in all_nodes())), texts()); settle()
type_text("Found it? Call 555 0100"); settle(); shot("1-message"); key(e.KEY_ENTER)
check("it is kept for everybody", wait(lambda: look().get("message") == "Found it? Call 555 0100", 6), look())
do("Show the Sleep, Restart and Shut Down buttons"); check("the buttons can go", wait(lambda: look().get("showsPowerButtons") is False, 6), look())
pick("Login window shows", "Name and password"); check("names can be typed instead", wait(lambda: look().get("listsUsers") is False, 6), look())
settle(); time.sleep(0.4); shot("2-page")
check("nothing crashed", not ended()); finish()
