#!/usr/bin/env python3
"""Shortcuts that differ from app to app: Files and LibreOffice Writer."""
import os, shutil, subprocess, tempfile
from rig import *

ENV = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "Larkspur", "GTK_A11Y": "none"}
def wait(what, seconds=8):
    end = time.time() + seconds
    while time.time() < end:
        if what(): return True
        time.sleep(0.05)
    return False
def start(*command): return subprocess.Popen(command, env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
def count(): return len(windows())
def copied():
    time.sleep(0.3)
    try: return subprocess.run(["wl-paste", "-n"], env=ENV, capture_output=True, timeout=5).stdout.decode()
    except subprocess.TimeoutExpired: return "timed out"

# --- Files
base = tempfile.mkdtemp(dir=os.path.expanduser("~")); inner = f"{base}/outer/inner"; os.makedirs(inner)
for name in ("one.txt", ".hidden.txt"): open(f"{inner}/{name}", "w").write(name)
def place():
    """The folder that is open, from the path bar."""
    key(CMD, SHIFT, e.KEY_G); time.sleep(0.4); key(CMD, e.KEY_A); key(CMD, e.KEY_C); got = copied(); key(e.KEY_ESC); time.sleep(0.3)
    return os.path.basename(got.replace("file://", "").rstrip("/"))
app = start("nautilus", "--new-window", inner)
check("Files opens", wait(lambda: count() == 1, 25)); time.sleep(2); settle(); print("     ", windows()); shot("01-files")
check("Cmd-Shift-G asks for a folder", place() == "inner", place())
key(CMD, e.KEY_UP); time.sleep(0.8); check("Cmd-Up opens the folder around it", place() == "outer", place())
key(CMD, e.KEY_LEFTBRACE); time.sleep(0.8); check("Cmd-[ goes back", place() == "inner", place())
key(CMD, e.KEY_RIGHTBRACE); time.sleep(0.8); check("Cmd-] goes forward", place() == "outer", place())
key(e.KEY_DOWN); time.sleep(0.2); key(CMD, e.KEY_DOWN); time.sleep(0.8); check("Cmd-Down opens what is selected", place() == "inner", place())
key(CMD, SHIFT, e.KEY_DOT); time.sleep(0.5); shot("02-hidden"); key(CMD, SHIFT, e.KEY_DOT); time.sleep(0.5)
key(CMD, e.KEY_A); time.sleep(0.2); key(CMD, e.KEY_I); check("Cmd-I shows what it is", wait(lambda: count() == 2 or int(mdbg.send("popups")) > 0, 3), windows()); time.sleep(0.5); shot("03-info")
key(e.KEY_ESC); time.sleep(0.6)
if count() == 2: key(CMD, e.KEY_W); time.sleep(0.6)
key(CMD, e.KEY_A); time.sleep(0.2); key(CMD, e.KEY_BACKSPACE)
check("Cmd-Delete moves it to the trash", wait(lambda: not os.path.exists(f"{inner}/one.txt"), 4), os.listdir(inner)); shot("04-trashed")
key(CMD, e.KEY_Z); check("Cmd-Z brings it back", wait(lambda: os.path.exists(f"{inner}/one.txt"), 4), os.listdir(inner))
key(CMD, e.KEY_W); check("Cmd-W closes the window", wait(lambda: count() == 0), windows())
shutil.rmtree(base)

# --- LibreOffice
doc = tempfile.mktemp(suffix=".fodt"); profile = tempfile.mkdtemp()
app = start("soffice", f"-env:UserInstallation=file://{profile}", "--norestore", "--nologo", "--writer")
check("Writer opens", wait(lambda: count() >= 1, 60)); time.sleep(5); settle(); print("     ", windows()); shot("05-writer")
x, y, w, h, *_ = windows()[-1]; click(x + w / 2, y + h / 2); time.sleep(0.5)
def text(): key(CMD, e.KEY_A); time.sleep(0.2); key(CMD, e.KEY_C); got = copied().strip(); key(e.KEY_RIGHT); return got
type_text("Alpha beta"); check("typing", text() == "Alpha beta", text())
key(CTRL, e.KEY_A); type_text("x"); check("Control-A goes to the start", text() == "xAlpha beta", text())
key(CMD, e.KEY_Z); time.sleep(0.3); undone = text(); check("Cmd-Z undoes", undone == "Alpha beta", undone)
key(CMD, SHIFT, e.KEY_Z); time.sleep(0.3); check("Cmd-Shift-Z redoes", text() == "xAlpha beta", text())
key(CMD, e.KEY_LEFT); key(ALT, e.KEY_RIGHT); type_text("y"); shot("06-words"); check("Option-Right goes on a word", "y" in text() and not text().startswith("y"), text())
key(CMD, ALT, e.KEY_F); check("Cmd-Option-F finds and replaces", wait(lambda: count() == 2, 5), windows()); time.sleep(0.5); shot("07-replace"); key(e.KEY_ESC); time.sleep(0.6)
key(CMD, e.KEY_Q); time.sleep(1.5); shot("08-quit")
app.terminate(); subprocess.run(["pkill", "-f", profile]); shutil.rmtree(profile, ignore_errors=True)
finish()
