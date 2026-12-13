#!/usr/bin/env python3
"""Our Terminal together with the rest of the system. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
import atexit, settings_rig
PROGRAM = os.path.expanduser("~/larkspur/apps/Terminal/.build/release/Terminal"); APPS = [HOME + "/.local/share/applications", "/tmp/shell/data/applications"]
env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "HOME": HOME, "CFFIXED_USER_HOME": HOME, "XDG_CONFIG_HOME": HOME + "/.config"}
def entry(id, name, command, **more):
    for folder in APPS:
        os.makedirs(folder, exist_ok=True)
        with open(f"{folder}/{id}.desktop", "w") as f: f.write(f"[Desktop Entry]\nType=Application\nName={name}\nExec={command}\n" + "".join(f"{k}={v}\n" for k, v in more.items()))
entry("org.larkspur.Terminal", "Terminal", PROGRAM, Icon="org.larkspur.Terminal", StartupWMClass="Terminal", Categories="System;TerminalEmulator;")
entry("zebra-counter", "Zebra Counter", "sh -c 'echo counting zebras; exec sleep 50'", Terminal="true")
terminal = subprocess.Popen([PROGRAM, "--background"], env=env, stdout=open("/tmp/terminal.log", "w"), stderr=subprocess.STDOUT); atexit.register(terminal.kill)
wait(lambda: len(shown()) == 9); settle(); time.sleep(1.5)
def shells(): return [w for w in windows() if w[5] in ("Terminal", "org.larkspur.Terminal") and w[4] != "hidden"]
def names():
    for a in children(Atspi.get_desktop(0)):
        if a.get_name() == "Terminal": return sorted(w.get_name() for w in children(a))
    return []
names = steady(names)
def text(): return "\n".join(Atspi.Text.get_text(n.get_text_iface(), 0, Atspi.Text.get_character_count(n.get_text_iface())) for a in children(Atspi.get_desktop(0)) if a.get_name() == "Terminal" for n in everything(a) if role(n) == "terminal")

check("waits in the background without a window", terminal.poll() is None and not shells(), shells())
# --- From Files
right_click(icon("Letters")); shot("1-menu"); pick("New Terminal at Folder"); check("a Terminal in that folder", wait(lambda: any(n.startswith("Letters — bash") for n in names())), names()); settle(); shot("2-there")
check("in front", windows()[-1][5] in ("Terminal", "org.larkspur.Terminal"), windows()); key(CMD, e.KEY_W); check("closed", wait(lambda: not shells()), shells()); check("and it still runs", terminal.poll() is None)

# --- An app that needs a terminal, from the search panel
key(CMD, e.KEY_SPACE); time.sleep(0.6); type_text("zebra"); time.sleep(0.8); shot("3-search"); key(e.KEY_ENTER)
check("an app without windows gets one", wait(lambda: "counting zebras" in text()), (names(), text()[:200])); settle(); shot("4-app")
key(CMD, e.KEY_W); time.sleep(0.5); shot("5-asks"); key(e.KEY_ENTER); check("and ends with it", wait(lambda: not shells()) and wait(lambda: subprocess.run(["pgrep", "-fx", "sleep 50"], capture_output=True).returncode != 0), shells())

check("without trouble", "rror" not in open("/tmp/terminal.log").read() and "rash" not in open("/tmp/terminal.log").read(), open("/tmp/terminal.log").read()[-500:])
finish()
