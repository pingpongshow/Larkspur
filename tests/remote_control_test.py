#!/usr/bin/env python3
"""An app controls the computer from afar, as RustDesk does, over the desktop portal (apps/remote_client.py):
the question with the screen, typing by key and by symbol, the pointer, clicks and scrolling, keys let go of when
it ends, coming back without asking, and taking that back in Settings › Privacy & Security.
SHELL_BAR=1 STATUS=1 CAPTURE=1 APP="sleep infinity"."""
from app_rig import *
import settings_rig as S
import threading
HERE = os.path.dirname(os.path.abspath(__file__)); env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "larkspur"}
picker = App("Screenshot", "Screenshot", "/tmp/share-home"); ID = "org.larkspur.RemoteTest"
os.makedirs("/tmp/shell/data/applications", exist_ok=True)
# The portal knows an app outside a container by its entry; the shell and Settings show its name.
ENTRY = "[Desktop Entry]\nType=Application\nName=Remote Test\nExec=true\nIcon=preferences-desktop-remote-desktop\nNoDisplay=true\n"
entries = [f"/tmp/shell/data/applications/{ID}.desktop", os.path.expanduser(f"~/.local/share/applications/{ID}.desktop")]
for path in entries: os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "w").write(ENTRY)
import atexit; atexit.register(lambda: [os.remove(p) for p in entries if os.path.exists(p)])
store = ("org.freedesktop.impl.portal.PermissionStore", "/org/freedesktop/impl/portal/PermissionStore", "org.freedesktop.impl.portal.PermissionStore")
subprocess.run(["gdbus", "call", "--session", "--dest", store[0], "--object-path", store[1], "--method", store[2] + ".DeletePermission", "larkspur", "remote-control", ID], capture_output=True)
subprocess.run(["systemctl", "--user", "restart", "xdg-desktop-portal"]); time.sleep(1.5)
class Client:
    def __init__(self, *a):
        self.p = subprocess.Popen(["python3", HERE + "/apps/remote_client.py", *a], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open("/tmp/remote.log", "a"), text=True)
        self.said = []; threading.Thread(target=self.read, daemon=True).start()
    def read(self):
        for line in self.p.stdout: self.said.append(json.loads(line))
    def got(self, key): return next((s for s in self.said if key in s), None)
    def step(self, name): return next((s for s in self.said if s.get("step") == name), None)
    def do(self, *c):
        before = len([s for s in self.said if "did" in s]); self.p.stdin.write(json.dumps(list(c)) + "\n"); self.p.stdin.flush()
        wait(lambda: len([s for s in self.said if "did" in s]) > before, 4); pump(0.06)
    def quit(self): self.do("quit"); self.p.wait(5)
def note(name): return open(f"/tmp/remote-{name}.txt").read() if os.path.exists(f"/tmp/remote-{name}.txt") else ""
def asks(): return picker.has("Control This Computer") or any("wants to see and control" in s for s in picker.said())
def sign(): return any("ecord" in (n.get_name() or "") + (n.get_description() or "") for a in children(Atspi.get_desktop(0)) if a.get_name() in ("larkspur-shell", "Larkspur") for w in children(a) for n in everything(w))
def pointer(): return tuple(float(v) for v in mdbg.send("pointer").split()[:2])

target = subprocess.Popen(["python3", HERE + "/apps/remote_target.py"], env={**env, "GDK_BACKEND": "wayland"}, stderr=open("/tmp/remote-target.log", "w"))
import atexit; atexit.register(target.kill)
check("the window to control is there", wait(lambda: any(w[5] == "remote-target" for w in windows()), 10), windows()); settle()
frame = next(w for w in windows() if w[5] == "remote-target"); middle = (frame[0] + frame[2] / 2, frame[1] + frame[3] / 2)
click(20, 400); pump(0.3)  # away from it, so that the remote click is what brings it in front

# --- Asked once, with the screen
c = Client(ID, "2"); check("a person is asked", wait(asks, 12), (c.said, picker.said())); settle(); pump(0.8); shot("1-question")
check("it says the app can type and point", any("type and use the pointer" in s for s in picker.said()), picker.said())
check("only screens are offered, not windows", not picker.has("Remote Target", ("radio button",)), picker.said())
box = picker.nodes("Allow without asking again", ("check box",))
check("an app in a container may be allowed to come back", bool(box) and box[0].get_state_set().contains(Atspi.StateType.CHECKED), picker.said())
check("nothing is passed on before", not c.got("started") and not sign(), c.said)
allow = picker.nodes("Allow", BUTTON)
check("the only screen is chosen already", bool(allow) and allow[-1].get_state_set().contains(Atspi.StateType.ENABLED), picker.said())
picker.press("Allow")
check("then it begins, with keyboard and pointer", wait(lambda: c.got("started"), 10) and c.got("started")["devices"] == 3, c.said)
started = c.got("started") or {}; token = started.get("restore_token", "")
check("and it may come back", bool(token), started)
check("the menu bar shows it", wait(sign, 5))
size = started["streams"][0][1] if started.get("streams") else [1, 1]; screen = [int(v) for v in mdbg.send("screen").split()[:2]]
def to_stream(x, y): return x * size[0] / screen[0], y * size[1] / screen[1]

