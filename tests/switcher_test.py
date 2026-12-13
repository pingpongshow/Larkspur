#!/usr/bin/env python3
"""Command-Tab and Command-`. Needs SHELL_BAR=1; the app is the Gallery's page "menus"."""
import os, signal, subprocess
from dock_rig import *

def row(): s = mdbg.send("switcher").strip().splitlines(); return None if s == ["closed"] else (s[0].split("|"), s[1])
def front(): return dict(l.split("=", 1) for l in mdbg.send("shell").splitlines())["front"]
def hidden(): return dict(l.split("=", 1) for l in mdbg.send("shell").splitlines())["hidden"]
def hold(k, down): keyboard.write(e.EV_KEY, k, int(down)); keyboard.syn(); time.sleep(0.03)
def switch(*keys, option=False):
    """Presses the keys while Command is held."""
    hold(CMD, True)
    for k in keys: key(*k) if isinstance(k, tuple) else key(k); time.sleep(0.03)
    if option: hold(ALT, True)
    hold(CMD, False)
    if option: hold(ALT, False)
    settle()
def start(*command):
    env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
    p = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); atexit.register(p.kill); return p
def focus(): return dict(l.split("=", 1) for l in mdbg.send("focus").splitlines() if "=" in l)
TAB, GRAVE = e.KEY_TAB, e.KEY_GRAVE

