#!/usr/bin/env python3
"""Updates to try things with, made from the one that image/os/build.sh left. Runs in the dev VM: ARCH=arm64 make_updates.py
~/ARCH/os/updates then has: unsigned, old, damaged, stuck and failing (they never come up), and good."""
import json, os, shutil, subprocess
arch = os.environ["ARCH"]; home = os.path.expanduser("~"); base = f"{home}/{arch}/os"; source, to = f"{base}/out/update", f"{base}/updates"; key = os.environ.get("UPDATE_KEY", f"{home}/larkspur-keys/update.pem"); name = f"larkspur-{arch}.json"
usual = json.load(open(f"{source}/{name}")); shutil.rmtree(to, ignore_errors=True)
def make(folder, version, signs=True, options=None, breaks=False):
    os.makedirs(f"{to}/{folder}"); new = dict(usual, version=version, notes="A test.\nNothing else is new.")
    if options: new["options"] = options
    for f in usual["files"]:
        if breaks and f["role"] == "usr":
            shutil.copy(f"{source}/{f['name']}", f"{to}/{folder}/{f['name']}")
            with open(f"{to}/{folder}/{f['name']}", "r+b") as file: file.seek(f["size"] // 2); was = file.read(1); file.seek(-1, 1); file.write(bytes([was[0] ^ 1]))
        else: os.link(f"{source}/{f['name']}", f"{to}/{folder}/{f['name']}")
    path = f"{to}/{folder}/{name}"; json.dump(new, open(path, "w"), indent=1)
    if not signs: key_used = f"{base}/other.pem"; subprocess.run(["openssl", "genpkey", "-algorithm", "ed25519", "-out", key_used], check=True)
    else: key_used = key
    subprocess.run(["openssl", "pkeyutl", "-sign", "-inkey", key_used, "-rawin", "-in", path, "-out", path + ".sig"], check=True)
make("unsigned", "9.0", signs=False); make("old", "0.0.1"); make("damaged", "9.0", breaks=True)
# As in Work.swift, plus a word by which the test knows it.
usual_options = "rw rootflags=noatime,compress=zstd:1 quiet splash plymouth.ignore-serial-consoles fbcon=map:9 loglevel=3 systemd.show_status=no systemd.tpm2_wait=false systemd.default_device_timeout_sec=infinity panic=15"
make("stuck", "9.1", options=usual_options + " rdinit=/nowhere root=/dev/nowhere larkspur.update-test=stuck")  # The kernel gives up.
make("failing", "9.2", options=usual_options + " rd.systemd.unit=emergency.target larkspur.update-test=failing")  # The start system does.
make("good", "9.3", options=usual_options + " larkspur.update-test=good")
print("updates:", *sorted(os.listdir(to)))
