#!/usr/bin/env python3
"""Stands in for larkspur-install, for tests of the installer's window. It never
touches a disk. Orders are written to $FAKE_INSTALL_ORDER; FAKE_INSTALL_FAILS=1
makes it fail in the middle, FAKE_INSTALL_DISKS=1 shows a single disk."""
import json, os, sys, time

def part(path, size, type, name="", fs="", label="", start=0):
    return dict(path=path, start=start, size=size, type=type, name=name, fileSystem=fs, label=label, mounts=[], id=path[-1])
def disk(path, size, model, connection="nvme", parts=(), **more):
    return {**dict(path=path, size=size, model=model, connection=connection, isRemovable=False, isReadOnly=False, serial="1", table="gpt" if parts else "", parts=list(parts), isOurs=False), **more}
DISKS = [
    disk("/dev/test0", 512_110_190_592, "Test Drive 980", parts=[
        part("/dev/test0p1", 272_629_760, "c12a7328-f81f-11d2-ba4b-00a0c93ec93b", "EFI system partition", "vfat"),
        part("/dev/test0p2", 16_777_216, "e3c9e316-0b5c-4db8-817d-f92df00215ae"),
        part("/dev/test0p3", 510_900_000_000, "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7", "Basic data partition", "ntfs", "Windows", start=300_000_000)]),
    disk("/dev/test1", 2_000_398_934_016, "Second Drive", "sata"),
    disk("/dev/test4", 1_000_204_886_016, "Shared Drive", parts=[
        part("/dev/test4p1", 272_629_760, "c12a7328-f81f-11d2-ba4b-00a0c93ec93b", "EFI system partition", "vfat", start=1 << 20),
        part("/dev/test4p2", 16_777_216, "e3c9e316-0b5c-4db8-817d-f92df00215ae", start=273_678_336),
        part("/dev/test4p3", 600_000_000_000, "ebd0a0a2-b9e5-4433-87c0-68b6b72699c7", "Basic data partition", "ntfs", "Windows", start=290_455_552)]),
    disk("/dev/test2", 15_500_000_000, "Small Stick", "usb"),
    disk("/dev/test5", 31_000_000_000, "Flash Drive", "usb", parts=[part("/dev/test5p1", 30_900_000_000, "0xc", fs="vfat", label="HOLIDAY", start=1 << 20)]),
    disk("/dev/test3", 62_000_000_000, "Larkspur Stick", "usb", isOurs=True),
]
if sys.argv[1:] == ["--repair"]:
    # A Larkspur on a disk with two users and two versions; FAKE_REPAIR notes what was asked.
    r = json.load(sys.stdin); note = os.environ.get("FAKE_REPAIR", "/tmp/welcome/repair"); locked = os.path.exists(note + ".locked"); time.sleep(0.3)
    open(note, "a").write(json.dumps(r) + "\n")
    s = dict(isThere=True, isEncrypted=locked, usesChip=False, users=[], owner="sam" if locked else "", versions=["0.1.2", "0.1.1"], current="0.1.2")
    if locked and r["command"] != "startOther" and r.get("key") not in (None, "right key"): s["trouble"] = "That is not the password of this disk."
    elif not locked or r.get("key"): s["users"] = [dict(name="sam", fullName="Sam Miller"), dict(name="kim", fullName="Kim")]
    print(json.dumps(s)); sys.exit(0)
if sys.argv[1:] == ["--list"]:
    print(json.dumps(DISKS[1:2] if os.environ.get("FAKE_INSTALL_DISKS") else DISKS))
    sys.exit()
order = json.load(sys.stdin)
if path := os.environ.get("FAKE_INSTALL_ORDER"): open(path, "w").write(json.dumps(order))
def tell(**news): print(json.dumps({**dict(isDone=False, hasChangedDisk=False), **news}), flush=True); time.sleep(.25)
tell(step="checking", part=0)
tell(step="partitioning", part=.02)
for i in range(1, 7): tell(step="copying", part=.1 * i)
if os.environ.get("FAKE_INSTALL_FAILS"):
    tell(trouble="The system did not arrive on the disk as it should.", hasChangedDisk=True)
    sys.exit(1)
if "recoveryKey" in order: tell(step="encrypting", part=.78)
tell(step="settingUp", part=.84)
tell(step="starting", part=.92)
tell(step="finishing", part=1, isDone=True)
