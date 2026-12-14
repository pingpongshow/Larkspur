#!/usr/bin/env python3
"""The app Snapshots, with snapshots that are ordinary folders. SHELL_BAR=1 FILES=1 APP="sleep infinity"."""
from app_rig import *
import re, shutil
T = "/tmp/snapshots-test"; shutil.rmtree(T, ignore_errors=True); ME = T + "/home/me"; HERE = T + "/here"
def put_file(path, text, age): os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "w").write(text); os.utime(path, (time.time() - age,) * 2)
def name(age): return time.strftime("%Y-%m-%dT%H-%M-%SZ", time.gmtime(time.time() - age))
put_file(ME + "/Documents/Letter.txt", "first words", 9 * 86400); put_file(ME + "/Documents/Plan.txt", "a plan", 9 * 86400); put_file(ME + "/Documents/Trip/Map.txt", "a map", 9 * 86400); put_file(ME + "/.hidden", "x", 9 * 86400)
OLD, MID, NEW = name(8 * 86400), name(3 * 3600), name(3600)
shutil.copytree(T + "/home", f"{HERE}/{OLD}"); put_file(ME + "/Documents/Letter.txt", "second words, more of them", 86400); shutil.copytree(T + "/home", f"{HERE}/{MID}"); shutil.copytree(T + "/home", f"{HERE}/{NEW}")
put_file(ME + "/Documents/Letter.txt", "third", 60); shutil.rmtree(ME + "/Documents/Trip")
DISKS = [dict(path="/dev/test1", size=1_000_204_886_016, model="Backup Drive", connection="usb", isRemovable=True, isReadOnly=False, serial="1", table="gpt", isOurs=False, parts=[dict(path="/dev/test1p1", start=1 << 20, size=10 ** 12, type="ebd0a0a2-b9e5-4433-87c0-68b6b72699c7", name="", fileSystem="exfat", label="HOLIDAY", mounts=[], id="1")])]
json.dump(DISKS, open(T + "/disks.json", "w"))
app = App("Snapshots", "Snapshots", T + "/home/me"); app.env |= dict(LARKSPUR_SNAPSHOTS=HERE, LARKSPUR_SNAPSHOTS_DISK=T + "/disk", LARKSPUR_SNAPSHOTS_BASE=T + "/home", LARKSPUR_SNAPSHOTS_TOOL=os.path.expanduser("~/larkspur/tests/apps/fake_snapshots.py"), LARKSPUR_SNAPSHOTS_SETTINGS=T + "/settings.json", LARKSPUR_SNAPSHOTS_STATE=T + "/state.json", LARKSPUR_SNAPSHOTS_DISKS=T + "/disks.json")
def asked(): return [json.loads(l) for l in open(T + "/asked.json")] if os.path.exists(T + "/asked.json") else []
def items(of): return [n for n in app.nodes(None, ("list item",)) if any(p and p.get_name() == of for p in (n.get_parent(), n.get_parent() and n.get_parent().get_parent()))]
def moments(): return [s for s in set(app.said()) if re.search(r"^(\w+, \d+ \w+ at )?\d+:\d\d\s?[AP]M$", s)]
def files(): return [n.get_name() for n in items("Files")]
def has(text): return any(text in f for f in files())
def row(text): x, y, w, h = app.place(next(n for n in items("Files") if n.get_name().startswith(text))); return x + w / 2, y + h / 2
def double(text): click(*row(text)); click(*row(text)); pump(0.5); settle()
app.launch(); check("the window comes with its moments", wait(lambda: len(moments()) >= 3 and has("Documents"), 10), app.said()); settle(); pump(0.5); shot("1-home"); check("not hidden files", not has(".hidden"))
double("Documents"); check("a folder opens as it was", wait(lambda: has("Trip") and has("Letter.txt")), app.said()); check("what is gone is told", has("Not there any more"), app.said()); check("what changed too", has("Changed since")); settle(); shot("2-documents")
click(*row("Trip")); pump(0.4); app.press("Restore"); check("a deleted folder comes back", wait(lambda: os.path.exists(ME + "/Documents/Trip/Map.txt"), 6)); check("and that is said", wait(lambda: app.has("“Trip” is back.")), app.said()); settle(); shot("3-back")
click(*row("Letter.txt")); pump(0.4); app.press("Restore"); check("a changed file asks first", wait(lambda: app.has("“Letter.txt” is there already.")), app.said()); settle(); pump(0.3); shot("4-ask"); app.press("Keep Both"); pump(0.5)
check("both are there", wait(lambda: len([f for f in os.listdir(ME + "/Documents") if f.startswith("Letter")]) == 2), os.listdir(ME + "/Documents")); check("the one of now as it was", open(ME + "/Documents/Letter.txt").read() == "third")
click(*row("Letter.txt")); pump(0.4); app.press("Restore"); wait(lambda: app.has("“Letter.txt” is there already.")); app.press("Replace"); check("or it is replaced", wait(lambda: open(ME + "/Documents/Letter.txt").read().startswith("second")), os.listdir(ME + "/Documents"))
trash = [os.path.join(d, f) for d, _, fs in os.walk(ME + "/.local/share/Trash") for f in fs]; check("the replaced one is in the Trash", any("Letter" in f for f in trash), trash)
key(CMD, e.KEY_UP); check("up leads home", wait(lambda: has("Documents") and not has("Trip")), app.said())
p = subprocess.run([os.path.expanduser("~/larkspur/apps/Snapshots/.build/release/Snapshots"), ME + "/Documents/Letter.txt"], env=app.env, timeout=20); check("a file can be asked for", wait(lambda: len(moments()) == 2 and app.has("Show All Moments"), 6), app.said()); settle(); shot("5-versions"); app.press("Show All Moments"); check("and all come back", wait(lambda: len(moments()) == 3), len(moments()))
app.press("Take a Snapshot Now"); check("one can be taken", wait(lambda: len(moments()) == 4, 8), len(moments())); check("without rights", asked()[-1][0] == "larkspur-snapshots-ask", asked())
key(CMD, e.KEY_COMMA); check("the settings come", wait(lambda: app.has("Backup Disk")), app.said()); settle(); pump(0.4); shot("6-settings"); app.press("Choose Disk…"); check("the disk is offered", wait(lambda: app.has("Which disk should have the backups?"), 6), app.said()); settle(); pump(0.3); shot("7-disk"); app.press("Continue")
check("a password is asked for", wait(lambda: app.has("Choose a password for the backups.")), app.said()); settle(); type_text("a few good words"); key(e.KEY_TAB); type_text("a few good words"); app.press("Continue"); check("erasing is a question of its own", wait(lambda: app.has("Erase “Backup Drive”?")), app.said()); settle(); pump(0.3); shot("8-erase")
check("nothing has happened yet", not any("useDisk" in r for _, r in asked())); key(e.KEY_ENTER); pump(0.5); check("Return does not erase", not any("useDisk" in r for _, r in asked()), asked()[-1]); app.press("Erase"); check("then it is used", wait(lambda: app.has("Stop Using…"), 8), app.said()); check("with rights", any(n == "larkspur-snapshots-change" and "useDisk" in r for n, r in asked()), asked()); settle(); pump(1); shot("9-used")
check("nothing crashed", not app.crashed(), app.crashed()); finish()
