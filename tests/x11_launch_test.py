#!/usr/bin/env python3
"""Apps that the shell opens, from the Dock, Applications or Spotlight, can reach the X display.
They inherit the shell's environment, so an X11 app such as RustDesk quit at once without it.
Run with SHELL_BAR=1."""
import glob, subprocess
from rig import *

def environment(pid):
    return dict(v.split("=", 1) for v in open(f"/proc/{pid}/environ").read().split("\0") if "=" in v)

display = next((":" + os.path.basename(p)[1:] for p in sorted(glob.glob("/tmp/.X11-unix/X*"))), None)
check("there is an X display", display is not None)
shell = subprocess.run(["pgrep", "-n", "-x", "larkspur-shell"], capture_output=True, text=True).stdout.split()
check("the shell runs", bool(shell))
env = environment(shell[0])
check("the shell knows the X display", env.get("DISPLAY") == display, env.get("DISPLAY"))
check("and the Wayland one", env.get("WAYLAND_DISPLAY") == mdbg.display(), env.get("WAYLAND_DISPLAY"))

# An X11 app started with exactly what the shell hands on opens a window.
before = len(windows())
clock = subprocess.Popen(["xclock"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
end = time.time() + 15
while time.time() < end and len(windows()) == before and clock.poll() is None: time.sleep(0.2)
check("an X11 app opened as the shell would opens", len(windows()) == before + 1 and clock.poll() is None, (windows(), clock.poll()))
settle(); shot("1-xclock")
clock.terminate()
finish()
