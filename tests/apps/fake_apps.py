#!/usr/bin/env python3
"""Stands in for larkspur-apps in the test of Software: a few apps that are not real, in the folder $FAKE_APPS. Each change takes two seconds."""
import json, os, signal, sys, time
T = os.environ["FAKE_APPS"]; F = T + "/state.json"; state = json.load(open(F)); what, *refs = sys.argv[1:]
open(T + "/asked", "a").write(" ".join(sys.argv[1:]) + "\n")
def say(*a): print(*a, sep="\t", flush=True)
def save(): open(F + ".new", "w").write(json.dumps(state)); os.rename(F + ".new", F)
def stop(*_): say("error", "stopped", "Aborted"); sys.exit(1)
signal.signal(signal.SIGTERM, stop); name = lambda ref: ref.split("/")[1]
if state.get("offline") and what in ("look", "facts", "install", "update"): say("error", "network", "Could not resolve host"); sys.exit(1)
if what == "look": time.sleep(0.5); say("catalogue", T + "/active")
elif what == "installed":
    for i, v in state["installed"].items(): say("app", i, v, 250_000_000, f"app/{i}/any/stable", i.split(".")[-1])
elif what == "updates":
    for i in state["updates"]: say("update", i)
elif what == "facts":
    say("size", 96_614_651, 259_248_640)
    for line in ["[Context]", "shared=network;ipc;", "sockets=wayland;pulseaudio;", "filesystems=" + ("host;" if "gimp" in refs[0] else "xdg-download;")]: say("right", line)
else:
    if any(r in state.get("broken", []) for r in map(name, refs)): time.sleep(0.3); say("error", "other", "The package is damaged."); sys.exit(1)
    for n in range(0, 100, 5): say("progress", n, name(refs[0])); time.sleep(0.1)
    for r in map(name, refs):
        if what == "remove": state["installed"].pop(r, None)
        else: state["installed"][r] = "2.0"; state["updates"] = [u for u in state["updates"] if u != r]
    save()
say("done")
