#!/usr/bin/env python3
"""Every app rests when nothing happens: no window draws without a reason. Expects SHELL_BAR=1 and HOME set up as for Files."""
from app_rig import *
def used(pid): f = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split(); return (int(f[11]) + int(f[12])) / 100
HOME = "/tmp/idle-home"; shutil.rmtree(HOME, ignore_errors=True)
for d in ("Documents", "Pictures", "Desktop", ".config"): os.makedirs(f"{HOME}/{d}")
for i in range(30): open(f"{HOME}/Documents/File {i}.txt", "w").write("text\n" * i)
def picture(path): subprocess.run(["python3", "-c", f"from PIL import Image; Image.linear_gradient('L').save('{path}')"], check=True)
picture(HOME + "/Pictures/One.png")
# What each may use, in percent of a processor. Only the one that measures has something to do.
APPS = {"Hello": ("", []), "Gallery": ("", []), "Files": ("", []), "Terminal": ("", []), "TextEditor": ("", [HOME + "/Documents/File 9.txt"]), "Preview": ("", [HOME + "/Pictures/One.png"]),
        **{f"Settings {page}": (page, [page]) for page in ("appearance", "wallpaper", "keyboard", "sound", "printers", "users", "dock")}, "ActivityMonitor": ("", [])}
assist(False)
for name, (_, args) in APPS.items():
    exe = name.split()[0]; app = App(exe, exe, HOME); p = app.launch(*args); time.sleep(6)
    if p.poll() is not None: check(f"{name} runs", False, open(app.log).read()[-300:]); continue
    a = used(p.pid); time.sleep(5); share = (used(p.pid) - a) / 5 * 100
    limit = 5 if exe == "ActivityMonitor" else 1; print(f"      {name}: {share:.1f} %"); check(f"{name} rests", share <= limit, f"{share:.1f} %"); p.terminate(); p.wait(5); time.sleep(0.5)
finish()
