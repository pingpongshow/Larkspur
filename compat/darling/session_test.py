#!/usr/bin/env python3
"""Darwin binaries through Darling in a Larkspur session (x86-64), level 3 of docs/phase5.md.
An AppKit app built for Darwin opens through Darling's X11 drawing, xwayland-satellite and
the window server; a click reaches its button. Needs Darling with
compat/darling/patches applied, and the programs from compat/darling/samples built on a
Darwin host (compat/darling/build-samples.sh) in SAMPLES.

  python3 compat/darling/session_test.py OUT [SAMPLES]   (from ~/larkspur, in the x86-64 VM)
"""
import glob, os, signal, subprocess, sys, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tests"))
SAMPLES = os.path.abspath(sys.argv[2] if len(sys.argv) > 2 else os.path.expanduser("~/darwin"))
from rig import *

display = next((":" + os.path.basename(p)[1:] for p in sorted(glob.glob("/tmp/.X11-unix/X*"))), None)
check("the session has an X display for old apps", display is not None)
env = {**os.environ, "DISPLAY": display or ":0"}; env.pop("WAYLAND_DISPLAY", None)
LOG = "/tmp/darling-session.log"
def wait(f, seconds=60):
    end = time.time() + seconds
    while time.time() < end:
        if f(): return True
        time.sleep(0.2)
    return False
def log(): return open(LOG).read()

# A command-line program first (level 2), with Darling's container started by it.
# Paths are Darwin's inside Darling: the programs are given relative to SAMPLES. Output goes
# to a file, since the container that the first command starts would hold a pipe open.
with open("/tmp/darling-cli.log", "w") as f:
    subprocess.run(["darling", "shell", "./hello-c", "one", "two"], cwd=SAMPLES, stdout=f, stderr=subprocess.STDOUT, timeout=300)
out = open("/tmp/darling-cli.log").read()
check("a Darwin command-line program runs", out.strip().endswith("hello on Darwin, 2 arguments"), out)

# Wake the screen, which may have gone dark while idle.
move(WIDTH / 2, HEIGHT / 2); time.sleep(0.3); move(WIDTH / 2 + 40, HEIGHT / 2); time.sleep(1)
before = len(windows())
app = subprocess.Popen(["darling", "shell", "./steps-objc"], env=env, cwd=SAMPLES,
                       stdout=open(LOG, "w"), stderr=subprocess.STDOUT, start_new_session=True)
try:
    check("the AppKit app reaches the end of its setup", wait(lambda: "step show done" in log()), log()[-400:])
    check("its window opens in the session", wait(lambda: len(windows()) > before, 20), windows())
    settle(); time.sleep(1.5); shot("darling-1-window")
    x, y, w, h = windows()[-1][:4]
    # The button: 20 points from the left, 40 from the bottom, 100 by 32 (steps.m).
    click(x + 70, y + h - 56)
    check("a click reaches its button, which changes the label", wait(lambda: "pressed" in log(), 10), log()[-300:])
    time.sleep(1); shot("darling-2-pressed")
finally:
    # The program runs in Darling's container, started by its launchd, not under `darling
    # shell` (which is set-user-ID and cannot be signalled): it is found by its command line.
    subprocess.run(["pkill", "-TERM", "-u", str(os.getuid()), "-f", "^\\./steps-objc$"])
    try: app.wait(10)
    except subprocess.TimeoutExpired: subprocess.run(["pkill", "-KILL", "-u", str(os.getuid()), "-f", "^\\./steps-objc$"])
check("the window closes with the app", wait(lambda: len(windows()) == before, 15), windows())
finish()
