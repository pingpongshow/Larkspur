#!/usr/bin/env python3
"""The firewall service, for real, but in a network of its own: a namespace that the computer
reaches over a pair of virtual cables. The computer's own network, by which the tests are
driven, is never touched. Needs no display."""
import atexit, os, subprocess, sys, time
failures = 0
def check(name, ok, detail=""):
    global failures
    failures += not ok
    print(f"{'PASS' if ok else 'FAIL'}  {name}  {'' if ok else detail}", flush=True)
    return ok
def finish():
    print("ALL PASSED" if not failures else f"{failures} FAILED")
    sys.exit(bool(failures))

def sh(*a, **k): return subprocess.run(["sudo", *a], capture_output=True, text=True, **k)
NS, HERE, THERE = "lark-fw", "10.99.0.1", "10.99.0.2"
SRC = os.path.expanduser("~/larkspur/image/firewall")
STATE = "/tmp/lark-fw-state"

# --- What the package puts there, with the program of this build.
for f, to in [("org.larkspur.Firewall1.conf", "/usr/share/dbus-1/system.d/org.larkspur.Firewall1.conf"),
              ("larkspur-firewall.sysusers", "/usr/lib/sysusers.d/larkspur-firewall.conf"),
              ("org.larkspur.firewall.policy", "/usr/share/polkit-1/actions/org.larkspur.firewall.policy")]:
    sh("install", "-Dm644", f"{SRC}/{f}", to)
sh("systemd-sysusers", "larkspur-firewall.conf"); sh("systemctl", "reload", "dbus")

def cleanup():
    sh("pkill", "-f", "larkspur-firewall"); sh("ip", "netns", "del", NS); sh("rm", "-rf", STATE)
cleanup(); atexit.register(cleanup)
sh("ip", "netns", "add", NS)
sh("ip", "link", "add", "lark-fw0", "type", "veth", "peer", "name", "lark-fw1")
sh("ip", "link", "set", "lark-fw1", "netns", NS)
sh("ip", "addr", "add", HERE + "/24", "dev", "lark-fw0"); sh("ip", "link", "set", "lark-fw0", "up")
sh("ip", "netns", "exec", NS, "ip", "addr", "add", THERE + "/24", "dev", "lark-fw1")
sh("ip", "netns", "exec", NS, "ip", "link", "set", "lark-fw1", "up"); sh("ip", "netns", "exec", NS, "ip", "link", "set", "lo", "up")
# Something listens there: remote login, and another program.
listeners = [subprocess.Popen(["sudo", "ip", "netns", "exec", NS, "python3", "-c",
    f"import socket\ns=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('0.0.0.0', {port})); s.listen()\nwhile True: c, _ = s.accept(); c.close()"]) for port in (22, 8080)]
atexit.register(lambda: [p.kill() for p in listeners] and sh("pkill", "-f", "s.bind"))
sh("install", "-d", "-o", "larkspur-firewall", "-m", "700", STATE)

def start():
    return subprocess.Popen(["sudo", "ip", "netns", "exec", NS, "setpriv", "--reuid=larkspur-firewall", "--regid=larkspur-firewall", "--clear-groups",
                             "--inh-caps=+net_admin", "--ambient-caps=+net_admin", "--bounding-set=-all,+net_admin", "env", f"STATE_DIRECTORY={STATE}",
                             "/opt/larkspur/bin/larkspur-firewall"], stderr=open("/tmp/firewall.log", "a"))
def prop(name):
    out = sh("busctl", "--system", "get-property", "org.larkspur.Firewall1", "/org/larkspur/Firewall1", "org.larkspur.Firewall1", name).stdout.split()
    return out[1] if len(out) == 2 else None
def set_(*choices, as_root=True):
    args = ["busctl", "--system", "call", "org.larkspur.Firewall1", "/org/larkspur/Firewall1", "org.larkspur.Firewall1", "Set", "bbbb", *["true" if c else "false" for c in choices]]
    return (sh(*args) if as_root else subprocess.run(args, capture_output=True, text=True))
def reach(port, wait=1.5):
    """'open', 'refused' or 'silent', as another computer finds it."""
    r = subprocess.run(["python3", "-c", f"import socket\ns=socket.create_connection(('{THERE}', {port}), timeout={wait})"], capture_output=True, text=True)
    return "open" if r.returncode == 0 else "refused" if "refused" in r.stderr else "silent"
def pings(): return subprocess.run(["ping", "-c", "1", "-W", "1", THERE], capture_output=True).returncode == 0
def table(): return sh("ip", "netns", "exec", NS, "nft", "list", "table", "inet", "larkspur_firewall").stdout

service = start(); atexit.register(service.kill)
time.sleep(0.2)
for _ in range(50):
    if prop("On") is not None: break
    time.sleep(0.1)
check("the service is there, and off at first", prop("On") == "false" and not table(), (prop("On"), table()))
check("with nothing kept out", reach(8080) == "open" and reach(22) == "open" and pings())
check("it runs as its own user", subprocess.run(["ps", "-o", "user=", "-C", "larkspur-firewall"], capture_output=True, text=True).stdout.split()[:1] == ["larkspur-firewall"])

r = set_(True, False, False, False, as_root=False)
check("a user who is no administrator is asked, and here nobody answers", r.returncode != 0 and prop("On") == "false", r.stderr)
check("an administrator may", set_(True, False, False, False).returncode == 0 and prop("On") == "true")
check("then what was not asked for is refused", reach(8080) == "refused" and reach(22) == "refused", table())
check("pings are answered", pings())
set_(True, False, False, True); check("remote login can be allowed", reach(22) == "open" and reach(8080) == "refused")
set_(True, False, True, True); check("in stealth nothing answers", reach(8080) == "silent" and not pings() and reach(22) == "open", table())
set_(True, True, False, True); check("block all lets nothing in, not even remote login", reach(22) == "refused" and prop("BlockAll") == "true")

# The choices hold from the start of the computer.
service.kill(); sh("pkill", "-f", "larkspur-firewall"); time.sleep(0.3)
check("without the service the rules stay", reach(22) == "refused")
sh("ip", "netns", "exec", NS, "nft", "delete", "table", "inet", "larkspur_firewall")
service = start(); time.sleep(0.6)
check("and come back when it starts", reach(22) == "refused" and prop("BlockAll") == "true", (table(), open("/tmp/firewall.log").read()[-300:]))
set_(False, False, False, False); check("off lets all in again", reach(8080) == "open" and not table() and prop("On") == "false")
check("it said nothing was wrong", "not" not in open("/tmp/firewall.log").read(), open("/tmp/firewall.log").read()[-400:])
finish()
