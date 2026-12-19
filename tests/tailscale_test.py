#!/usr/bin/env python3
"""Tailscale in Settings › Network and in the menu bar, with a pretend `tailscale` (fake_tailscale.py):
turning it on, signing in through the browser, subnets, the exit node, copying an address, and
turning it off. Run with SHELL_BAR=1 STATUS=1 SHELL_ENV="$(python3 tests/tailscale_test.py --env)"."""
import sys
HERE = __import__("os").path.dirname(__import__("os").path.abspath(__file__))
ENV = {"LARKSPUR_TAILSCALE": f"{HERE}/fake_tailscale.py", "LARKSPUR_TAILSCALE_HELPER": f"{HERE}/fake_tailscale_helper",
       "LARKSPUR_TAILSCALE_SERVICE": "/tmp/fake-tailscale-service"}
if sys.argv[1:] == ["--env"]: print(" ".join(f"{k}={v}" for k, v in ENV.items())); sys.exit()

from settings_rig import *
import json
os.environ.update(ENV)
for f in ["/tmp/fake-tailscale.json", "/tmp/fake-tailscale-approve", "/tmp/fake-tailscale-service", "/tmp/fake-tailscale.log", "/tmp/fake-browser-opened"]:
    if os.path.exists(f): os.remove(f)
# A browser that only notes what it was asked to open.
os.makedirs("/tmp/shell/data/applications", exist_ok=True)
open("/tmp/shell/data/applications/fake-browser.desktop", "w").write(
    '[Desktop Entry]\nType=Application\nName=Fake Browser\nExec=sh -c "echo %u > /tmp/fake-browser-opened"\nMimeType=x-scheme-handler/http;x-scheme-handler/https;\n')
open("/tmp/shell/config/mimeapps.list", "w").write("[Default Applications]\nx-scheme-handler/https=fake-browser.desktop\nx-scheme-handler/http=fake-browser.desktop\n")

def state(): return json.load(open("/tmp/fake-tailscale.json")) if os.path.exists("/tmp/fake-tailscale.json") else {}
def has(text): return any(text in t for t in texts())
def said_by_tailscale(): return open("/tmp/fake-tailscale.log").read() if os.path.exists("/tmp/fake-tailscale.log") else ""

check("there is no Tailscale in the menu bar while it is off", wait(lambda: "Tailscale" not in parts(), 4), list(parts()))
start_settings("network"); settle()
check("Network settings have Tailscale", wait(lambda: has("Tailscale joins this computer to your tailnet"), 6), texts()); shot("1-off")

# --- On, which the helper does, as administrators do through pkexec.
do("Tailscale")
check("turning it on runs the helper", wait(lambda: os.path.exists("/tmp/fake-tailscale-service"), 6), said_by_tailscale())
check("for the one who asks", state().get("OperatorUser") == os.environ.get("USER"), state())
check("it says that nobody is signed in", wait(lambda: has("Not signed in"), 6), texts())
check("and it comes into the menu bar", wait(lambda: "Tailscale" in parts(), 6), list(parts()))
check("which says so too", wait(lambda: part_note("Tailscale") == "Not signed in", 6), part_note("Tailscale")); settle(); shot("2-on")

# --- Signing in opens Tailscale's page in the browser, and ends when that is done.
do("Sign In…")
check("signing in opens Tailscale's page in the browser", wait(lambda: os.path.exists("/tmp/fake-browser-opened") and open("/tmp/fake-browser-opened").read().strip() == "https://login.tailscale.com/a/fake1234", 8),
      os.path.exists("/tmp/fake-browser-opened") and open("/tmp/fake-browser-opened").read())
check("it says where to go on", wait(lambda: has("Sign in to Tailscale in your browser."), 4), texts())
check("and can be stopped", any(n.get_name() == "Cancel" for n in all_nodes()), texts()); settle(); shot("3-signing-in")
open("/tmp/fake-tailscale-approve", "w").close()
check("once signed in, it is connected", wait(lambda: has("Connected as larkspur-test, 100.64.0.5"), 10), texts())
check("with the account", has("someone@example.com") and not has("someone@example.com · someone@example.com"), texts())
check("the menu bar says connected", wait(lambda: part_note("Tailscale") == "Connected", 6), part_note("Tailscale")); settle(); shot("4-connected")

