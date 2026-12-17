#!/usr/bin/env python3
"""Printers in Settings, with the real CUPS and a printer that only pretends (ippeveprinter). Needs SHELL_BAR=1."""
from settings_rig import *
import tempfile
NAME = "Study Printer"; out = tempfile.mkdtemp()
def cups(*a): return subprocess.run(a, capture_output=True, text=True).stdout
for old in ("Study_Printer", "localhost"): subprocess.run(["/usr/sbin/lpadmin", "-x", old], capture_output=True)
# The printers it adds go again at the end, so that later tests start without one.
import atexit; atexit.register(lambda: [subprocess.run(["/usr/sbin/lpadmin", "-x", old], capture_output=True) for old in ("Study_Printer", "localhost")])
if os.path.exists(mine := os.path.expanduser("~/.cups/lpoptions")): os.remove(mine)  # which one is the default
printer = subprocess.Popen(["/usr/sbin/ippeveprinter", "-p", "8631", "-M", "Larkspur", "-m", "Laser 9", "-l", "Upstairs", "-k", "-d", out, NAME], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(1.5)
atexit.register(printer.kill)
start_settings("printers"); check("the page", settings_window().get_name() == "Printers"); check("no printer at first", wait(lambda: "No printer has been added" in texts(), 8), texts()[-8:])
check("the one in the network is found", wait(lambda: NAME in texts(), 12), texts()[-10:]); time.sleep(0.5); shot("1-found")
do("Add " + NAME); check("it can be added", wait(lambda: "Study_Printer" in cups("lpstat", "-v"), 20), (cups("lpstat", "-v"), texts()[-8:])); check("and is in the list above", wait(lambda: "Add " + NAME not in [n.get_name() for n in all_nodes()] and NAME in texts(), 10), texts()[-10:]); time.sleep(0.5); shot("2-added")
def option(who, what): do("Options for " + who); wait(popups); pump(0.3); m = next(n for n in all_nodes() if n.get_role_name() == "menu"); n = next(n for n in children(m) if n.get_name() == what); n.get_action_iface().do_action(0); wait(lambda: not popups()); settle(); time.sleep(0.4)
option(NAME, "Use as Default"); check("the default", wait(lambda: "Default" in texts(), 8), texts()[-8:])
option(NAME, "Print Test Page"); check("a page waits or is printed", wait(lambda: "Test Page" in texts() or cups("lpstat", "-W", "completed"), 12), texts()[-8:]); shot("3-printing")
check("and comes out", wait(lambda: os.listdir(out), 40), cups("lpstat", "-t"))
option(NAME, "Rename…"); key(CMD, e.KEY_A); type_text("Attic Printer"); key(e.KEY_ENTER); check("another name", wait(lambda: "Attic Printer" in texts(), 8), texts()[-8:])
subprocess.run(["/usr/sbin/cupsdisable", "Study_Printer"]); check("a paused one says so", wait(lambda: any(t.startswith("Paused") for t in texts()), 10), texts()[-8:]); shot("4-paused"); do("Resume Attic Printer"); check("and goes on", wait(lambda: any(t and t.startswith(("Ready", "Printing")) for t in texts()), 10), [t for t in texts() if t and "—" in t]); check("until it is done", wait(lambda: any(t and t.startswith("Ready") for t in texts()), 40), [t for t in texts() if t and "—" in t])
do("Add Printer…"); check("Add Printer opens", wait(lambda: "Add Printer" in [w.get_name() for w in children(root())], 6), [w.get_name() for w in children(root())]); settle(); time.sleep(0.4); shot("5-sheet")
do("Address", "radio button"); settle(); time.sleep(0.3); type_text("two words"); key(e.KEY_ENTER); check("nonsense is no address", wait(lambda: any("not the address" in (t or "") for t in texts()), 4)); settle(); time.sleep(0.4); shot("5-address")
key(CMD, e.KEY_A); type_text("localhost"); settle(); before = set(texts()); key(e.KEY_ENTER)
check("one that is not there is told", wait(lambda: [t for t in texts() if t not in before and t != "Adding…"], 40), texts()[-8:]); check("and not kept", "localhost:" not in cups("lpstat", "-v").replace("for localhost:", "localhost:"), cups("lpstat", "-v")); settle(); time.sleep(0.4); shot("6-failed")
# A driver of the user's own choice, as Select Software… does on the Mac.
key(CMD, e.KEY_A); type_text("localhost:8631"); pick("Use", "Select Software…"); check("the drivers are listed", wait(lambda: "Select Software" in [w.get_name() for w in children(root())], 10), [w.get_name() for w in children(root())]); settle(); time.sleep(0.4)
type_text("DeskJet Series"); settle(); time.sleep(0.3); shot("6b-software"); key(e.KEY_ENTER); check("the list closes", wait(lambda: "Select Software" not in [w.get_name() for w in children(root())], 6)); settle(); time.sleep(0.3); shot("6c-chosen")
do("Add"); check("the printer is added with it", wait(lambda: "DeskJet" in cups("lpoptions", "-p", "localhost"), 30), (cups("lpstat", "-v"), texts()[-6:])); check("and the sheet closes", wait(lambda: "Add Printer" not in [w.get_name() for w in children(root())], 6))
option("Attic Printer", "Remove Printer…"); do("Remove"); check("it can be removed", wait(lambda: "Study_Printer" not in cups("lpstat", "-v"), 10)); check("nothing went wrong", "rror" not in open("/tmp/settings.log").read(), open("/tmp/settings.log").read()[-500:])
finish()
