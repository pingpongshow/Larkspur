#!/usr/bin/env python3
"""Disks and servers in Files. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
SETUP = os.path.dirname(os.path.abspath(__file__)) + "/apps/places_setup.sh"
subprocess.run(["bash", SETUP, "start"], check=True); atexit.register(lambda: subprocess.run(["bash", SETUP, "stop"]))
wait(lambda: len(shown()) == 9); settle()

# --- A disk
def disk(name): return node(name, "list item", node("Places"))
check("no disk yet", not has("HOLIDAY"))
subprocess.run(["udisksctl", "loop-setup", "-f", "/tmp/places/stick.img"], check=True, stdout=subprocess.DEVNULL)
check("a disk that is plugged in appears", wait(lambda: disk("HOLIDAY"), 8)); shot("1-plugged")
click(*place("HOLIDAY")); check("a click opens it", wait(lambda: window().get_name() == "HOLIDAY", 10), titles()); settle()
click(*place("Documents")); wait(lambda: "Alpha.txt" in shown()); carry(icon("Alpha.txt"), place("HOLIDAY")); click(*place("HOLIDAY")); check("dragging to another disk", wait(lambda: shown() == ["Alpha.txt"], 8), shown()); check("copies", on_disk(DOCS + "/Alpha.txt")); shot("2-copied")
click(*icon("Alpha.txt")); key(CMD, e.KEY_BACKSPACE); check("it has a trash of its own", wait(lambda: shown() == []), shown()); click(*place("Trash")); check("which is shown with the others", wait(lambda: shown() == ["Alpha.txt"], 8), shown()); click(*place("HOLIDAY")); wait(lambda: window().get_name() == "HOLIDAY")
right_click(place("HOLIDAY")); pick("Eject “HOLIDAY”"); check("ejected", wait(lambda: not subprocess.run(["findmnt", "-n", "LABEL=HOLIDAY"], capture_output=True, text=True).stdout, 8)); check("the window goes elsewhere", wait(lambda: window().get_name() != "HOLIDAY", 8), titles()); shot("3-ejected")

# --- A server
key(CMD, e.KEY_K); check("Connect to Server", wait(lambda: "Connect to Server" in titles()), titles()); settle(); shot("4-connect")
key(CMD, e.KEY_A); type_text("smb"); key(SHIFT, e.KEY_SEMICOLON); key(e.KEY_SLASH); key(e.KEY_SLASH); type_text("127.0.0.1"); key(e.KEY_SLASH); type_text("Share"); key(e.KEY_ENTER)
check("it asks who one is", wait(lambda: has("Password", inside=files()), 15)); time.sleep(0.5); shot("5-password")
type_text("wrong"); key(e.KEY_ENTER); check("a wrong password is asked again", wait(lambda: any("not right" in (n.get_name() or "") for n in everything(files())), 15)); time.sleep(0.6); shot("6-wrong")
type_text("testing"); key(e.KEY_ENTER); check("connected", wait(lambda: any("Served.txt" in shown() for _ in [0]), 20), titles()); settle(); time.sleep(0.4); shot("7-server")
click(*icon("Served.txt")); key(CMD, e.KEY_D); check("files there can be copied", wait(lambda: on_disk("/tmp/places/share/Served copy.txt"), 8), names_in("/tmp/places/share"))
time.sleep(1); name = next(n.get_name() for n in children(node("Places")) if "127.0.0.1" in n.get_name()); right_click(place(name)); pick(f"Eject “{name}”"); check("disconnected", wait(lambda: not has(name), 10)); check("the window leaves the server", wait(lambda: window().get_name() == "files-home"), titles()); shot("8-disconnected")
check("it still runs", "crashed" not in open(LOG).read())
finish()
