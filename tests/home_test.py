#!/usr/bin/env python3
"""What Home took from today's Finder: tabs, the gallery, the preview beside
the files, folders with a colour, a symbol or an emoji, and folders in the
colour of their tag. Expects SHELL_BAR=1 FILES=1."""
import json
from files_rig import *
LOOK = "user.larkspur.folder"
def look(path):
    try: return json.loads(os.getxattr(path, LOOK))
    except OSError: return None
def bar_items():
    bar = next((w for w in children(shell()) if w.get_name() == "Menu Bar"), None)
    return [n for n in everything(bar) if n.get_role_name() == "menu item" and n.get_name()] if bar else []
def from_bar(menu, title):
    wait(lambda: any(n.get_name() == menu for n in bar_items()))
    next(n for n in bar_items() if n.get_name() == menu).get_action_iface().do_action(0); wait(menus); choose(title); pump(0.3)
@steady
def tabs(): return [n.get_name() for n in everything(window()) if role(n) == "page tab"]
@steady
def tab_bar_shown(): return any(role(n) == "page tab list" and n.get_state_set().contains(Atspi.StateType.SHOWING) for n in everything(window()))

check("the window shows the folder", wait(lambda: window().get_name() == "Documents" and len(shown()) == 9), (titles(), shown())); settle(); shot("01-look")

# --- Tabs
key(CMD, e.KEY_T); check("⌘T opens a tab", wait(lambda: len(tabs()) == 2), tabs())
check("which shows the same folder", wait(lambda: tabs() == ["Documents", "Documents"]), tabs())
key(CMD, SHIFT, e.KEY_H); check("going elsewhere changes only this tab", wait(lambda: sorted(tabs()) == ["Documents", "files-home"]), tabs()); settle(); shot("02-tabs")
key(CTRL, SHIFT, e.KEY_TAB); check("⌃⇧Tab shows the one before", wait(lambda: window().get_name() == "Documents"), titles())
key(CMD, e.KEY_LEFTBRACE); check("and it has a history of its own", window().get_name() == "Documents")
key(CTRL, e.KEY_TAB); check("⌃Tab the next", wait(lambda: window().get_name() == "files-home"), titles())
key(CMD, e.KEY_LEFTBRACE); check("whose history goes back", wait(lambda: window().get_name() == "Documents"), titles()); key(CMD, e.KEY_RIGHTBRACE); wait(lambda: window().get_name() == "files-home")
key(CMD, e.KEY_W); check("⌘W closes the tab, not the window", wait(lambda: len(tabs()) == 0 and titles() == ["Documents"]), (tabs(), titles()))
check("and without a second tab the bar goes away", wait(lambda: not tab_bar_shown()))
wait(lambda: "Taxes" in shown()); click(*icon("Taxes")); key(CTRL, CMD, e.KEY_O); check("Open in New Tab", wait(lambda: sorted(tabs()) == ["Documents", "Taxes"] and window().get_name() == "Taxes"), tabs())
key(CMD, e.KEY_N); check("a new window", wait(lambda: len(titles()) == 2), titles())
from_bar("Window", "Merge All Windows"); check("Merge All Windows puts them in one", wait(lambda: len(titles()) == 1 and len(tabs()) == 3), (titles(), tabs())); settle(); shot("03-merged")
from_bar("Window", "Move Tab to New Window"); check("and a tab can go out again", wait(lambda: len(titles()) == 2), titles())
key(CMD, e.KEY_W); wait(lambda: len(titles()) == 1); key(CMD, e.KEY_W); check("one tab is left", wait(lambda: len(tabs()) == 0 and len(titles()) == 1), (titles(), tabs()))
if window().get_name() == "Taxes": key(CMD, e.KEY_UP)
key(CMD, SHIFT, e.KEY_T); check("the tab bar can stay", wait(tab_bar_shown)); settle(); shot("04-one-tab")
key(CMD, SHIFT, e.KEY_T); check("and go again", wait(lambda: not tab_bar_shown()))
check("only Documents is left", wait(lambda: window().get_name() == "Documents"), titles())

