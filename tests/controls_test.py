#!/usr/bin/env python3
"""Every basic control by mouse and by keyboard. Expects the Gallery's controls page."""
from rig import *
def last(prefix): time.sleep(0.12); return value(prefix) or ""
def popups(): time.sleep(0.25); return int(mdbg.send("popups"))
X, Y, W, H = windows()[-1][:4]
def at(x, y): return (X + x, Y + y)   # as seen in the picture of the window

# --- Mouse
click(*at(130, 108)); check("a click checks a box", last("agree: ") == "true", last("agree: "))
move(*at(130, 108)); press(True); move(*at(130, 300)); press(False); check("releasing elsewhere does nothing", last("agree: ") == "true")
click(*at(207, 108)); check("mixed becomes on", last("several: ") == "true", last("several: "))
click(*at(130, 192)); check("radio button", last("size: ") == "2", last("size: "))
click(*at(140, 265)); check("a click slides the switch on", last("switch: ") == "true", last("switch: "))
drag(at(150, 265), at(128, 265), 0.3); check("dragging it back turns it off", last("switch: ") == "false", last("switch: "))
drag(at(221, 299), at(424, 299), 0.5); v = float(last("slider: ") or 0); check("dragging the slider", v > 0.9, v); shot("1-slid")
click(*at(280, 299)); v = float(last("slider: ") or 0); check("a click on its track jumps there", 0.45 < v < 0.55, v)
click(*at(370, 333)); check("steps snap", last("steps: ") == "4", last("steps: "))
time.sleep(0.15); n = len(log()); click(*at(300, 375)); click(*at(292, 108)); time.sleep(0.2)
check("what is not available does not react", len(log()) == n, log()[n:])
click(*at(180, 228)); check("the pop-up button opens a menu", popups() == 1); shot("2-popup")
click(*at(180, 250)); check("and takes another choice", popups() == 0 and last("colour: ") == "2", last("colour: "))
move(*at(180, 228)); press(True); time.sleep(0.5); move(*at(180, 206)); time.sleep(0.1); press(False)
check("press, slide and release", popups() == 0 and last("colour: ") == "1", last("colour: "))

# --- Keyboard
key(e.KEY_TAB); key(e.KEY_TAB); key(e.KEY_TAB); key(e.KEY_SPACE); check("Tab and Space", last("several: ") == "false", last("several: "))
key(e.KEY_TAB); key(e.KEY_UP); check("Tab goes to the chosen radio button, Up chooses the one above", last("size: ") == "1", last("size: "))
key(e.KEY_DOWN); key(e.KEY_DOWN); check("and around at the end", last("size: ") == "0", last("size: "))
key(e.KEY_TAB); key(e.KEY_SPACE); check("Space opens the pop-up", popups() == 1); shot("3-popup-keys")
type_text("bl"); key(e.KEY_ENTER); check("typing finds a choice", popups() == 0 and last("colour: ") == "2", last("colour: "))
key(e.KEY_TAB); key(e.KEY_SPACE); check("the switch", last("switch: ") == "true", last("switch: "))
key(e.KEY_TAB); key(e.KEY_HOME); key(e.KEY_RIGHT); check("the slider", last("slider: ") == "0.05", last("slider: ")); shot("4-focus")
key(e.KEY_TAB); key(e.KEY_LEFT); check("the steps, skipping what is not available", last("steps: ") == "3", last("steps: "))
key(e.KEY_TAB); key(e.KEY_RIGHT); check("around to the tabs", last("tab: ") == "1", last("tab: ")); time.sleep(0.4); shot("5-buttons")

# --- Buttons and alerts
key(e.KEY_TAB); key(e.KEY_SPACE); time.sleep(0.6); check("an alert as a sheet", len(windows()) == 2, windows()); shot("6-alert")
key(e.KEY_ENTER); check("Return presses the default button", last("alert: ") == "save", last("alert: ")); time.sleep(0.5)
key(e.KEY_SPACE); time.sleep(0.6); key(e.KEY_ESC); check("Escape cancels", last("alert: ") == "cancel", last("alert: ")); time.sleep(0.5)
key(e.KEY_TAB); key(e.KEY_SPACE); time.sleep(0.6); shot("7-warning")
x, y, w, h = windows()[-1][:4]; drag((x + w // 2, y + 80), (x + w // 2 - 120, y + 120), 0.4); check("an alert can be dragged by its background", near(windows()[-1][:2], (x - 120, y + 40)), windows()); before = last("alert: "); n = len(log()); key(e.KEY_ENTER)
check("Return does not destroy anything", not any("empty" in l for l in log()[n:]), log()[n:])
if len(windows()) > 1: key(e.KEY_ESC)
time.sleep(0.5); check("closed again", len(windows()) == 1, windows())

# --- Menus
key(e.KEY_TAB); key(e.KEY_SPACE); check("a menu below a button", popups() == 1)
key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_DOWN); key(e.KEY_RIGHT); check("Right opens the submenu", popups() == 2, popups()); shot("8-submenu")
key(e.KEY_LEFT); check("Left closes it", popups() == 1, popups())
key(e.KEY_RIGHT); key(e.KEY_UP); key(e.KEY_RIGHT); check("three levels", popups() == 3, popups()); key(e.KEY_END); time.sleep(0.8); shot("9-long-menu")
key(e.KEY_ENTER); check("the last of a menu longer than the screen", popups() == 0 and last("menu: ") == "app 60", last("menu: "))
key(CMD, e.KEY_N); check("a shortcut of the main menu", last("menu: ") == "new", last("menu: "))
stats("controls")
finish()
