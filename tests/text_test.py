#!/usr/bin/env python3
"""Multi-line text and its menu. Expects the Gallery app on its text page."""
import ast
from rig import *

def state():
    """(selection start, end, length, end of the text)"""
    time.sleep(0.12)
    lines = [l for l in log() if l.startswith("text: ")]
    _, a, b, n, rest = lines[-1].split(" ", 4)
    return int(a), int(b), int(n), rest
def popups(): time.sleep(0.2); return int(mdbg.send("popups"))
def scrolled(): return int((value("scrolled: ") or "0"))
def right_click(x, y):
    move(x, y); time.sleep(0.05)
    for down in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, down); mouse.syn(); time.sleep(0.05)

X, Y, W, H = windows()[-1][:4]; TOP = Y + 38
key(CMD, e.KEY_DOWN); length = state()[2]
check("Command-Down goes to the end", state()[:2] == (length, length), state())
key(CMD, e.KEY_UP); check("Command-Up to the start", state()[:2] == (0, 0), state())
shot("1-text")

# --- Moving
key(e.KEY_DOWN); check("Down goes a line down", state()[0] == 10, state())
key(CMD, e.KEY_RIGHT); check("Command-Right to the end of the line", state()[0] == 22, state())
key(e.KEY_DOWN); key(e.KEY_DOWN); long = state()[0]
check("through the empty line into the wrapped paragraph, keeping the column", 24 + 8 < long < 24 + 40, long)
key(CMD, e.KEY_RIGHT); line_end = state()[0]; shot("2-line-end")
key(CMD, e.KEY_LEFT); check("the end of a wrapped line belongs to that line", state()[0] == 24, (line_end, state()))
key(e.KEY_DOWN); check("the next line starts where it ended", state()[0] == line_end, (line_end, state()))
key(ALT, e.KEY_DOWN); check("Option-Down to the end of the paragraph", state()[0] == 24 + 119, state())
key(e.KEY_DOWN); key(CMD, e.KEY_LEFT); at = state()[0]; key(e.KEY_LEFT); check("Left moves on in Arabic", state()[0] == at + 1, (at, state()))

# --- Editing
key(CMD, e.KEY_DOWN); key(e.KEY_ENTER); type_text("hello world"); check("Return starts a new line", state()[2] == length + 12 and "\\nhello world" in state()[3], state())
key(e.KEY_TAB); type_text("x"); check("Tab types a tab", "world\\tx" in state()[3], state())
key(ALT, e.KEY_BACKSPACE); key(ALT, e.KEY_BACKSPACE); check("Option-Delete by word", state()[3].endswith('\\nhello "'), state())
for _ in range(12): key(CMD, e.KEY_Z)
check("Command-Z takes all of it back", state()[2] == length, state())
for _ in range(12): key(CMD, SHIFT, e.KEY_Z)
check("and Shift-Command-Z brings it back", state()[3].endswith('\\nhello "'), state())
for _ in range(12): key(CMD, e.KEY_Z)
key(CMD, e.KEY_UP); key(CTRL, e.KEY_K); check("Control-K cuts to the end of the line", state()[2] == length - 9, state())
key(CTRL, e.KEY_Y); check("Control-Y puts it back", state()[2] == length, state())
key(CMD, e.KEY_UP); key(SHIFT, e.KEY_DOWN); check("Shift-Down selects", state()[:2] == (0, 10), state())

# --- Mouse
click(X + 60, TOP + 66, 2); check("a double click selects a word", state()[1] - state()[0] == 5, state())
click(X + 60, TOP + 66, 3); check("a triple click the paragraph", state()[:2] == (24, 24 + 120), state()); shot("3-paragraph")
drag((X + 12, TOP + 20), (X + 100, TOP + 100)); check("dragging selects across lines", state()[0] == 0 and state()[1] > 40, state()); shot("4-dragged")

# --- Menu
click(X + 12, TOP + 20)
right_click(X + 60, TOP + 66); check("right-click opens the menu", popups() == 1, popups()); shot("5-menu")
check("and selects the word it is about", state()[1] - state()[0] == 5, state())
key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_DOWN); shot("6-menu-keys"); key(e.KEY_ENTER); time.sleep(0.3)
check("Copy by keyboard closes it", popups() == 0, popups())
key(CMD, e.KEY_DOWN); key(CMD, e.KEY_V); check("what was copied can be pasted", state()[2] == length + 5 and "endquick" in state()[3], state())
right_click(X + 60, TOP + 66); popups(); click(X + 300, TOP + 250); check("a click elsewhere only closes it", popups() == 0 and state()[1] - state()[0] == 5, state())
before = state(); right_click(X + 60, TOP + 66); popups(); move(X + 80, TOP + 66 + 5 + 33 + 11); time.sleep(0.1); shot("7-menu-mouse"); press(True); press(False); time.sleep(0.4)
check("Cut with the mouse", popups() == 0 and state()[2] == before[2] - 5, (before, state()))
key(CMD, e.KEY_Z); right_click(WIDTH - 60 if X + W > WIDTH - 60 else X + W - 20, Y + H - 12); popups(); shot("8-corner"); key(e.KEY_ESC); check("Escape closes it", popups() == 0)
mouse.write(e.EV_KEY, e.BTN_RIGHT, 1); move(X + 60, TOP + 66); mouse.syn(); time.sleep(0.5); move(X + 80, TOP + 66 + 5 + 33 + 22 * 2 + 11 * 1); time.sleep(0.2)
mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); mouse.syn(); time.sleep(0.4); check("press, drag and release chooses too", popups() == 0)

# --- Scrolling
key(CMD, e.KEY_DOWN)
for _ in range(16): key(e.KEY_ENTER)
time.sleep(0.5); check("the text scrolls with the caret", scrolled() > 40, scrolled()); shot("9-scrolled")
key(CMD, e.KEY_UP); time.sleep(0.6); check("and back", scrolled() == 0, scrolled())
stats("text")
finish()