# Files stands in the row too while it serves other apps, as it may start at any time.
def service(*words): subprocess.run(["systemctl", "--user", *words, "larkspur-files.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
service("mask", "--runtime", "--now"); atexit.register(service, "unmask", "--runtime")

check("the app is in front", wait(lambda: front() == "Gallery", 8), front())
hold(CMD, True); key(TAB); check("a single app is chosen itself", row() == (["Gallery"], "Gallery"), row()); hold(CMD, False); check("and stays", row() is None and front() == "Gallery", front())
one = start("foot", "-T", "One"); wait(lambda: front() == "foot", 8)
two = start("foot", "-T", "Two"); wait(lambda: sum(w[5] == "foot" for w in windows()) == 2, 8)
start("gnome-text-editor", "--standalone"); wait(lambda: "TextEditor" in front(), 15); settle(); EDITOR = front()

# --- The order, and a quick tap
hold(CMD, True); key(TAB)
check("the last app used comes first, each app once", row() == ([EDITOR, "foot", "Gallery"], "foot"), row())
check("a quick tap shows nothing", len([1 for n in everything(shell()) if n.get_name() == "Apps"]) == 0)
hold(CMD, False); settle(); check("it goes to the app before", front() == "foot" and windows()[-1][5] == "foot", (front(), windows()))
check("all windows of the app come along", [w[5] for w in windows()[-2:]] == ["foot", "foot"], windows())
switch(TAB); check("and back again", front() == EDITOR, front())
switch(TAB, TAB); check("two steps", front() == "Gallery", front())
hold(CMD, True); key(TAB); check("the order follows", row()[0] == ["Gallery", EDITOR, "foot"], row()); key(e.KEY_ESC)
check("Escape cancels", row() is None, row()); hold(CMD, False); check("and nothing changed", front() == "Gallery", front())

# --- Keys while it is open
hold(CMD, True); key(TAB); time.sleep(0.5); shot("01-row")
check("the row shows itself", wait(lambda: any(n.get_name() == "Apps" for n in everything(shell()))))
key(SHIFT, TAB); check("Shift goes back", row()[1] == "Gallery", row())
key(SHIFT, TAB); check("around the end", row()[1] == "foot", row())
key(TAB); check("and around again", row()[1] == "Gallery", row())
key(e.KEY_RIGHT); key(e.KEY_RIGHT); key(e.KEY_LEFT); check("arrows", row()[1] == EDITOR, row())
key(e.KEY_END); ok = row()[1] == "foot"; key(e.KEY_HOME); check("End and Home", ok and row()[1] == "Gallery", row())
key(TAB, hold=1.1); check("a held key goes on and stops at the end", row()[1] == "foot", row())
key(GRAVE); check("` goes back", row()[1] == EDITOR, row())
before = len(log()); type_text("ax"); check("letters do not reach the app", row() is not None and front() == "Gallery", row())
key(e.KEY_H); check("H hides the chosen app", wait(lambda: EDITOR in hidden()) and row()[1] == EDITOR, (hidden(), row()))
key(e.KEY_H); check("and shows it", wait(lambda: not hidden()), hidden()); check("which stays behind", front() == "Gallery" and windows()[-1][5] == "Gallery", windows())
key(e.KEY_H); hold(CMD, False); check("a hidden app appears when it is chosen", wait(lambda: front() == EDITOR and not hidden()), (front(), hidden()))

# --- The mouse
hold(CMD, True); move(WIDTH / 2 - 128, HEIGHT / 2); key(TAB); time.sleep(0.45)
check("a mouse at rest chooses nothing", row()[1] == "Gallery", row())
move(WIDTH / 2 + 120, HEIGHT / 2); move(WIDTH / 2 + 128, HEIGHT / 2 - 10); ok = wait(lambda: row()[1] == "foot", 2); check("one that moves does", ok, row()); shot("02-mouse")
press(True); press(False); check("a click goes there", wait(lambda: row() is None and front() == "foot", 2), (row(), front())); hold(CMD, False)

# --- Windows in the Dock
switch(TAB, TAB); check("the app with one window", front() == "Gallery", front()); key(CMD, e.KEY_M); settle()
switch(TAB); switch(TAB); check("a minimized window stays in the Dock", front() == "Gallery" and any(w[4] == "minimized" for w in windows()), (front(), windows()))
switch(TAB); switch(TAB, option=True); check("with Option it comes back", front() == "Gallery" and windows()[-1][5] == "Gallery" and windows()[-1][4] == "normal", (front(), windows()))

# --- Windows of one app
switch(TAB); switch(TAB, TAB) if front() != "foot" else None
check("the terminal is in front", front() == "foot", front()); first = focus()["key"]
key(CMD, GRAVE); settle(); second = focus()["key"]; check("the next window, also of another process", {first, second} == {"One", "Two"}, (first, second))
key(CMD, GRAVE); settle(); check("and around", focus()["key"] == first, focus())
key(CMD, SHIFT, GRAVE); settle(); check("and backwards", focus()["key"] == second, focus())
hold(CMD, True); key(TAB); ok = row()[0][0] == "foot" and row()[0].count("foot") == 1; key(e.KEY_ESC); hold(CMD, False); check("still one app", ok)
key(CMD, e.KEY_H); settle(); check("hiding takes both windows", "foot" not in apps() and front() != "foot", (apps(), front()))

# --- Quitting, and apps that come and go meanwhile
hold(CMD, True); key(TAB); time.sleep(0.3)
for _ in range(3):
    if row()[1] != "foot": key(TAB)
key(e.KEY_Q); check("Q quits the chosen app", wait(lambda: one.poll() is not None and two.poll() is not None), row())
check("the row goes on without it", wait(lambda: row() and "foot" not in row()[0]), row())
three = start("foot"); check("an app that starts is added", wait(lambda: row() and row()[0][-1] == "foot", 8), row()); shot("03-changed")
key(e.KEY_ESC); hold(CMD, False); three.kill(); settle()

# --- With an open menu, and with the Dock
click(133, 12); ok = wait(lambda: len(popups()) == 1); was = front(); switch(TAB); check("an open menu closes", ok and wait(lambda: not popups()) and front() != was, (popups(), front()))
key(CTRL, e.KEY_F3); time.sleep(0.3); was = front(); switch(TAB); check("from the Dock", front() != was, front())
key(CMD, e.KEY_A) ; check("and the keyboard is where it belongs", focus()["key"] not in ("none", ""), focus())

# --- What a screen reader says
heard = []
listener = Atspi.EventListener.new(lambda event: heard.append(str(event.any_data)))
listener.register("object:announcement"); pump(0.3)
hold(CMD, True); key(TAB); wait(lambda: heard, 2); name = row()[1]; key(e.KEY_ESC); hold(CMD, False)
check("the chosen app is said aloud", any(name.split(".")[-1].lower()[:4] in h.lower().replace(" ", "") for h in heard), (heard, name))

# --- Without the shell
pid = int(subprocess.run(["pgrep", "-f", "release/larkspur-shel[l]"], capture_output=True, text=True).stdout.split()[0]); os.kill(pid, signal.SIGSTOP)
was = front(); switch(TAB); check("it works while the shell is stuck", front() != was, front()); os.kill(pid, signal.SIGCONT)
time.sleep(0.5); hold(CMD, True); key(TAB); time.sleep(0.4); ok = wait(lambda: any(n.get_name() == "Apps" for n in everything(shell()))); key(e.KEY_ESC); hold(CMD, False); check("which then goes on", ok)
finish()
