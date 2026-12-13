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

# --- A server without a folder, favorites, and what is in the network
def buttons(name): return [n for n in everything(files()) if n.get_name() == name and "button" in n.get_role_name()]
def enabled(name): return buttons(name)[-1].get_state_set().contains(Atspi.StateType.ENABLED)
def favorites(): return [n.get_name() for n in children(node("Favorite Servers"))]
key(CMD, e.KEY_K); wait(lambda: "Connect to Server" in titles()); pump(0.4); check("the last address is there", "smb://127.0.0.1/Share" in [Atspi.Text.get_text(n, 0, -1) for n in everything(files()) if n.get_name() == "Server Address"])
key(CMD, e.KEY_A); type_text("127.0.0.1"); pump(0.3); buttons("Add to Favorites")[-1].do_action(0); check("a favorite", wait(lambda: favorites() == ["smb://127.0.0.1"]), favorites()); check("is there once", wait(lambda: not enabled("Add to Favorites"))); shot("9-favorite")
buttons("Recent Servers")[-1].do_action(0); pump(0.6); shot("10-recent"); key(e.KEY_ESC); pump(0.4); buttons("More")[-1].do_action(0); pump(0.6); shot("11-more"); key(e.KEY_ESC); pump(0.4)
buttons("Help")[-1].do_action(0); pump(0.8); shot("12-help"); key(e.KEY_ENTER); pump(0.6)
buttons("Browse")[-1].do_action(0); check("finds servers in the network", wait(lambda: any("File Sharing" in n.get_name() for n in children(node("Servers"))), 25)); pump(0.5); shot("13-browse"); key(e.KEY_ESC); pump(0.6)
buttons("Connect")[-1].do_action(0); check("a server alone asks who one is", wait(lambda: has("Password", inside=files()), 15)); time.sleep(0.5); type_text("testing"); key(e.KEY_ENTER)
check("and offers its folders", wait(lambda: node("Folders") and [n.get_name() for n in children(node("Folders"))] == ["Public", "Share"], 20)); pump(0.5); shot("14-folders"); key(e.KEY_ENTER)
check("which opens without asking again", wait(lambda: "Notice.txt" in shown(), 20), titles()); shot("15-public")
name = next(n.get_name() for n in children(node("Places")) if "127.0.0.1" in n.get_name()); right_click(place(name)); pick(f"Eject “{name}”"); check("ejected", wait(lambda: not has(name), 10))
key(CMD, e.KEY_K); wait(lambda: "Connect to Server" in titles()); pump(0.4); row = next(n for n in children(node("Favorite Servers"))); row.do_action(0); pump(0.3); buttons("Remove from Favorites")[-1].do_action(0); check("no favorite any more", wait(lambda: favorites() == []), favorites()); key(CMD, e.KEY_W); check("closed", wait(lambda: "Connect to Server" not in titles()), titles())
check("it still runs", "crashed" not in open(LOG).read())
finish()
