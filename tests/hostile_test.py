#!/usr/bin/env python3
"""An app that breaks the rules must not take the session down with it.

Needs a running input method, as image/dev-vm/test-input-method.sh starts.
"""
import os, subprocess
from rig import *

HERE = os.path.dirname(os.path.abspath(__file__))
C = f"{HERE}/../kit/Sources/CWayland"
program = "/tmp/bad_text_input"
subprocess.run(["cc", "-o", program, f"{HERE}/apps/bad_text_input.c", *[f"{C}/{f}" for f in os.listdir(C) if f.endswith(".c")],
                f"-I{C}/include", "-lwayland-client"], check=True)
time.sleep(2)  # fcitx5 starts in its own time.

env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
done = subprocess.run([program], env=env, capture_output=True, text=True, timeout=10)
check("the bad values were sent and answered", done.stdout.strip() == "sent", f"exit {done.returncode} {done.stderr}")
time.sleep(0.5)
try: alive = len(windows()) == 1
except OSError: alive = False
if check("the window server lives on", alive):
    x, y, *_ = windows()[-1]
    click(x + 130, y + 154); time.sleep(0.3); type_text("still here")
    check("and so does typing", value("name: ") == "still here", value("name: "))
finish()
