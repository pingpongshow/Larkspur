#!/usr/bin/env python3
"""A stand-in for Tailscale's `tailscale` command, with a tailnet of three other devices. It keeps
its state in STATE and answers as the real one does for what Larkspur asks. Signing in prints an
address to visit, then waits until the file APPROVE appears, as when the browser is done.
Run as `fake_tailscale.py helper on|off` it is larkspur-tailscale, turning the service on or off."""
import json, os, sys, time

STATE, APPROVE, SERVICE = "/tmp/fake-tailscale.json", "/tmp/fake-tailscale-approve", "/tmp/fake-tailscale-service"
LOG = "/tmp/fake-tailscale.log"
ME = {"ID": "n0", "HostName": "larkspur-test", "DNSName": "larkspur-test.tail1234.ts.net.", "OS": "linux",
      "TailscaleIPs": ["100.64.0.5", "fd7a:115c:a1e0::5"], "Online": True, "UserID": 7}
PEERS = {
    "nodekey:1": {"ID": "n1", "HostName": "DingDong", "DNSName": "dingdong.tail1234.ts.net.", "OS": "linux",
                  "TailscaleIPs": ["100.64.0.11", "fd7a:115c:a1e0::11"], "Online": True, "ExitNodeOption": True,
                  "PrimaryRoutes": ["10.1.1.0/24"]},
    "nodekey:2": {"ID": "n2", "HostName": "BingBong", "DNSName": "bingbong.tail1234.ts.net.", "OS": "linux",
                  "TailscaleIPs": ["100.64.0.12"], "Online": False, "ExitNodeOption": True, "PrimaryRoutes": ["192.168.0.0/24"]},
    "nodekey:3": {"ID": "n3", "HostName": "iPad", "DNSName": "ipad-air.tail1234.ts.net.", "OS": "iOS",
                  "TailscaleIPs": ["100.64.0.13"], "Online": True},
}

def load():
    try: return json.load(open(STATE))
    except (OSError, ValueError): return {"LoggedOut": True, "WantRunning": False, "RouteAll": False, "ExitNodeID": "", "ExitNodeAllowLANAccess": False, "OperatorUser": ""}
def save(s): json.dump(s, open(STATE, "w"))
def log(*words): open(LOG, "a").write(" ".join(words) + "\n")

args = sys.argv[1:]
if args[:1] == ["helper"]:
    log("helper", *args[1:])
    if args[1] == "on": open(SERVICE, "w").close(); s = load(); s["OperatorUser"] = os.environ.get("USER", ""); save(s)
    else:
        try: os.remove(SERVICE)
        except FileNotFoundError: pass
    sys.exit(0)
if not os.path.exists(SERVICE):
    print("failed to connect to local tailscaled; it doesn't appear to be running", file=sys.stderr); sys.exit(1)
if args[:2] != ["debug", "watch-ipn"]: log(*args)
s = load()
if args == ["status", "--json"]:
    state = "NeedsLogin" if s["LoggedOut"] else "Running" if s["WantRunning"] else "Stopped"
    peers = json.loads(json.dumps(PEERS))
    for p in peers.values(): p["ExitNode"] = p["ID"] == s["ExitNodeID"]
    out = {"BackendState": state, "Self": ME, "Peer": {} if s["LoggedOut"] else peers,
           "User": {"7": {"ID": 7, "LoginName": "someone@example.com", "DisplayName": "Someone"}},
           "CurrentTailnet": None if s["LoggedOut"] else {"Name": "someone@example.com", "MagicDNSSuffix": "tail1234.ts.net"}}
    print(json.dumps(out))
elif args == ["debug", "watch-ipn"]:
    # One line for each change, as Tailscale's own tells of them.
    last = None
    while os.path.exists(SERVICE):
        now = os.path.getmtime(STATE) if os.path.exists(STATE) else 0
        if now != last: print(json.dumps({"State": 1}), flush=True); last = now
        time.sleep(0.1)
elif args == ["debug", "prefs"]:
    print(json.dumps(s))
elif args == ["up"]:
    if s["LoggedOut"]:
        print("\nTo authenticate, visit:\n\n\thttps://login.tailscale.com/a/fake1234\n", file=sys.stderr, flush=True)
        while not os.path.exists(APPROVE): time.sleep(0.1)
        os.remove(APPROVE)
        s = load(); s["LoggedOut"] = False
        print("Success.", file=sys.stderr)
    s["WantRunning"] = True; save(s)
elif args == ["down"]:
    s["WantRunning"] = False; save(s)
elif args == ["logout"]:
    s.update(LoggedOut=True, WantRunning=False, ExitNodeID=""); save(s)
elif args[:1] == ["set"]:
    for a in args[1:]:
        name, _, value = a.lstrip("-").partition("=")
        if name == "accept-routes": s["RouteAll"] = value == "true"
        elif name == "exit-node-allow-lan-access": s["ExitNodeAllowLANAccess"] = value == "true"
        elif name == "exit-node":
            found = [p for p in PEERS.values() if value and (value in p["TailscaleIPs"] or value == p["HostName"])]
            if value and not found: print(f"error: invalid value {value!r} for --exit-node", file=sys.stderr); sys.exit(1)
            if found and not found[0]["Online"]: print("error: node is offline", file=sys.stderr); sys.exit(1)
            s["ExitNodeID"] = found[0]["ID"] if found else ""
        else: print(f"flag provided but not defined: -{name}", file=sys.stderr); sys.exit(2)
    save(s)
else:
    print(f"unknown command {args}", file=sys.stderr); sys.exit(2)
