#!/usr/bin/env python3
"""Disk Utility with disk images only: making, erasing, dividing, renaming, checking, encrypting, copying. The disks of the computer are only looked at. SHELL_BAR=1."""
import json
from app_rig import *
app = App("DiskUtility", "Disk Utility", "/tmp/disk-home"); HOME = app.home
def loops(): return [d for d in json.loads(subprocess.run(["/usr/sbin/losetup", "-J", "-l"], capture_output=True, text=True).stdout or '{"loopdevices":[]}')["loopdevices"] if HOME in (d["back-file"] or "")]
def away():
    for d in loops():
        for m in subprocess.run(["lsblk", "-nrpo", "NAME,TYPE,MOUNTPOINT", d["name"]], capture_output=True, text=True).stdout.splitlines()[::-1]:
            name, kind, *at = m.split(" ")
            if at and at[0]: subprocess.run(["sudo", "umount", name])
            if kind == "crypt": subprocess.run(["sudo", "cryptsetup", "close", name])
        subprocess.run(["sudo", "losetup", "-d", d["name"]])
away(); shutil.rmtree(HOME, ignore_errors=True); os.makedirs(HOME)
import atexit; atexit.register(away)
def tree():
    subprocess.run(["sudo", "udevadm", "settle"]); d = loops()
    return json.loads(subprocess.run(["lsblk", "-Jbo", "NAME,TYPE,FSTYPE,LABEL,SIZE,MOUNTPOINT,PTTYPE", d[0]["name"]], capture_output=True, text=True).stdout)["blockdevices"][0] if d else {}
def parts(): return sorted(tree().get("children", []), key=lambda p: p["name"])
def says(part): return any(part in t for t in steady(app.said)())
def sees(name, part, time=8): check(name, wait(lambda: says(part), time), [t[:60] for t in steady(app.said)()][-45:])
def field(name): return app.nodes(name, TEXT + ("password text",))[-1]
def fill(name, text): x, y, w, h = app.place(field(name)); click(x + w / 2, y + h / 2); key(CMD, e.KEY_A); type_text(text); pump(0.3)
def ready(): check("nothing is going on", wait(lambda: not any(t.endswith("…") and t.split(" ")[0] in ("Erasing", "Adding", "Deleting", "Checking", "Changing", "Renaming", "Unlocking", "Closing") for t in steady(app.said)()), 40), app.said()[-30:]); settle(); pump(0.4)

app.launch(); sees("the disks are there", "Inside", 12); settle(); pump(0.5); shot("1-computer")
check("the system's disk can't be erased", says("Larkspur runs from this disk") and not app.has("Erase…", BUTTON), app.said())
def enabled(name): return any(n.get_state_set().contains(Atspi.StateType.ENABLED) for n in app.nodes(name, BUTTON))
check("the Mac's tools are in the toolbar", all(app.nodes(t, BUTTON) for t in ("First Aid", "Partition", "Erase", "Restore", "New Image")), app.said()[:20]); check("and Erase is off for it", not enabled("Erase") and enabled("First Aid"))
IMAGE = HOME + "/Test.img"; key(CMD, e.KEY_N); wait(lambda: app.nodes("Size", TEXT)); settle(); fill("Name", "Holiday"); fill("Size", "900 MB"); settle(); shot("2-new"); app.press("Next…"); app.answer_dialog(IMAGE)
check("a new image", wait(lambda: len(parts()) == 1 and parts()[0]["fstype"] == "exfat" and parts()[0]["label"] == "Holiday", 25), tree()); sees("is shown", "Test.img"); ready(); shot("3-image")
check("it can be used", wait(lambda: parts()[0]["mountpoint"]), tree())
app.press("Erase…"); wait(lambda: app.nodes("Name", TEXT)); settle(); fill("Name", "Larks"); fill_to = app.nodes("Format", ("combo box", "push button", "button", "menu button")); check("the format can be chosen", bool(fill_to), app.said()[-20:]); fill_to[-1].do_action(0); pump(0.4); app.pick("Ext4"); settle(); shot("4-erase"); app.press("Erase")
check("another format", wait(lambda: len(parts()) == 1 and parts()[0]["fstype"] == "ext4" and parts()[0]["label"] == "Larks", 30), tree()); ready()
app.press("Larks"); sees("the part", "used"); settle(); shot("5-part"); place = parts()[0]["mountpoint"]; open(place + "/keep.txt", "w").write("still here")
app.press("Rename…"); wait(lambda: app.nodes("Name", TEXT)); settle(); fill("Name", "Nest"); shot("5b-rename"); app.press("Rename"); check("another name", wait(lambda: parts()[0]["label"] == "Nest", 20), tree()); ready()
app.press("Change Size…"); wait(lambda: app.nodes("Size", TEXT), 10); settle(); fill("Size", "400 MB"); settle(); shot("6-size"); app.press("Change Size"); check("smaller", wait(lambda: 380e6 < parts()[0]["size"] < 410e6, 40), tree()); ready()
check("and nothing is lost", wait(lambda: parts()[0]["mountpoint"], 10) and open(parts()[0]["mountpoint"] + "/keep.txt").read() == "still here", tree())
app.press("Unmount"); check("Unmount in the toolbar closes it", wait(lambda: not parts()[0]["mountpoint"], 20), tree()); check("and offers to mount it", wait(lambda: app.nodes("Mount", BUTTON)), app.said()[-20:]); ready(); shot("6b-unmounted")
app.press("Mount"); check("Mount opens it again", wait(lambda: parts()[0]["mountpoint"], 20), tree()); ready()
app.press("Check…"); app.press("Check"); sees("it is in order", "is in order", 30); settle(); shot("7-checked"); app.press("OK"); ready()
app.press("Test.img"); sees("free space", "Free Space"); settle(); app.press("Add a Part"); wait(lambda: app.nodes("Name", TEXT)); settle(); fill("Name", "Secret"); app.nodes("Encrypt with a password")[-1].do_action(0); settle()
fill("Password", "lark spur 9"); fill("Password Again", "lark spur 8"); check("a slip is noticed", wait(lambda: says("not the same")), app.said()[-12:]); fill("Password Again", "lark spur 9"); settle(); shot("8-add"); app.press("Add")
check("an encrypted part", wait(lambda: len(parts()) == 2 and parts()[1]["fstype"] == "crypto_LUKS" and parts()[1].get("children"), 60), tree()); ready(); shot("9-two")
app.press("Secret"); settle(); pump(0.3); app.press("Lock"); check("it is locked", wait(lambda: not parts()[1].get("children"), 20), tree()); ready(); shot("a-locked")
app.press("Unlock…"); settle(); type_text("wrong one"); pump(0.3); app.press("Unlock"); sees("not with another password", "not right", 20); settle(); type_text("lark spur 9"); pump(0.3); app.press("Unlock"); check("but with its own", wait(lambda: parts()[1].get("children"), 30), tree()); ready(); shot("b-open")
app.press("Test.img"); settle(); pump(0.3); shot("c-divided")
app.press("Eject"); check("it goes away", wait(lambda: not loops(), 25), loops()); ready()
app.launch(IMAGE); check("and comes back with a double click", wait(lambda: len(parts()) == 2, 15), tree()); sees("as it was", "Test.img"); ready()
app.press("Nest"); settle(); app.press("Delete…"); app.press("Delete"); check("a part is deleted", wait(lambda: len(parts()) == 1, 20), tree()); ready()
check("nothing crashed", not app.crashed(), app.crashed()); finish()
