#!/usr/bin/env python3
"""The keyboard on the screen: it comes up for typing by touch when the keyboard is
folded away, types the user's layout, and goes again.

Expects the menu bar (SHELL_BAR=1) and the Gallery app on its text page.
"""
from rig import *
from touchscreen import Touchscreen, TabletSwitch

screen = Touchscreen(WIDTH, HEIGHT)
switch = TabletSwitch()
def keyboard():
    time.sleep(0.6)
    return next((tuple(map(int, l.split()[:4])) for l in mdbg.send("layers").splitlines() if l.endswith(" Keyboard")), None)
def text():
    time.sleep(0.2)
    lines = [l for l in log() if l.startswith("text: ")]
    return eval(lines[-1].split(" ", 4)[4]) if lines else ""

X, Y, W, H = windows()[-1][:4]; TOP = Y + 38
field = (X + 200, TOP + 120)

screen.tap(*field)
check("with a keyboard at hand, none comes up on the screen", keyboard() is None)
switch.set(True)
board = keyboard()
check("folding the keyboard away while typing by touch brings it up", board is not None, mdbg.send("layers")); shot("1-keyboard")
check("along the bottom of the screen, as wide as it, the Dock giving way", board and board[0] == 0 and board[2] == WIDTH and board[1] + board[3] == HEIGHT, board)
bx, by, bw, bh = board
unit = min(64, (bw - 16) / 15); row = unit * 0.82 + 6; left = (bw - unit * 15) / 2
def at(column, line):
    """The middle of a key, in widths of a letter key from the left of its row."""
    return (bx + left + unit * (column + 0.5), by + 8 + row * line + unit * 0.41)

# The wide keys share what is left of a row: Tab and Caps Lock are two keys wide.
key(CMD, e.KEY_DOWN); before = text()
screen.tap(*at(2 + 4, 1))     # T in the second row, after Tab
screen.tap(*at(2 + 5, 2))     # H in the third row, after Caps Lock
check("its keys type", text().endswith("th"), text()[-20:])
screen.tap(*at(0.5, 3))       # Shift
screen.tap(*at(2, 2))         # A
screen.tap(*at(2, 2))
check("Shift holds for one key", text().endswith("thAa"), text()[-20:])
screen.tap(*at(14.25, 0))     # Delete
check("Delete", text().endswith("thA"), text()[-20:])
shot("2-typed")

screen.tap(*at(0.625, 4))     # The key that hides it
check("its own key hides it", keyboard() is None)
screen.tap(*field)
check("and a tap in the text brings it back", keyboard() is not None)
switch.set(False)
key(e.KEY_ESC)
screen.tap(*field)
check("with the keyboard unfolded it goes", keyboard() is None)
finish()
