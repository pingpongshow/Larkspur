#!/usr/bin/env python3
"""The Orca screen reader operates the Hello app: checks what it says.

Expects the server and the Hello app as session_test.py does.
"""
import os, subprocess
from rig import *

HERE = os.path.dirname(os.path.abspath(__file__))
SPOKEN = "/tmp/spoken"
open(SPOKEN, "w").close()
# Orca insists on an X11 display being named, but does without one.
orca = subprocess.Popen(
    ["python3", f"{HERE}/silent_voice/run_orca.py"], stderr=open("/tmp/orca.err", "w"),
    env={**os.environ, "DISPLAY": ":99", "WAYLAND_DISPLAY": "wayland-1", "SPOKEN": SPOKEN})
heard = 0

def says(label, *wanted, timeout=4):
    """Checks that each of these is said, in this order, after the last check."""
    global heard
    end = time.time() + timeout
    while True:
        lines = open(SPOKEN, encoding="utf-8").read().splitlines()
        rest = iter(lines[heard:])
        ok = all(any(w in line for line in rest) for w in wanted)
        if ok or time.time() > end: break
        time.sleep(0.05)
    time.sleep(0.3)  # Anything still being said belongs to this step.
    lines = open(SPOKEN, encoding="utf-8").read().splitlines()
    check(label, ok, lines[heard:])
    new, heard = lines[heard:], len(lines)
    return new

try:
    says("it starts and reads the window", "Screen reader on", "Hello, Larkspur", timeout=20)
    key(e.KEY_TAB); says("Tab reads the field", "Your name entry")
    type_text("Hi you"); says("typing is spoken", "H", "i", "space", "y", "o", "u")
    expect = value("name: "); check("and still reaches the app", expect == "Hi you", expect)
    key(e.KEY_LEFT); says("moving reads the letter", "u")
    key(CMD, e.KEY_LEFT); says("moving to the start reads the first letter", "H")
    key(CTRL, e.KEY_E); time.sleep(0.5)
    key(e.KEY_TAB); says("the password field is recognised", "Password password text")
    type_text("abc"); spoken = says("password letters are dots", "•", "•", "•")
    check("and never spoken", not set("abc") & set("".join(spoken)), spoken)
    check("they reach the app", value("password length: ") == "3", value("password length: "))
    key(e.KEY_TAB); says("the button is read", "Spring button")
    key(e.KEY_SPACE); says("and its new title, once pressed", "Spring (1)")

    # --- Orca's own commands
    before = len(log())
    key(e.KEY_INSERT, e.KEY_T); says("Orca key and T tells the time", ":")
    key(e.KEY_KP7); says("the keypad reads the line above", "Password")
    check("commands do not reach the app", len(log()) == before, log()[before:])
finally:
    orca.terminate()
    try: orca.wait(5)
    except subprocess.TimeoutExpired: orca.kill()
key(SHIFT, e.KEY_TAB); key(SHIFT, e.KEY_TAB); key(CMD, e.KEY_A); type_text("after")
check("typing works once Orca has gone", value("name: ") == "after", value("name: "))
finish()
