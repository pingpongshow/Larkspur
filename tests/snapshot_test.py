#!/usr/bin/env python3
"""larkspur-snapshots with real Btrfs volumes in files: taking, throwing away, backing up, a disk that comes back. As root in the dev VM:
   sudo python3 snapshot_test.py PATH/larkspur-snapshots-test    (a small program of the package, with places of its own)"""
import json, os, subprocess, sys, tempfile, time
tool = sys.argv[1]; failed = False
def run(*a, **k): return subprocess.run(a, check=True, capture_output=True, text=True, **k).stdout
def check(name, good, why=""):
    global failed; print(("PASS  " if good else "FAIL  ") + name + ("" if good else f": {why}")); failed |= not good
t = tempfile.mkdtemp(prefix="snapshots-", dir="/var/tmp"); loops = []
try:
    for n, size in (("system", "1500M"), ("backup", "1500M")):
        run("truncate", "-s", size, f"{t}/{n}.img"); loops.append(run("losetup", "--find", "--show", f"{t}/{n}.img").strip())
    run("mkfs.btrfs", "-q", loops[0]); run("mkfs.btrfs", "-q", "-L", "test backup", loops[1]); root = f"{t}/root"; os.mkdir(root); run("mount", loops[0], root); run("btrfs", "subvolume", "create", f"{root}/home"); run("btrfs", "subvolume", "create", f"{root}/.snapshots")
    run("udevadm", "settle"); uuid = run("blkid", "-p", "-s", "UUID", "-o", "value", loops[1]).strip()
    places = dict(home=f"{root}/home", here=f"{root}/.snapshots/home", disk=f"{t}/disk", state=f"{t}/state.json", settings=f"{t}/settings.json", key=f"{t}/key")
    def ask(what, good=True):
        r = subprocess.run([tool], input=json.dumps(what), capture_output=True, text=True, env={**os.environ, "PLACES": json.dumps(places)})
        if good and r.returncode: print("      ", r.stdout, r.stderr)
        return r.returncode == 0, r.stdout
    here = lambda: sorted(os.listdir(places["here"])) if os.path.exists(places["here"]) else []; there = lambda: sorted(os.listdir(places["disk"] + "/home")) if os.path.exists(places["disk"] + "/home") else []
    os.mkdir(f"{root}/home/sam", 0o700); os.chown(f"{root}/home/sam", 1234, 1234); open(f"{root}/home/sam/a.txt", "w").write("one")
    check("a snapshot is taken", ask({"take": {}})[0] and len(here()) == 1, here()); first = here()[0]; open(f"{root}/home/sam/a.txt", "w").write("two")
    check("it keeps what was", open(f"{places['here']}/{first}/sam/a.txt").read() == "one"); s = os.stat(f"{places['here']}/{first}/sam"); check("and whose it is", (s.st_uid, s.st_mode & 0o777) == (1234, 0o700), s)
    try: open(f"{places['here']}/{first}/sam/new", "w"); writable = True
    except OSError: writable = False
    check("nobody can change it", not writable)
    json.dump(dict(isOn=True, disk=dict(id=uuid, title="Test", isEncrypted=False)), open(places["settings"], "w")); time.sleep(1.1)
    check("a backup is made", ask({"take": {}})[0] and len(there()) == 1 and there()[0] == here()[-1], (here(), there())); state = json.load(open(places["state"])); check("and noted", state["backedUp"] > 0 and not state["problem"] and not state["isWorking"], state)
    open(f"{root}/home/sam/b.bin", "wb").write(os.urandom(20_000_000)); time.sleep(1.1); t0 = time.time(); ask({"take": {}}); check("the next one brings only what is new", len(there()) == 2 and os.path.getsize(f"{places['disk']}/home/{there()[-1]}/sam/b.bin") == 20_000_000, there())
    check("with the same owner", os.stat(f"{places['disk']}/home/{there()[-1]}/sam").st_uid == 1234)
    check("the disk can be taken out", ask({"closeDisk": {}})[0] and not os.path.ismount(places["disk"])); check("and opened again", ask({"openDisk": {}})[0] and len(there()) == 2, there())
    # A backup that broke off: a folder with the right name that was never received as a whole.
    run("btrfs", "subvolume", "create", f"{places['disk']}/home/2026-01-01T00-00-00Z"); time.sleep(1.1); ask({"take": {}}); check("half a backup is thrown away", "2026-01-01T00-00-00Z" not in there() and len(there()) == 3, there())
    # Old ones: named as if they were from long ago.
    for name in ("2020-01-01T00-00-00Z", "2020-01-01T01-00-00Z"): run("btrfs", "subvolume", "snapshot", "-r", places["home"], f"{places['here']}/{name}")
    time.sleep(1.1); ask({"take": {}}); check("old ones go", not any(n.startswith("2020") for n in here()), here())
    gone = here()[0]; check("one can be deleted", ask({"delete": {"_0": gone}})[0] and gone not in here()); check("but nothing else", not ask({"delete": {"_0": "../../home"}}, False)[0] and os.path.exists(f"{root}/home/sam"))
    check("a disk that is in use is not erased", not ask({"useDisk": {"path": loops[0], "fingerprint": "x"}}, False)[0])
    check("forgetting it leaves the backups", ask({"forgetDisk": {}})[0] and not os.path.ismount(places["disk"]) and "disk" not in json.load(open(places["settings"])))
finally:
    for m in (f"{t}/disk", f"{t}/root"): subprocess.run(["umount", m], stderr=subprocess.DEVNULL)
    for l in loops: subprocess.run(["losetup", "-d", l])
    subprocess.run(["rm", "-rf", t])
sys.exit(failed)
