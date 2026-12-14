#!/usr/bin/env python3
"""Stands in for larkspur-update in tests of Settings. It only writes $LARKSPUR_UPDATE_STATE, and notes what it was asked in FILE.asked."""
import json, os, sys, time
path = os.environ["LARKSPUR_UPDATE_STATE"]; text = sys.stdin.read(); asked = json.loads(text) if text else None
open(path + ".asked", "a").write(json.dumps([sys.argv[1], asked]) + "\n")
base = dict(kind="current", version="", notes="", size=0, part=0, checked=time.time(), problem="", returned="", other="")
new = base | dict(version="0.2.1", notes="Mail sorts conversations.\nThe Dock keeps its size.", size=1_650_000_000)
def write(d): open(path + ".new", "w").write(json.dumps(d)); os.rename(path + ".new", path)
if sys.argv[1] == "larkspur-update-look": time.sleep(0.6); write(new | dict(kind="available"))
elif "install" in asked:
    if asked["install"].get("folder", "").endswith("empty"): print("There is no update for this kind of computer.", file=sys.stderr); sys.exit(1)
    for n in range(0, 11): write(new | dict(kind="working", part=n / 10)); time.sleep(0.4)
    write(new | dict(kind="ready"))
elif "goBack" in asked: pass
