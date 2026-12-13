#!/usr/bin/env python3
"""Table, sidebar, split view and toolbar. Expects the Gallery's browser page."""
from rig import *
def last(prefix): return value(prefix) or ""
def popups(): time.sleep(0.25); return int(mdbg.send("popups"))
X, Y, W, H = windows()[-1][:4]
def at(x, y): return (X + x, Y + y)
def row(n): return at(300, 89 + 24 * n)
right = lambda p: (move(*p), time.sleep(0.05), [(mouse.write(e.EV_KEY, e.BTN_RIGHT, d), mouse.syn(), time.sleep(0.05)) for d in (1, 0)])

# --- Selecting
click(*row(2)); check("a click selects a row", last("files: ") == "1 File 3", last("files: "))
keyboard.write(e.EV_KEY, SHIFT, 1); keyboard.syn(); click(*row(6)); keyboard.write(e.EV_KEY, SHIFT, 0); keyboard.syn()
check("Shift-click a range", last("files: ") == "5 File 3", last("files: "))
keyboard.write(e.EV_KEY, CMD, 1); keyboard.syn(); click(*row(4)); click(*row(9)); keyboard.write(e.EV_KEY, CMD, 0); keyboard.syn()
check("Command-click takes out and adds", last("files: ") == "5 File 3", last("files: ")); shot("1-selected")
right(row(3)); check("the menu is about the selection", popups() == 1); shot("2-menu"); key(e.KEY_DOWN); key(e.KEY_ENTER); check("all of it", last("menu: ") == "open 5", last("menu: "))
right(row(0)); popups(); key(e.KEY_DOWN); key(e.KEY_ENTER); check("or about another row", last("menu: ") == "open 1" and last("files: ") == "1 File 1", last("menu: "))
click(*row(1), 2); check("a double click opens", last("open: ") == "File 2", last("open: "))

# --- Keys
key(e.KEY_DOWN); check("Down", last("files: ") == "1 File 3", last("files: "))
key(SHIFT, e.KEY_DOWN); key(SHIFT, e.KEY_DOWN); check("Shift-Down adds", last("files: ") == "3 File 3", last("files: "))
key(SHIFT, e.KEY_UP); check("Shift-Up takes it back", last("files: ") == "2 File 3", last("files: "))
key(e.KEY_END); time.sleep(0.6); check("End", last("files: ") == "1 File 5000", last("files: ")); shot("3-end")
key(e.KEY_ENTER); check("Return opens", last("open: ") == "File 5000", last("open: "))
key(CMD, e.KEY_A); check("Command-A selects all", last("files: ") == "5000 File 1", last("files: "))
time.sleep(1); type_text("file 42"); check("typing a name goes there", last("files: ") == "1 File 42", last("files: ")); time.sleep(0.6); shot("4-typed")
key(e.KEY_HOME); time.sleep(0.6); check("Home", last("files: ") == "1 File 1", last("files: "))
drag(row(1), at(300, H + 30), 0.6, release=False); time.sleep(0.8); press(False)
n = int(last("files: ").split()[0]); check("dragging out of the list scrolls on", n > 20, n); key(e.KEY_HOME); time.sleep(0.8)

# --- Titles
click(*at(570, 65)); check("a click on a title sorts", last("sorted: ").startswith("1 true"), last("sorted: ")); shot("5-sorted")
click(*at(570, 65)); check("a second one turns the order round", last("sorted: ").startswith("1 false"), last("sorted: "))
n = len([l for l in log() if l.startswith("sorted")]); drag(at(620, 65), at(660, 65), 0.4); shot("6-wider")
check("dragging the edge of a column does not sort", len([l for l in log() if l.startswith("sorted")]) == n)

# --- Split view and sidebar
click(*at(80, 72)); check("the sidebar", last("place: ") == "Recents", last("place: ")); shot("7-sidebar")
drag(at(180, 300), at(260, 300), 0.5); check("dragging the line", last("split: ") in ("259", "260", "261"), last("split: ")); shot("8-wide")
drag(at(260, 300), at(420, 300), 0.5); check("only as far as allowed", last("split: ") == "300", last("split: "))
drag(at(300, 300), at(30, 300), 0.5); time.sleep(0.5); check("dragging it shut", last("split: ") == "0", last("split: ")); shot("9-shut")
click(*at(106, 26)); time.sleep(0.6); check("the toolbar button brings it back", last("split: ") == "300", last("split: "))

# --- Toolbar
click(*at(582, 26)); check("a button in the title bar", last("tool: ") == "icons", last("tool: "))
check("is not a drag of the window", near(windows()[-1][:2], (X, Y)))
drag(at(480, 26), at(500, 56), 0.4); check("but next to it the window moves", near(windows()[-1][:2], (X + 20, Y + 30)), windows()[-1])
X += 20; Y += 30
drag((X + W - 1, Y + H - 1), (X + 340, Y + H - 1), 0.6); time.sleep(0.4); w = windows()[-1][2]; shot("A-narrow")
click(*at(w - 26, 26)); check("what does not fit goes into a menu", popups() == 1); shot("B-more"); key(e.KEY_END); key(e.KEY_ENTER); check("and works there", last("tool: ") == "delete", last("tool: "))
stats("browser")
finish()
