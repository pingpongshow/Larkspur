#!/usr/bin/env python3
"""Stands in for larkspur-disk in tests of Settings. Its "disk" is a file of JSON,
$FAKE_DISK, and it never touches a real one. FAKE_DISK_CHIP=1 pretends a chip."""
import getpass, json, os, sys, time
path = os.environ["FAKE_DISK"]; chip = bool(os.environ.get("FAKE_DISK_CHIP")); r = json.load(sys.stdin); trouble = None
d = json.load(open(path)) if os.path.exists(path) else dict(on=False, drive=False, openedWith="open")
def opens(): return r.get("key") == d.get("password") or (r.get("key") or "").replace("-", "") == d.get("recovery", "").replace("-", "") or r.get("key") is None and d["openedWith"] == "recovery-drive"
c = r["command"]; time.sleep(0.2 if c == "state" else 0.5)
if c == "turnOn":
    if sys.argv[1] != "larkspur-disk-on": trouble = "not allowed"
    else: d.update(on=True, password=r["password"], recovery=r["recoveryKey"], drive="drive" in r, openedWith="password")
elif c != "state" and not opens(): trouble = "That is not the password of this disk."
elif c == "turnOff": d.update(on=False, drive=False)
elif c == "changePassword": d.update(password=r["password"], openedWith="password")
elif c == "newRecoveryKey": d.update(recovery=r["recoveryKey"])
elif c == "addDrive": d.update(drive=True)
elif c == "removeDrives": d.update(drive=False)
json.dump(d, open(path, "w"))
out = dict(canBeEncrypted=True, isEncrypted=d["on"], hasChip=chip, usesChip=chip and d["on"], hasDrive=d["drive"], openedWith=d["openedWith"], user=getpass.getuser() if d["on"] else "",
           drives=[dict(path="/dev/test5p1", id="1", title="HOLIDAY", size=30_900_000_000)])
if trouble: out["trouble"] = trouble
print(json.dumps(out)); sys.exit(bool(trouble))