# --- The gallery
key(CMD, e.KEY_4); check("⌘4 shows the gallery", wait(lambda: len(shown()) == 9 and len(lists()) == 1), shown())
check("with the first file large", wait(lambda: len(selected()) == 1 and has(selected()[0], "label")), (selected(), texts()[:12])); settle(); shot("05-gallery")
key(e.KEY_RIGHT); check("an arrow goes on in the strip", wait(lambda: selected() and has(selected()[0], "label")), selected())
click(*icon("Notes.md")); check("a click chooses", wait(lambda: selected() == ["Notes.md"] and has("Notes.md", "label")), selected()); settle(); shot("06-gallery-text")
key(CMD, e.KEY_1); check("⌘1 back to icons", wait(lambda: len(shown()) == 9))

# --- The preview beside the files
key(CMD, SHIFT, e.KEY_P); check("⇧⌘P shows the preview", wait(lambda: has("Information", "label")), texts()[:20])
click(*icon("Alpha.txt")); check("of the file chosen", wait(lambda: has("Alpha.txt", "label") and has("Modified", "label")), texts()[:30]); settle(); shot("07-preview")
click(*icon("Taxes")); check("a folder's size is worked out", wait(lambda: has("Size", "label") and not has("Calculating size…", "label"), 6), texts()[:30])
key(CMD, e.KEY_A); check("several are counted, with their size", wait(lambda: has("9 Items", "label") and has("Size", "label")), texts()[:30])
key(CMD, SHIFT, e.KEY_P); check("and it goes away", wait(lambda: not has("Information", "label")))

# --- Customize Folder
wait(lambda: "Taxes" in shown()); click(*icon("Taxes")); wait(lambda: selected() == ["Taxes"]); right_click(icon("Taxes")); pick("Customize Folder…")
check("Customize Folder opens", wait(lambda: has("No Color")), texts()[:30]); settle(); shot("08-customize")
press_button("Green"); check("a colour is kept with the folder", wait(lambda: (look(DOCS + "/Taxes") or {}).get("color") == "Green"), look(DOCS + "/Taxes"))
press_button("Camera"); check("and a symbol", wait(lambda: (look(DOCS + "/Taxes") or {}).get("symbol") == "camera"), look(DOCS + "/Taxes")); settle(); shot("09-symbol")
node("Emoji").do_action(0); pump(0.3); check("the emoji to choose from", wait(lambda: has("🎵", "button")), texts()[:40])
press_button("🎵"); check("an emoji takes the symbol's place", wait(lambda: look(DOCS + "/Taxes") == {"color": "Green", "emoji": "🎵"}), look(DOCS + "/Taxes")); settle(); shot("10-emoji")
key(e.KEY_ESC); check("Escape closes it", wait(lambda: not has("No Color")))
time.sleep(0.5); settle(); shot("11-dressed")
subprocess.run(["cp", "-a", DOCS + "/Taxes", HOME + "/Taxes copy"]); check("the look goes along with a copy", look(HOME + "/Taxes copy") == {"color": "Green", "emoji": "🎵"}, look(HOME + "/Taxes copy"))
right_click(icon("Taxes")); pick("Customize Folder…"); wait(lambda: has("Reset", "button")); press_button("Reset")
check("Reset takes it away", wait(lambda: look(DOCS + "/Taxes") is None), look(DOCS + "/Taxes")); key(e.KEY_ESC)

# --- A folder in the colour of its tag
right_click(icon("Taxes")); pick("Tags", "Orange"); check("a tag", wait(lambda: b"Orange" in os.getxattr(DOCS + "/Taxes", "user.xdg.tags")))
time.sleep(0.6); settle(); shot("12-tag-color")
from_bar("View", "as List"); wait(lambda: "Taxes" in shown()); settle(); shot("13-list")
key(CMD, e.KEY_1)
check("it still runs", "crashed" not in open(LOG).read())
finish()
