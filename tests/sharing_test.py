#!/usr/bin/env python3
"""Another app shows the screen: the question, the sign in the menu bar, and that what arrives is the screen. SHELL_BAR=1 STATUS=1 APP="sleep infinity"."""
from app_rig import *
import threading
from PIL import Image
HERE = os.path.dirname(os.path.abspath(__file__)); env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "larkspur"}; app = App("Screenshot", "Screenshot", "/tmp/share-home")
subprocess.run(["systemctl", "--user", "restart", "xdg-desktop-portal"]); time.sleep(1.5)
class Client:
    def __init__(self, *a): self.p = subprocess.Popen(["python3", HERE + "/apps/share_client.py", *a], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open("/tmp/share.log", "a"), text=True); self.said = []; threading.Thread(target=self.read, daemon=True).start()
    def read(self):
        for line in self.p.stdout: self.said.append(json.loads(line))
    def got(self, key): return next((s for s in self.said if key in s), None)
    def step(self, name): return next((s for s in self.said if s.get("step") == name), None)
def sign(): return any("ecord" in (n.get_name() or "") + (n.get_description() or "") for a in children(Atspi.get_desktop(0)) if a.get_name() == "larkspur-shell" or a.get_name() == "Larkspur" for w in children(a) for n in everything(w))
out = "/tmp/shared.png"
if os.path.exists(out): os.remove(out)
c = Client("3", out); check("a person is asked", wait(lambda: app.has("Share Your Screen") or any("wants to show your screen" in s for s in app.said()), 12), (c.said, app.said())); settle(); pump(0.8); shot("1-question")
check("nothing is passed on before", not c.step("Start") and not sign(), c.said); app.press("Entire Screen", ("radio button",)); pump(0.3); shot("2-chosen"); app.press("Share")
check("then it begins", wait(lambda: c.got("node"), 8), c.said); check("the menu bar shows it", wait(sign, 5)); check("pictures arrive", wait(lambda: c.got("saved"), 20) and c.got("saved")["saved"], c.said)
if os.path.exists(out): im = Image.open(out).convert("RGB"); check("as large as the screen", im.size == tuple(c.got("node")["size"]), im.size); check("and they are not black", max(max(p) for p in im.resize((40, 25)).getdata()) > 80)
settle(); shot("3-sharing"); c.p.stdin.write("\n"); c.p.stdin.flush(); check("when the app ends, so does it", wait(lambda: not sign(), 8)); 
c = Client("1", out); wait(lambda: any("wants to show your screen" in s for s in app.said()), 12); app.press("Don’t Allow"); check("no is a no", wait(lambda: c.step("Start"), 6) and c.step("Start")["code"] == 1, c.said)
c = Client("1", out); wait(lambda: app.has("Entire Screen"), 12); settle(); app.press("Entire Screen", ("radio button",)); pump(0.3); app.press("Share"); wait(sign, 8)
def sign_node(): return next((n for a in children(Atspi.get_desktop(0)) if a.get_name() in ("larkspur-shell", "Larkspur") for w in children(a) for n in everything(w) if "ecord" in (n.get_name() or "")), None)
node = sign_node(); check("the sign can be pressed", bool(node)); node and node.get_action_iface().do_action(0); check("that ends it, and the app hears so", wait(lambda: c.step("Closed") and not sign(), 20), c.said)
c = Client("access"); check("a question about the camera", wait(lambda: any(n.get_name() == "Use the camera?" for a in children(Atspi.get_desktop(0)) for w in children(a) for n in everything(w)), 8)); settle(); shot("4-camera"); key(e.KEY_ESC); check("Escape is a no", wait(lambda: c.got("answer"), 5) and c.got("answer")["answer"] == 1, c.said)
c = Client("access"); wait(lambda: any(n.get_name() == "Use the camera?" for a in children(Atspi.get_desktop(0)) for w in children(a) for n in everything(w)), 8); settle()
key(e.KEY_ENTER); key(e.KEY_Y); key(e.KEY_SPACE); wait(lambda: c.got("answer"), 2); check("no key says yes by accident", (c.got("answer") or {"answer": 1})["answer"] != 0, c.said)
if not c.got("answer"): key(e.KEY_ESC)
check("nothing crashed", not app.crashed(), app.crashed()); finish()
