#!/usr/bin/env python3
"""Stands in for larkspur-snapshots in tests of the app: ordinary folders in $LARKSPUR_SNAPSHOTS. It notes what it was asked in asked.json next to it."""
import json, os, shutil, sys, time
here, base = os.environ["LARKSPUR_SNAPSHOTS"], os.environ["LARKSPUR_SNAPSHOTS_BASE"]; r = json.load(sys.stdin); open(here + "/../asked.json", "a").write(json.dumps([sys.argv[1], r]) + "\n")
settings = os.environ["LARKSPUR_SNAPSHOTS_SETTINGS"]; s = json.load(open(settings)) if os.path.exists(settings) else {"isOn": True}; trouble = None
if "take" in r: time.sleep(0.5); shutil.copytree(base, here + "/" + time.strftime("%Y-%m-%dT%H-%M-%SZ", time.gmtime()), symlinks=True)
elif "delete" in r: shutil.rmtree(here + "/" + r["delete"]["_0"])
elif "turn" in r: s["isOn"] = r["turn"]["on"]
elif "useDisk" in r: time.sleep(0.5); s["disk"] = dict(id="1234", title="Backup Drive", isEncrypted=r["useDisk"].get("password") is not None)
elif "adoptDisk" in r: trouble = None if r["adoptDisk"].get("password") == "right password" else "That is not the password of this disk."
elif "forgetDisk" in r: s.pop("disk", None)
open(settings + ".new", "w").write(json.dumps(s)); os.rename(settings + ".new", settings)
print(json.dumps({"trouble": trouble} if trouble else {})); sys.exit(bool(trouble))
