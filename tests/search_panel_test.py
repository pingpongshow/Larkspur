#!/usr/bin/env python3
"""Command-Space. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
import settings_rig
search_service()
wait(lambda: len(shown()) == 9); settle()
shell = None
@steady
def panel():
    """The results with their descriptions, or None while it is closed."""
    for app in children(Atspi.get_desktop(0)):
        if app.get_name() == "larkspur-shell":
            for w in children(app):
                if w.get_name() == "Search": return w
@steady
def results():
    p = panel()
    return None if p is None else [(n.get_name(), n.get_state_set().contains(Atspi.StateType.SELECTED)) for n in everything(p) if role(n) == "list item"]
def names(): return [n for n, _ in results() or []]
def chosen(): return next((n for n, s in results() or [] if s), None)
def front(): return next((w[5] for w in reversed(windows()) if w[4] != "hidden"), None)
def toggle(): key(CMD, e.KEY_SPACE)
toggle(); check("Command-Space opens it", wait(lambda: panel() is not None)); settle(); shot("1-empty")
type_text("fi"); check("apps at once", wait(lambda: chosen() is not None and chosen().startswith("Fi")), results()); settle(); time.sleep(0.3); shot("2-fi")
key(e.KEY_ESC); check("Escape empties it", wait(lambda: results() == []), results()); key(e.KEY_ESC); check("and then closes it", wait(lambda: panel() is None))
toggle(); wait(panel); type_text("budget"); check("a file by its name", wait(lambda: chosen() == "Budget 2026.csv"), results()); settle(); shot("3-file")
key(CMD, e.KEY_A); type_text("letter"); check("folders too", wait(lambda: "Letters" in names()), names())
key(CMD, e.KEY_A); type_text("12*"[:2]); key(SHIFT, e.KEY_8); type_text("3"); check("a sum", wait(lambda: chosen() == "36"), results()); settle(); shot("4-sum"); key(e.KEY_ENTER); check("Return closes it", wait(lambda: panel() is None))
toggle(); wait(panel); key(CMD, e.KEY_V); check("and the result is on the clipboard", wait(lambda: any("36" in n for n in names())), names()); key(CMD, e.KEY_A)
type_text("budget"); wait(lambda: chosen() == "Budget 2026.csv"); key(CMD, e.KEY_ENTER); check("Command-Return shows it in Files", wait(lambda: panel() is None) and wait(lambda: selected() == ["Budget 2026.csv"]), selected())
toggle(); wait(panel); key(CMD, e.KEY_A); type_text("zeal"); check("what a word means", wait(lambda: "zeal — noun" in names()), names()); settle(); shot("4b-word")
for _ in range(names().index("zeal — noun") if "zeal — noun" in names() else 0): key(e.KEY_DOWN)
key(e.KEY_ENTER); check("Return opens the dictionary", wait(lambda: "Dictionary" in mdbg.send("windows"), 12), mdbg.send("windows")); settle(); shot("4c-dictionary"); key(CMD, e.KEY_W)
settings_rig.start_settings(); toggle(); wait(panel); type_text("wallpaper"); check("settings", wait(lambda: chosen() == "Wallpaper"), results()); settle(); shot("5-settings"); key(e.KEY_DOWN); check("arrows", wait(lambda: chosen() != "Wallpaper"), results()); key(e.KEY_UP); key(e.KEY_ENTER)
check("the window opens in front", wait(lambda: settings_rig.settings_window().get_name() == "Wallpaper", 5)); settle(); shot("6-wallpaper"); key(CMD, e.KEY_W)
toggle(); wait(panel); type_text("le"); wait(lambda: len(names()) > 1); settle(); shot("7-le"); click(60, 700); check("a click elsewhere closes it", wait(lambda: panel() is None))
toggle(); wait(panel); check("what was typed is still there", wait(lambda: names()), results()); toggle(); check("the same keys close it", wait(lambda: panel() is None))
key(CMD, e.KEY_SPACE, hold=0.005); type_text("gallery"); check("typing straight away loses nothing", wait(lambda: panel() and any(n.get_name() and "gallery" in n.get_name() for n in everything(panel()))), names()); key(e.KEY_ESC); key(e.KEY_ESC)
check("it still runs", "crashed" not in open(LOG).read())
finish()
