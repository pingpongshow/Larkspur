#!/usr/bin/env python3
"""Go to Folder in Files. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
wait(lambda: len(shown()) == 9); settle()
def field(): return next(n for n in everything(files()) if n.get_name() == "Folder Path")
def text(): return Atspi.Text.get_text(field(), 0, -1)
def is_open(): return "Go to Folder" in titles()
def rows(): return [n.get_name() for n in children(node("Folders"))]
def chosen(): return [n.get_name() for n in children(node("Folders")) if n.get_state_set().contains(Atspi.StateType.SELECTED)]
def go(): key(CMD, SHIFT, e.KEY_G); check("opens", wait(is_open), titles()); pump(0.4)
def parts(path): return ", ".join(p for p in path.split("/") if p)
def typed(s):
    for c in s:
        if c == "/": key(e.KEY_SLASH)
        elif c == "~": key(SHIFT, e.KEY_GRAVE)
        else: type_text(c)
home = os.path.dirname(DOCS); os.makedirs(home + "/Nested/Application Support/Larkspur", exist_ok=True); os.makedirs(home + "/Nested/Applications", exist_ok=True)

go(); check("starts with a path", text().startswith("~"), text()); check("which is in the list", wait(lambda: len(rows()) >= 1), rows()); shot("1-open")
typed("~/nest"); check("finds what begins so", wait(lambda: rows()[:1] == [parts(home + "/Nested")]), rows()); key(e.KEY_TAB); check("Tab writes it out", wait(lambda: text() == "~/Nested/"), text()); check("and shows what is inside", wait(lambda: len(rows()) == 3), rows()); shot("2-inside")
typed("app"); wait(lambda: len(rows()) == 2); key(e.KEY_TAB); check("Tab goes as far as is certain", wait(lambda: text() == "~/Nested/Application"), text()); key(e.KEY_DOWN); check("an arrow chooses", wait(lambda: chosen() and chosen()[0].endswith("Applications")), (chosen(), rows())); shot("3-chosen")
key(e.KEY_UP); key(e.KEY_ENTER); check("Return goes there", wait(lambda: window().get_name() == "Application Support"), titles()); check("the window has the keyboard", wait(lambda: not is_open())); settle()
key(CMD, e.KEY_A); wait(lambda: selected() == ["Larkspur"]); check("its files get the keys", selected() == ["Larkspur"], selected())
go(); check("remembers the last one", text() == "~/Nested/Application Support", text()); pump(0.4); shot("4-again")
key(e.KEY_BACKSPACE); check("empty, it shows where one was", wait(lambda: has("Recent Folders:")), rows()); shot("5-recent")
typed("~/nowhere"); check("says if there is nothing", wait(lambda: has("There is no such folder."))); key(e.KEY_ENTER); pump(0.4); check("and stays", is_open()); shot("6-nothing")
node("Clear").do_action(0); check("the cross empties it", wait(lambda: text() == ""), text()); node("Clear").do_action(0); check("and then closes it", wait(lambda: not is_open()), titles())
go(); typed(DOCS + "/Alpha.txt"); key(e.KEY_ENTER); check("a file", wait(lambda: window().get_name() == "Documents" and selected() == ["Alpha.txt"], 8), (titles(), selected()))
go(); key(e.KEY_ESC); check("Escape closes it", wait(lambda: not is_open()), titles())
check("it still runs", "crashed" not in open(LOG).read())
finish()
