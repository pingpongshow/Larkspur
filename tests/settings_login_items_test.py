#!/usr/bin/env python3
"""Login Items: adding, turning off, removing. SHELL_BAR=1 STATUS=1."""
from settings_rig import *
import settings_rig, shutil
C = "/tmp/shell/config"; shutil.rmtree(C + "/autostart", ignore_errors=True); os.makedirs(C + "/autostart")
def has(text): return any(text in t for t in texts())
def item(id): p = f"{C}/autostart/{id}.desktop"; return open(p).read() if os.path.exists(p) else None
start_settings("login"); check("nothing at first", wait(lambda: has("Nothing opens at login"), 8), texts()); settle(); shot("1-none")
open(C + "/autostart/chat.desktop", "w").write("[Desktop Entry]\nType=Application\nName=Chat\nExec=chat --quiet\n"); check("one that an app has put there comes by itself", wait(lambda: has("Open Chat at login"), 6), texts()); check("with what it starts", has("chat --quiet"))
do("Open Chat at login"); check("off keeps it", wait(lambda: "Hidden=true" in (item("chat") or ""), 4), item("chat")); do("Open Chat at login"); check("and on again", wait(lambda: "Hidden" not in item("chat"), 4), item("chat"))
do("Add App…"); wait(lambda: has("Which app should open at login?"), 4); pick("App", "Calculator"); settle(); shot("2-add"); do("Add"); check("an app is added", wait(lambda: item("org.larkspur.Calculator") and has("Open Calculator at login"), 5), (os.listdir(C + "/autostart"), texts())); settle(); shot("3-two")
do("Remove Chat"); check("and one removed", wait(lambda: item("chat") is None and not has("Open Chat at login"), 5), texts())
finish()
