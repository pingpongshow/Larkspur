#!/usr/bin/env python3
"""Command-key shortcuts in a terminal: Cmd copies and pastes, Control belongs to the program.

Run with APP="exec foot bash /home/dev/larkspur/tests/apps/terminal.sh".
"""
import os, subprocess
from rig import *

# Foot writes messages to the usual log, over what others append there.
def log(): return open("/tmp/terminal.log", encoding="utf-8").read().splitlines()

env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
def copied(): return subprocess.run(["wl-paste", "-n"], env=env, capture_output=True, timeout=5).stdout.decode()

time.sleep(1)
x, y, w, h, _, app = windows()[-1]
check("foot is recognised", app == "foot", app)
click(x + w / 2, y + h / 2); time.sleep(0.2)

p = subprocess.Popen(["wl-copy", "-f"], env=env, stdin=subprocess.PIPE)
p.stdin.write(b"from the clipboard"); p.stdin.close(); time.sleep(0.4)
key(CMD, e.KEY_V); time.sleep(0.2); key(e.KEY_ENTER); time.sleep(0.2)
check("Cmd-V pastes", "line: from the clipboard" in log(), log())

key(CTRL, e.KEY_C); time.sleep(0.3)
check("Control-C interrupts the program", "interrupted" in log(), log())

# The whole screen is the word LARKSPUR now, so any double-click selects it.
for dy in (60, 100, 140): click(x + 30, y + dy, times=2); time.sleep(0.3)
key(CMD, e.KEY_C); time.sleep(0.3)
check("Cmd-C copies", copied() == "LARKSPUR", copied())
check("and does not interrupt", log().count("interrupted") == 1, log())
shot("1-selected")
key(CMD, e.KEY_W); time.sleep(0.8)
check("Cmd-W closes the window", len(windows()) == 0, windows())
finish()
