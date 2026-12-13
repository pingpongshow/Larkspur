#!/usr/bin/env python3
"""Apps that ask for files get a dialog of Files. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
import atexit
wait(lambda: len(shown()) == 9); settle()
key(CMD, e.KEY_W); wait(lambda: not titles())
OUT = "/tmp/asking.log"
def start(kind):
    env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "XDG_CURRENT_DESKTOP": "Larkspur", "GDK_BACKEND": "wayland", "GDK_DEBUG": "portals", "GTK_USE_PORTAL": "1", "QT_QPA_PLATFORM": "wayland", "QT_QPA_PLATFORMTHEME": "xdgdesktopportal", "QT_LINUX_ACCESSIBILITY_ALWAYS_ON": "0"}
    p = subprocess.Popen(["python3", os.path.expanduser("~/larkspur/tests/apps/file_dialogs.py"), kind], env=env, stdout=open(OUT, "w"), stderr=open(OUT + ".err", "w")); atexit.register(p.kill)
    check(f"{kind} starts", wait(lambda: len(windows()) == 1, 15), windows()); settle(); pump(0.8); return p
def answers(): return open(OUT).read().split("\n")[:-1]
def last(): return (answers() or [""])[-1]
def enabled(name):
    n = node(name, "button"); n.clear_cache_single(); return n.get_state_set().contains(Atspi.StateType.ENABLED)
enabled = steady(enabled)
def field():
    n = node("Name", "text") if has("Name", "text") else node("Name", "entry"); n.clear_cache_single(); t = n.get_text_iface(); return Atspi.Text.get_text(t, 0, Atspi.Text.get_character_count(t))
field = steady(field)
def opens(title):
    if not wait(lambda: titles() == [title], 10): return False
    settle(); pump(0.3); return True
def ask(k):
    """Once the last dialog has gone and the app has the keyboard again."""
    wait(lambda: not titles() and len(windows()) == 1); settle(); pump(0.4); key(CMD, k)
def front(): return next((l for l in mdbg.send("shell").splitlines() if l.startswith("front=")), "")
first = True
for kind in ("gtk4", "gtk3", "qt"):
    app = start(kind); accept = "Open" if kind == "qt" else "Pick"; parent = windows()[0]
    # --- Opening
    ask(e.KEY_O); check(f"{kind}: the dialog of Files", opens("Pick open"), (titles(), open(OUT + ".err").read()[-500:]))
    if not titles(): app.kill(); wait(lambda: not windows()); continue
    key(CMD, SHIFT, e.KEY_O); wait(lambda: len(shown()) == 9); check(f"{kind}: the menu bar is still of the app", front() not in ("", "front=Files", "front=none"), front()); w = windows()[-1]; shot(f"{kind}-open")
    check(f"{kind}: in the middle of its window, in front", abs(w[0] + w[2] / 2 - parent[0] - parent[2] / 2) < 3 or w[0] <= 4 or w[0] + w[2] > WIDTH - 5, (w, parent))
    check(f"{kind}: nothing to open yet", not enabled(accept))
    click(*icon("archive.tar.gz")); pump(0.3); check(f"{kind}: files of another kind stay out", selected() == [] and not enabled(accept), selected())
    click(*icon("Alpha.txt")); keyboard.write(e.EV_KEY, e.KEY_LEFTMETA, 1); keyboard.syn(); time.sleep(0.05); click(*icon("A file with a very long name that does not fit anywhere at all.txt")); keyboard.write(e.EV_KEY, e.KEY_LEFTMETA, 0); keyboard.syn()
    check(f"{kind}: two files", wait(lambda: len(selected()) == 2), selected()); wait(lambda: enabled(accept)); shot(f"{kind}-two"); key(e.KEY_ENTER)
    check(f"{kind}: Return opens them", wait(lambda: "Alpha.txt" in last() and "very long" in last()), answers()); check(f"{kind}: the dialog is gone", wait(lambda: titles() == []), titles()); check(f"{kind}: back in the app", wait(lambda: len(windows()) == 1), windows())
    # --- Kinds of files, folders
    if first:
        ask(e.KEY_O); opens("Pick open"); wait(lambda: len(shown()) == 9)
        node("Kinds of files").do_action(0); pick("All files"); click(*icon("archive.tar.gz")); check("all files can be chosen", wait(lambda: selected() == ["archive.tar.gz"]), selected()); wait(lambda: enabled(accept))
        click(*icon("Letters"), times=2); check("a folder opens in the dialog", wait(lambda: "To Anna.txt" in shown()), shown()); pump(0.6); click(*icon("To Anna.txt"), times=2); check("a double click chooses a file", wait(lambda: "To Anna.txt" in last()), answers()); wait(lambda: not titles())
        ask(e.KEY_O); opens("Pick open"); check("it starts where it was last", wait(lambda: "To Anna.txt" in shown()), shown()); key(CMD, SHIFT, e.KEY_O); check("keys for places work", wait(lambda: "Alpha.txt" in shown()), shown())
        key(e.KEY_ESC); check("Escape cancels", wait(lambda: last().startswith("cancelled")), answers()); wait(lambda: not titles())
        # --- A folder
        ask(e.KEY_D); check("asking for a folder", opens("Pick folder"), titles()); key(CMD, SHIFT, e.KEY_O); wait(lambda: "Letters" in shown()); pump(0.3); names = [n.get_name() for n in everything(window()) if role(n) in ("button", "push button")]; choose = next((n for n in ("Choose", "Select", "Open") if n in names), None); check("the folder itself can be chosen", choose and enabled(choose), names); click(*icon("Alpha.txt")); pump(0.2); check("but no file", selected() == [], selected()); click(*icon("Taxes")); wait(lambda: selected() == ["Taxes"]); shot("folder")
        press_button(choose); check("chosen", wait(lambda: "Documents/Taxes" in last()), answers()); wait(lambda: not titles())
    # --- Saving
    ask(e.KEY_S); check(f"{kind}: saving", opens("Pick save"), titles()); key(CMD, SHIFT, e.KEY_O); wait(lambda: len(shown()) >= 9); check(f"{kind}: with the name", wait(lambda: field() == "New.txt"), field()); shot(f"{kind}-save")
    type_text("mine"); check(f"{kind}: typing keeps the ending", wait(lambda: field() == "mine.txt"), field()); key(e.KEY_ENTER); check(f"{kind}: saved here", wait(lambda: DOCS + "/mine.txt" in last()), answers()); wait(lambda: not titles())
    if first:
        ask(e.KEY_S); opens("Pick save"); key(CMD, SHIFT, e.KEY_O); wait(lambda: len(shown()) >= 9); click(*icon("Alpha.txt")); check("a file lends its name", wait(lambda: field() == "Alpha.txt"), field()); press_button("Save")
        check("it asks before it replaces", wait(lambda: has("Replace", "button")), titles()); settle(); pump(0.3); shot("replace"); key(e.KEY_ESC); check("not replaced", wait(lambda: not has("Replace", "button")) and titles() == ["Pick save"], titles())
        pump(0.3); press_button("Save"); wait(lambda: has("Replace", "button")); settle(); node("Replace", "button").do_action(0); check("replaced", wait(lambda: "Alpha.txt" in last()), answers()); wait(lambda: not titles())
        ask(e.KEY_S); opens("Pick save"); key(CMD, SHIFT, e.KEY_O); wait(lambda: len(shown()) >= 9); press_button("New Folder"); pump(0.5); type_text("Fresh"); key(e.KEY_ENTER); check("a new folder", wait(lambda: on_disk(DOCS + "/Fresh")), names_in(DOCS)); pump(0.3); key(e.KEY_ESC); wait(lambda: not titles())
        # --- The app's own window waits, and takes the dialog with it
        ask(e.KEY_O); opens("Pick open"); p = windows()[0]; click(p[0] + 20, p[1] + p[3] - 12); pump(0.3); check("the app waits for the answer", steady(lambda: window().get_name())() == "Pick open" and len(windows()) == 2, windows())
        app.kill(); check("the dialog goes with the app", wait(lambda: titles() == [], 5), titles())
    app.kill(); wait(lambda: not windows()); first = False
check("it still runs", "crashed" not in open(LOG).read())
finish()