# --- The pointer and the mouse buttons
c.do("abs", *to_stream(*middle)); check("the pointer goes where it was sent", wait(lambda: near(pointer(), middle, 2), 3), (pointer(), middle))
c.do("rel", 12, -7); check("and moves by so much", wait(lambda: near(pointer(), (middle[0] + 12, middle[1] - 7), 2), 3), pointer())
c.do("button", 272, 1); c.do("button", 272, 0)
check("a click arrives", wait(lambda: note("clicks").splitlines()[:1] == ["1"], 3), note("clicks"))
check("and brings the window in front", wait(lambda: "Remote Target" in mdbg.send("focus").split("\n")[0], 3), mdbg.send("focus"))
c.do("button", 274, 1); c.do("button", 274, 0); c.do("button", 274, 0)
check("other buttons too, each let go of once", wait(lambda: note("clicks").split() == ["1", "2"], 3), note("clicks"))

# --- Typing
c.do("key", 30, 1); c.do("key", 30, 0)
c.do("sym", 0x42, 1); c.do("sym", 0x42, 0)
c.do("key", 42, 1); c.do("key", 31, 1); c.do("key", 31, 0); c.do("key", 42, 0)
c.do("sym", 0x21, 1); c.do("sym", 0x21, 0)
check("keys and symbols type in the user's layout", wait(lambda: note("typed") == "aBS!", 3), note("typed"))
c.do("key", 30, 1); c.do("key", 30, 1); c.do("key", 30, 0)
check("a key held is typed once, as the app repeats on its own", wait(lambda: note("typed") == "aBS!a", 3), note("typed"))
check("nonsense keys do nothing", (c.do("key", 99999, 1), c.do("sym", 0, 1), c.do("button", 9, 1))[0] is None and note("typed") == "aBS!a" and not c.got("error"), c.said)

# --- Scrolling
c.do("steps", 0, 3); check("a mouse wheel scrolls", wait(lambda: note("scrolled") and float(note("scrolled")) > 0, 3), note("scrolled"))
was = float(note("scrolled") or 0); c.do("axis", 0, 80, 0); c.do("axis", 0, 0, 1)
check("so does a trackpad", wait(lambda: float(note("scrolled") or 0) > was, 3), (was, note("scrolled")))
settle(); shot("2-controlled")

# --- What it held is let go of when it ends
c.do("key", 42, 1); c.do("button", 272, 1); c.quit()
check("when the app ends, so does it", wait(lambda: not sign(), 8))
check("the mouse button it held is let go of", wait(lambda: "held=false" in mdbg.send("pointer"), 3), mdbg.send("pointer"))
key(e.KEY_C); check("and Shift: the next key is not a capital", wait(lambda: note("typed").endswith("c"), 3), note("typed"))

# --- Settings lists it
S.start_settings("privacy"); pump(0.5)
check("Settings lists it under Remote Control", wait(lambda: "Remote Test" in S.texts() and "Remote Control" in S.texts(), 6), S.texts()); settle(); shot("3-settings")
S.app.terminate(); S.app.wait(5); settle()

# --- It comes back without asking, to the same screen
c = Client(ID, "2", token)
check("the next time nobody is asked", wait(lambda: c.got("started"), 12) and not asks(), (c.said, picker.said()))
check("and it may come back again", bool((c.got("started") or {}).get("restore_token")), c.said)
check("the menu bar still shows it", wait(sign, 5))
c.do("abs", *to_stream(*middle)); c.do("button", 272, 1); c.do("button", 272, 0); c.do("key", 32, 1); c.do("key", 32, 0)
check("and it can type", wait(lambda: note("typed").endswith("cd"), 3), (note("typed"), c.said)); c.quit(); wait(lambda: not sign(), 8)

# --- Until it is taken back
S.start_settings("privacy"); wait(lambda: "Remote Test" in S.texts(), 6)
S.do("Remote Test may no longer control this computer without asking")
check("Remove takes it back", wait(lambda: "Remote Test" not in S.texts(), 4), S.texts())
c = Client(ID, "2", token); check("then it asks again", wait(asks, 12), (c.said, picker.said())); settle()
picker.press("Don’t Allow"); check("no is a no", wait(lambda: c.step("Start"), 6) and c.step("Start")["code"] == 1, c.said)
check("and the portal ends what it asked for", wait(lambda: c.p.poll() is not None, 6), c.said)

# --- Apps outside a container can't be told apart: they always ask
c = Client("-", "2"); check("an app outside a container is asked too", wait(asks, 12), picker.said()); settle()
check("without the offer to come back", not picker.nodes("Allow without asking again", ("check box",)), picker.said())
picker.press("Entire Screen", ("radio button",)); pump(0.3); picker.press("Allow")
check("and is given nothing to come back with", wait(lambda: c.got("started"), 10) and not c.got("started")["restore_token"], c.said); c.quit()
c = Client("-", "2"); check("so the next time it is asked again", wait(asks, 12), picker.said()); picker.press("Don’t Allow"); wait(lambda: c.step("Start"), 6)

check("nothing crashed", not picker.crashed(), picker.crashed()); finish()
