#!/usr/bin/env python3
"""Files together with the rest of the system. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
def front(): return [w[5] for w in windows() if w[4] not in ("hidden", "minimized")][-1]
def start(*command, name):
    p = subprocess.Popen(command, env={**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "GDK_BACKEND": "wayland"}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    check(f"{name} starts", wait(lambda: titled(name), 15), apps()); settle(); pump(0.5); return p
wait(lambda: len(shown()) == 9); settle()

# --- From the Dock
check("Files has its own name and icon", "Files" in names(), names())
go("Trash"); click(*middle("Trash")); check("the Trash opens in Files", wait(lambda: "Trash" in titles()), titles()); away(); shot("1-trash")
key(CMD, e.KEY_W); wait(lambda: "Trash" not in titles())
go("Files"); click(*middle("Files")); away(); key(CMD, e.KEY_W); check("no window", wait(lambda: not titles()), titles()); check("but it still runs", "Files" in names())
go("Files"); click(*middle("Files")); check("the Dock brings a new one", wait(lambda: titles() == ["files-home"]), titles()); away()

# --- Other apps ask
editor = start("foot", name="foot")
before = len(titles()); subprocess.run(["xdg-open", DOCS], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "Larkspur", "XDG_DATA_DIRS": "/usr/local/share:/usr/share"}); check("xdg-open shows a folder", wait(lambda: "Documents" in titles()), titles()); settle()
check("in front", wait(lambda: front() == "Files"), front()); shot("2-asked")

# --- Dragging to an app of another kind and back
editor.terminate(); wait(lambda: not titled("foot")); key(CMD, e.KEY_W); key(CMD, e.KEY_W); wait(lambda: not titles())
os.makedirs("/tmp/other", exist_ok=True)
for f in os.listdir("/tmp/other"): os.remove("/tmp/other/" + f)
open("/tmp/other/Foreign.txt", "w").write("from elsewhere")
nautilus = start("nautilus", "--new-window", "/tmp/other", name="org.gnome.Nautilus"); pump(1.5)
call("ShowFolders", f"['file://{DOCS}']", ""); wait(lambda: titles() == ["Documents"]); settle(); pump(0.5)
def place_window(app, x, y):
    w = titled(app); drag((w[0] + w[2] * 0.5, w[1] + 12), (x + w[2] * 0.5, y + 12), 0.4); settle()
fx, fy, fw, fh = frame_at(); drag((fx + fw - 2, fy + fh - 2), (fx + 620, fy + 500), 0.4); settle(); place_window("Files", 20, 40); shot("3-both")
n = titled("org.gnome.Nautilus"); print("     ", windows())
place_window("org.gnome.Nautilus", WIDTH - 720, 300); n = titled("org.gnome.Nautilus"); shot("4-placed")
call("ShowFolders", f"['file://{DOCS}']", ""); click(*spot(node("Places"), 0.5, 0.02)); settle()
target = (min(n[0] + n[2] - 60, WIDTH - 30), n[1] + n[3] - 160)
carry(icon("Budget 2026.csv"), target, hold=0.4, seconds=0.8); check("a file goes to Nautilus", wait(lambda: os.path.exists("/tmp/other/Budget 2026.csv")), os.listdir("/tmp/other")); shot("5-given"); print("     ", os.listdir("/tmp/other"), on_disk(DOCS + "/Budget 2026.csv"))
click(n[0] + 575, n[1] + 120); pump(0.3); carry((n[0] + 575, n[1] + 120), (20 + 480, 40 + 420), hold=0.4, seconds=0.8); check("and one comes from there", wait(lambda: on_disk(DOCS + "/Foreign.txt")), names_in(DOCS)); shot("6-taken"); print("     ", os.listdir("/tmp/other"))
nautilus.terminate()
check("it still runs", "crashed" not in open(LOG).read())
finish()
