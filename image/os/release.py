#!/usr/bin/env python3
"""Puts together what an installed Larkspur needs to become this version. Runs in the dev VM, after mkosi.
   release.py OUT ARCH VERSION KEY [NOTES]    OUT/update then has the files, their list, and its signature."""
import datetime, hashlib, json, os, shutil, subprocess, sys
out, arch, version, key = sys.argv[1:5]; notes = sys.argv[5] if len(sys.argv) > 5 else ""
base, to = f"{out}/larkspur-{version}-{arch}", f"{out}/update"; shutil.rmtree(to, ignore_errors=True); os.makedirs(to)
esp = lambda *a: subprocess.run([a[0], "-i", base + ".esp.raw", *a[1:]], check=True, capture_output=True).stdout
entry = [l for l in esp("mdir", "-b", "::/loader/entries").decode().split() if l.endswith(".conf")][-1]
lines = [l.split(None, 1) for l in esp("mtype", entry).decode().splitlines() if " " in l]
value = lambda k: [v.strip() for n, v in lines if n == k]
root = next(w.split("=", 1)[1] for w in " ".join(value("options")).split() if w.startswith("usrhash="))
files = []
def add(role, name, path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while d := f.read(1 << 22): h.update(d)
    files.append(dict(role=role, name=name, size=os.path.getsize(path), sha256=h.hexdigest()))
for role, kind in (("usr", "usr"), ("sums", "usr-verity")):
    name = f"larkspur-{version}-{arch}.{kind}.raw"; os.link(f"{out}/{name}", f"{to}/{name}"); add(role, name, f"{to}/{name}")
for n, (role, path) in enumerate([("linux", value("linux")[0])] + [("initrd", p) for p in value("initrd")]):
    name = f"larkspur-{version}-{arch}.{role}" + (f"-{n - 1}" if role == "initrd" else ""); esp("mcopy", "-o", "::" + path, f"{to}/{name}"); add(role, name, f"{to}/{name}")
listing = f"{to}/larkspur-{arch}.json"
json.dump(dict(format=1, arch=arch, version=version, date=datetime.date.today().isoformat(), notes=notes, hash=root, files=files), open(listing, "w"), indent=1)
subprocess.run(["openssl", "pkeyutl", "-sign", "-inkey", key, "-rawin", "-in", listing, "-out", listing + ".sig"], check=True)
print("update:", to, sum(f["size"] for f in files) >> 20, "MB")
