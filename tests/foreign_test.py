#!/usr/bin/env python3
"""Command-key shortcuts, menus and the clipboard in Linux apps. APP_KIND is firefox,
chromium, electron or gtk."""
import json, os, subprocess, tempfile, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from rig import *

KIND = os.environ["APP_KIND"]
HERE = os.path.dirname(os.path.abspath(__file__))
ENV = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "Larkspur"}
reports = []

class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers()
        self.wfile.write(open(f"{HERE}/apps/web/page.html", "rb").read())
    def do_POST(self):
        reports.append(self.rfile.read(int(self.headers["Content-Length"])).decode())
        self.send_response(204); self.end_headers()
    def log_message(self, *_): pass

def start():
    if KIND == "firefox":
        server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        profile = tempfile.mkdtemp()
        open(f"{profile}/user.js", "w").write("".join(f'user_pref("{k}", {v});\n' for k, v in {
            "browser.aboutwelcome.enabled": "false", "datareporting.policy.dataSubmissionEnabled": "false",
            "browser.shell.checkDefaultBrowser": "false", "browser.warnOnQuit": "false",
            "app.normandy.enabled": "false", "toolkit.telemetry.reportingpolicy.firstRun": "false",
            "browser.startup.homepage_override.mstone": '"ignore"'}.items()))
        return subprocess.Popen(["firefox-esr", "--no-remote", "--profile", profile,
            f"http://127.0.0.1:{server.server_port}/"], env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if KIND == "chromium":
        server = ThreadingHTTPServer(("127.0.0.1", 0), Page)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        return subprocess.Popen(["chromium", "--ozone-platform=wayland", "--no-first-run", "--no-default-browser-check", "--password-store=basic",
            f"--user-data-dir={tempfile.mkdtemp()}", f"http://127.0.0.1:{server.server_port}/"], env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if KIND == "electron":
        p = subprocess.Popen([os.path.expanduser("~/electron/node_modules/electron/dist/electron"),
            "--ozone-platform=wayland", f"{HERE}/apps/electron"], env=ENV, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        threading.Thread(target=lambda: [reports.append(l.strip()) for l in p.stdout], daemon=True).start()
        return p
    return subprocess.Popen(["gnome-text-editor", "--standalone", DOC], env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def wait(what, seconds=25):
    end = time.time() + seconds
    while time.time() < end:
        if what(): return True
        time.sleep(0.05)
    return False

def last(kind):
    time.sleep(0.25)
    found = [r[len(kind) + 2:] for r in reports if r.startswith(kind + ": ")]
    return found[-1] if found else None

def clipboard():
    time.sleep(0.2)
    try: return subprocess.run(["wl-paste", "-n"], env=ENV, capture_output=True, timeout=5).stdout.decode()
    except subprocess.TimeoutExpired: return "timed out"

def text():
    if KIND != "gtk": return json.loads(last("text") or '""')
    key(CMD, e.KEY_S); time.sleep(0.4)
    return open(DOC).read().rstrip("\n")

def popups(): time.sleep(0.4); return int(mdbg.send("popups"))
def shows(name, want): got = text(); check(name, got == want, repr(got))

# The rest of the system must know about the session.
variables = subprocess.run(["systemctl", "--user", "show-environment"], capture_output=True, text=True).stdout
check("services know where the screen is", f"WAYLAND_DISPLAY={mdbg.display()}" in variables)

DOC = tempfile.mktemp(suffix=".txt"); open(DOC, "w").close()
began = time.time(); app = start()
check("a window opens", wait(lambda: windows()), "no window")
print(f"      after {time.time() - began:.1f} s")
if KIND != "gtk": check("the page is ready", wait(lambda: last("ready")), reports)
time.sleep(1.5); settle()
x, y, w, h, mode, app_id = windows()[-1]
print("     ", windows()[-1]); shot("01-open")
if KIND == "gtk": click(x + w / 2, y + h / 2)

# --- Typing and Command-key shortcuts
type_text("one two three"); shows("typing", "one two three")
key(CMD, e.KEY_LEFT); type_text("a"); shows("Cmd-Left goes to the start of the line", "aone two three")
key(CMD, e.KEY_RIGHT); type_text("z"); shows("Cmd-Right goes to the end", "aone two threez")
key(ALT, e.KEY_LEFT); type_text("x"); shows("Option-Left goes back a word", "aone two xthreez")
key(ALT, e.KEY_BACKSPACE); shows("Option-Delete removes a word", "aone two threez")
key(CMD, SHIFT, e.KEY_LEFT); key(CMD, e.KEY_C); got = clipboard()
check("Cmd-Shift-Left selects, Cmd-C copies", got == "aone two ", repr(got)); shot("02-selected")
key(CMD, e.KEY_RIGHT); key(CMD, e.KEY_V); shows("Cmd-V pastes", "aone two threezaone two ")
key(CMD, e.KEY_Z); shows("Cmd-Z undoes", "aone two threez")
key(CMD, SHIFT, e.KEY_Z); shows("Cmd-Shift-Z redoes", "aone two threezaone two ")
key(CMD, e.KEY_BACKSPACE); shows("Cmd-Delete clears the line", "")
type_text("new"); key(CMD, e.KEY_A); key(CMD, e.KEY_X); got = clipboard()
check("Cmd-A and Cmd-X cut everything", got == "new" and text() == "", (got, text()))
type_text("c"); shows("typing is normal again", "c")
p = subprocess.Popen(["wl-copy", "-f"], env=ENV, stdin=subprocess.PIPE); p.stdin.write("naïve 日本".encode()); p.stdin.close()
time.sleep(0.5); key(CMD, e.KEY_A); key(CMD, e.KEY_V); shows("pastes another app's text", "naïve 日本"); p.terminate()

# --- Control, Emacs style, in every text field
key(CMD, e.KEY_A); type_text("one two"); key(CTRL, e.KEY_A); type_text("a"); shows("Control-A goes to the start", "aone two")
key(CTRL, e.KEY_E); type_text("z"); shows("Control-E to the end", "aone twoz")
key(CTRL, e.KEY_B); key(CTRL, e.KEY_B); key(CTRL, e.KEY_F); type_text("x"); shows("Control-B and F go along", "aone twoxz")
key(CTRL, e.KEY_H); shows("Control-H deletes back", "aone twoz")
key(CTRL, e.KEY_A); key(CTRL, e.KEY_D); shows("Control-D deletes forward", "one twoz")
key(CTRL, e.KEY_F); key(CTRL, e.KEY_K); shows("Control-K deletes the rest", "o")

if KIND != "gtk":
    check("the page sees Control, never the Windows key", not any("meta" in r.lower() for r in reports if r.startswith("key")),
          [r for r in reports if "meta" in r.lower()][:4])
    before = len(reports); key(e.KEY_LEFTMETA); last("key")
    check("Cmd alone does nothing", not [r for r in reports[before:] if r.startswith("key")], reports[before:])

# --- Menus
if KIND == "electron":
    click(x + 16, y + 52); check("the File menu opens", popups() == 1, popups()); shot("03-menu")
    click(x + 40, y + 84); check("choosing an item works", last("menu") == "New" and popups() == 0, (last("menu"), popups()))
    key(CMD, e.KEY_S); check("Cmd-S reaches the menu", last("menu") == "Save", last("menu"))
elif KIND == "firefox":
    click(x + w - 24, y + 64); check("the main menu opens", popups() == 1, popups()); shot("03-menu")
    key(e.KEY_ESC); check("Escape closes it", popups() == 0, popups())
    mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); move(x + 600, y + 400)
    for down in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, down); mouse.syn(); time.sleep(0.05)
    check("a context menu opens", popups() == 1, popups()); shot("04-context")
    click(x + 300, y + 600); check("and closes on a click elsewhere", popups() == 0, popups())
elif KIND == "gtk":
    shot("03-window")
    key(CMD, e.KEY_F); time.sleep(0.6); shot("04-find"); key(e.KEY_ESC)

if KIND in ("firefox", "chromium"):
    move(x + 600, y + 400); keyboard.write(e.EV_KEY, CTRL, 1); keyboard.syn(); press(True); press(False); keyboard.write(e.EV_KEY, CTRL, 0); keyboard.syn()
    check("Control-click opens the context menu", popups() == 1, popups()); key(e.KEY_ESC); check("and it closes", popups() == 0, popups())

# --- Browser keys
if KIND in ("firefox", "chromium"):
    n = len([r for r in reports if r.startswith("ready")])
    key(CMD, e.KEY_T); time.sleep(0.8); shot("05-tab"); key(CMD, e.KEY_W); time.sleep(0.6)
    check("Cmd-W closes a tab, not the window", len(windows()) == 1, windows())
    key(CMD, e.KEY_R)
    check("Cmd-R reloads", wait(lambda: len([r for r in reports if r.startswith("ready")]) > n, 8), reports[-4:])
    def reaches(text):
        """Whether the test page is the tab in use: it gets what is typed."""
        before = len(reports); key(e.KEY_F8); time.sleep(0.3); return any(r == "key: F8" for r in reports[before:]) == text
    key(CMD, e.KEY_T); time.sleep(0.8); check("another tab is in front", reaches(False), reports[-3:])
    key(CMD, e.KEY_1); time.sleep(0.5); check("Cmd-1 goes to the first tab", reaches(True), reports[-3:])
    key(CMD, e.KEY_9); time.sleep(0.5); check("Cmd-9 to the last", reaches(False), reports[-3:])
    key(CMD, ALT, e.KEY_LEFT); time.sleep(0.5); check("Cmd-Option-Left to the one before", reaches(True), reports[-3:])
    key(CMD, SHIFT, e.KEY_RIGHTBRACE); time.sleep(0.5); check("Cmd-Shift-] to the next", reaches(False), reports[-3:])
    key(CMD, e.KEY_W); time.sleep(0.6)
    key(CMD, e.KEY_Y); time.sleep(1.5); shot("08-history"); key(CMD, e.KEY_Y if KIND == "firefox" else e.KEY_W); time.sleep(0.6)
    key(CMD, ALT, e.KEY_I); time.sleep(3); shot("09-inspector"); key(CMD, ALT, e.KEY_I); time.sleep(1)
    key(CMD, e.KEY_J) if KIND == "firefox" else key(CMD, SHIFT, e.KEY_J); time.sleep(1.5); shot("10-downloads")
    if KIND == "chromium": key(CMD, e.KEY_W); time.sleep(0.6)
    elif len(windows()) > 1: key(CMD, e.KEY_W); time.sleep(0.6)
    check("one window is left", len(windows()) == 1, windows())

# --- Window management
mode = windows()[-1][4]
key(CMD, e.KEY_M); settle(); check("Cmd-M minimises", windows()[-1][4] == "minimized", windows())
m = windows()[-1]; time.sleep(0.2); click(m[0] + m[2] / 2, m[1] + m[3] / 2); settle()
check("and it comes back", windows()[-1][4] == mode, windows())
key(CTRL, CMD, e.KEY_F); settle(); time.sleep(0.5); shot("06-fullscreen")
check("full screen", near(windows()[-1][:4], (0, 0, WIDTH, HEIGHT)) and windows()[-1][4] == "fullscreen", windows())
key(CTRL, CMD, e.KEY_F); settle(); check("and back", windows()[-1][4] == mode, windows())

if KIND == "gtk": text()
key(CMD, e.KEY_Q)
check("Cmd-Q quits", wait(lambda: app.poll() is not None, 8), (app.poll(), windows()))
check("no window is left", windows() == [], windows())
if app.poll() is None: shot("07-still-open"); app.terminate()
finish()