# --- Subnets and the exit node.
do("Use Tailscale subnets")
check("subnets are used", wait(lambda: state().get("RouteAll") is True, 5), state())
pick("Exit node", "dingdong")
check("an exit node is chosen", wait(lambda: state().get("ExitNodeID") == "n1", 5), state())
check("with local network access offered then", wait(lambda: has("Allow local network access"), 4), texts())
do("Allow local network access")
check("which can be allowed", wait(lambda: state().get("ExitNodeAllowLANAccess") is True, 5), state()); settle(); shot("5-exit-node")
pick("Exit node", "bingbong")
check("an offline one is refused, and it says why", wait(lambda: has("bingbong is offline. Choose a device that is online as the exit node."), 6), texts()); settle(); shot("6-refused")
do("OK", "button"); settle()
check("and the exit node stays", state().get("ExitNodeID") == "n1", state())

def panel_switch():
    """The switch of the panel, which is named as its title is."""
    found = [n for n in inside("Tailscale") if n.get_name() == "Tailscale" and n.get_role_name() not in ("label", "heading", "static")]
    found[0].get_action_iface().do_action(0); pump(0.3)

# --- The menu bar: devices, the exit node, copying an address, and disconnecting.
press_part("Tailscale"); calm(); time.sleep(0.4)
check("the menu bar opens Tailscale", wait(lambda: "Tailscale" in window_names(), 4), window_names())
names = [n.get_name() for n in inside("Tailscale") if n.get_name()]
check("it shows this computer", "larkspur-test" in names, names)
check("and the other devices", all(d in names for d in ["dingdong", "bingbong", "ipad-air"]), names)
check("with the one that is offline said so", "Offline" in described("bingbong", "Tailscale"), described("bingbong", "Tailscale"))
check("the exit node is chosen there too", find("dingdong", "Tailscale") is not None, names); settle(); shot("7-menu")
press_button("None", "Tailscale")
check("the exit node is given up from the menu bar", wait(lambda: state().get("ExitNodeID") == "", 5), state())
press_button("ipad-air", "Tailscale")
check("clicking a device says it copied its address", wait(lambda: "Copied" in described("ipad-air", "Tailscale"), 3), described("ipad-air", "Tailscale")); settle(); shot("8-copied")
check("and the panel stays open", "Tailscale" in window_names(), window_names())
# wl-paste opens a window of its own to read the clipboard, which takes the keyboard and so closes the panel.
paste = subprocess.run(["wl-paste", "-n"], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display()}, capture_output=True, text=True, timeout=5).stdout
check("the address is on the clipboard", paste == "100.64.0.13", paste)
wait(lambda: "Tailscale" not in window_names(), 3)
press_part("Tailscale"); calm(); check("the panel opens again", wait(lambda: "Tailscale" in window_names(), 4), window_names()); time.sleep(0.4)
panel_switch()
check("its switch disconnects", wait(lambda: state().get("WantRunning") is False, 5), state())
check("and the menu bar says so", wait(lambda: part_note("Tailscale") == "Not connected", 6), part_note("Tailscale")); settle(); shot("9-disconnected")
panel_switch()
check("and connects again", wait(lambda: state().get("WantRunning") is True, 5), state())
key(e.KEY_ESC); calm()

# --- Signing out, and off.
do("Sign Out…"); wait(lambda: has("Sign out of Tailscale?"), 4); settle(); shot("10-sign-out")
do("Sign Out", "button")
check("signing out leaves the tailnet", wait(lambda: state().get("LoggedOut") is True and has("Not signed in"), 6), (state(), texts()))
do("Tailscale")
check("turning it off stops its service", wait(lambda: not os.path.exists("/tmp/fake-tailscale-service"), 6), said_by_tailscale())
check("and it leaves the menu bar", wait(lambda: "Tailscale" not in parts(), 6), list(parts())); settle(); shot("11-off")
finish()
