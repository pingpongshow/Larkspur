#!/usr/bin/env python3
"""The Files app. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
check("the window shows the folder", wait(lambda: window().get_name() == "Documents" and len(shown()) == 9), (titles(), shown())); settle(); shot("01-icons")
check("hidden files stay hidden", ".secret" not in shown())

# --- Selecting and moving around
click(*icon("Alpha.txt")); check("a click selects", wait(lambda: selected() == ["Alpha.txt"]), selected())
key(e.KEY_RIGHT); check("an arrow goes on", wait(lambda: selected() == ["archive.tar.gz"]), selected())
key(e.KEY_DOWN); check("and one row down", wait(lambda: selected() == ["Taxes"]), selected()); time.sleep(1.1)
type_text("bud"); check("typing finds a file", wait(lambda: selected() == ["Budget 2026.csv"]), selected())
key(CMD, e.KEY_A); check("all", wait(lambda: len(selected()) == 9), selected()); shot("02-all")
x, y, w, h = frame_at(); drag((x + w - 30, y + h - 80), spot(find("Link to Alpha.txt"), 0.6, 0.4), 0.5); check("a frame selects what it touches", wait(lambda: selected() == ["Link to Alpha.txt"]), selected())

# --- Names
click(*icon("Alpha.txt")); key(e.KEY_ENTER); time.sleep(0.2); shot("03-rename"); type_text("Omega"); key(e.KEY_ENTER)
check("a new name keeps the ending", wait(lambda: on_disk(DOCS + "/Omega.txt") and not on_disk(DOCS + "/Alpha.txt")), names_in(DOCS))
check("and stays selected", wait(lambda: selected() == ["Omega.txt"]), selected())
key(CMD, e.KEY_Z); check("undo", wait(lambda: on_disk(DOCS + "/Alpha.txt") and not on_disk(DOCS + "/Omega.txt")), names_in(DOCS))
key(CMD, SHIFT, e.KEY_Z); check("redo", wait(lambda: on_disk(DOCS + "/Omega.txt"))); key(CMD, e.KEY_Z); wait(lambda: "Alpha.txt" in shown())
click(*icon("Alpha.txt")); key(e.KEY_ENTER); time.sleep(0.2); type_text("nothing"); key(e.KEY_ESC); time.sleep(0.4); check("Escape keeps the old name", on_disk(DOCS + "/Alpha.txt") and "Alpha.txt" in shown())
key(e.KEY_ENTER); time.sleep(0.2); key(CMD, e.KEY_A); type_text("Link to Alpha.txt"); key(e.KEY_ENTER); check("a name that is taken is refused", wait(lambda: has("OK", "button"))); shot("04-taken"); key(e.KEY_ENTER); time.sleep(0.4)
check("with both files as they were", open(DOCS + "/Alpha.txt").read().startswith("The first") and open(DOCS + "/Notes.md").read().startswith("# Notes"))
key(CMD, SHIFT, e.KEY_N); check("a new folder", wait(lambda: on_disk(DOCS + "/untitled folder"))); time.sleep(0.5); type_text("Plans"); key(e.KEY_ENTER); check("named at once", wait(lambda: on_disk(DOCS + "/Plans")), names_in(DOCS))

# --- Copies and the trash
click(*icon("Alpha.txt")); key(CMD, e.KEY_D); check("duplicate", wait(lambda: on_disk(DOCS + "/Alpha copy.txt")), names_in(DOCS)); wait(lambda: selected() == ["Alpha copy.txt"])
check("which is selected then", selected() == ["Alpha copy.txt"], selected())
key(CMD, e.KEY_BACKSPACE); check("to the trash", wait(lambda: not on_disk(DOCS + "/Alpha copy.txt")))
check("which keeps it", names_in(TRASH + "/files") == ["Alpha copy.txt"]); key(CMD, e.KEY_Z); check("and gives it back", wait(lambda: on_disk(DOCS + "/Alpha copy.txt")))
wait(lambda: "Alpha copy.txt" in shown()); click(*icon("Alpha copy.txt")); key(CMD, e.KEY_C); click(*icon("Plans"), 2); check("a double click opens a folder", wait(lambda: window().get_name() == "Plans"), titles())
key(CMD, e.KEY_V); check("paste", wait(lambda: on_disk(DOCS + "/Plans/Alpha copy.txt")))
key(CMD, e.KEY_V); check("a second time it asks", wait(lambda: has("Keep Both", "button"))); shot("05-conflict"); press_button("Keep Both"); check("keep both", wait(lambda: names_in(DOCS + "/Plans") == ["Alpha copy 2.txt", "Alpha copy.txt"]), names_in(DOCS + "/Plans"))
key(CMD, e.KEY_UP); check("up again", wait(lambda: window().get_name() == "Documents" and selected() == ["Plans"]), (titles(), selected()))
key(CMD, e.KEY_LEFTBRACE); check("back", wait(lambda: window().get_name() == "Plans")); key(CMD, e.KEY_RIGHTBRACE); check("forward", wait(lambda: window().get_name() == "Documents"))

# --- Dragging
wait(lambda: "Alpha copy.txt" in shown()); carry(icon("Alpha copy.txt"), icon("Taxes")); check("dragging into a folder moves", wait(lambda: on_disk(DOCS + "/Taxes/Alpha copy.txt") and not on_disk(DOCS + "/Alpha copy.txt")), names_in(DOCS))
carry(icon("Alpha.txt"), icon("Taxes"), ALT); check("with Option it copies", wait(lambda: on_disk(DOCS + "/Taxes/Alpha.txt")) and on_disk(DOCS + "/Alpha.txt"), names_in(DOCS + "/Taxes"))
carry(icon("script.py"), place("Pictures")); check("to a place in the sidebar", wait(lambda: on_disk(HOME + "/Pictures/script.py")), names_in(HOME + "/Pictures"))
drag(icon("Notes.md"), icon("Letters"), 0.5, release=False); shot("06-dragging"); check("a folder springs open", wait(lambda: window().get_name() == "Letters", 4), titles()); pump(0.5)
shot("07-sprung"); move(*spot(find("Old"), 0.5, 0.3)); time.sleep(0.2); check("and the next one", wait(lambda: window().get_name() == "Old", 4), titles()); pump(0.4); x, y, w, h = frame_at(); move(x + w / 2 + 60, y + h / 2); time.sleep(0.2); press(False)
check("a drop there", wait(lambda: on_disk(DOCS + "/Letters/Old/Notes.md")), names_in(DOCS)); check("after which the window goes back", wait(lambda: window().get_name() == "Documents", 4), titles())
check("the tags went with it", os.getxattr(DOCS + "/Letters/Old/Notes.md", "user.xdg.tags") == b"Red,Blue")
key(CMD, e.KEY_Z); check("and back", wait(lambda: on_disk(DOCS + "/Notes.md")))
wait(lambda: "Notes.md" in shown()); drag(icon("Notes.md"), icon("Letters"), 0.4, release=False); time.sleep(0.2); key(e.KEY_ESC); time.sleep(0.2); press(False); time.sleep(0.4); check("Escape calls a drag off", on_disk(DOCS + "/Notes.md"))

# --- The list
key(CMD, e.KEY_2); wait(lambda: has("Kind", "column header") or has("Kind", "table column header")); settle(); shot("08-list")
n = shown(); check("sorted by name, as people count", n == sorted(n, key=str.lower), n)
find_header = steady(lambda name: next(x for x in everything(window()) if x.get_name() == name and "header" in role(x)))
click(*spot(find_header("Size"))); check("by size, the largest first", wait(lambda: shown()[0] == "archive.tar.gz"), shown()); click(*spot(find_header("Name"))); wait(lambda: shown()[0].startswith("A file"))
click(*spot(find("Letters"), 0.3)); key(e.KEY_RIGHT); check("a folder unfolds", wait(lambda: "To Anna.txt" in shown()), shown()); shot("09-unfolded")
key(ALT, e.KEY_RIGHT); check("with all in it", wait(lambda: "1999.txt" in shown()), shown()); key(e.KEY_LEFT); check("and folds", wait(lambda: "To Anna.txt" not in shown()), shown())
click(*spot(find("Alpha.txt"), 0.2)); keyboard.write(e.EV_KEY, SHIFT, 1); keyboard.syn(); click(*spot(find("Letters"), 0.2)); keyboard.write(e.EV_KEY, SHIFT, 0); keyboard.syn(); check("a range", wait(lambda: len(selected()) == 4), selected()); shot("10-range")

# --- Columns
click(*spot(find("Letters"), 0.2)); key(CMD, e.KEY_3); check("columns", wait(lambda: len(lists()) >= 2), len(lists())); key(e.KEY_RIGHT); check("the next column", wait(lambda: "Old" in shown() or "1999.txt" in shown()), shown()); time.sleep(0.5); shot("11-columns")
click(*place("Documents")); wait(lambda: "Alpha.txt" in shown()); click(*spot(find("Alpha.txt"), 0.3)); check("facts about a file", wait(lambda: any("Modified:" in (n.get_name() or "") for n in everything(window())))); time.sleep(0.4); shot("12-preview")

# --- Other places
key(CMD, e.KEY_1); click(*place("Pictures")); wait(lambda: window().get_name() == "Pictures"); time.sleep(1.5); shot("13-pictures")
click(*icon("Colour 1.png")); key(e.KEY_SPACE); check("Quick Preview", wait(lambda: len(titles()) == 2), titles()); time.sleep(0.8); shot("14-quickpreview"); key(e.KEY_RIGHT); check("follows the selection", wait(lambda: "Colour 2.png" in titles()), titles()); key(e.KEY_SPACE); check("and closes", wait(lambda: len(titles()) == 1), titles())
click(*place("Trash")); wait(lambda: window().get_name() == "Trash"); click(*place("Documents")); wait(lambda: "Alpha.txt" in shown())
right_click(icon("Alpha.txt")); shot("15-menu"); pick("Tags", "Green"); check("a tag", wait(lambda: os.getxattr(DOCS + "/Alpha.txt", "user.xdg.tags") == b"Green")); time.sleep(0.4); shot("16-tag")
click(*place("Green")); check("all files with it", wait(lambda: shown() == ["Alpha.txt"], 8), shown())
r = call("ShowItems", f"['file://{HOME}/Downloads/Item%2077.txt']", ""); check("other apps can show a file", r.returncode == 0 and wait(lambda: "Downloads" in titles()), (r.stderr, titles())); check("selected", wait(lambda: "Item 77.txt" in selected()), selected()); settle(); shot("17-shown")
click(*icon("Item 77.txt")); key(CMD, e.KEY_I); check("Get Info", wait(lambda: "Item 77.txt Info" in titles()), titles()); time.sleep(0.5); shot("18-info"); key(CMD, e.KEY_W); wait(lambda: "Item 77.txt Info" not in titles())
key(CMD, e.KEY_BACKSPACE); wait(lambda: not on_disk(HOME + "/Downloads/Item 77.txt")); click(*place("Trash")); check("the trash shows it", wait(lambda: "Item 77.txt" in shown()), shown()); right_click(icon("Item 77.txt")); pick("Put Back"); check("put back", wait(lambda: on_disk(HOME + "/Downloads/Item 77.txt")))

# --- Archives and colours
click(*place("Documents")); wait(lambda: "Alpha.txt" in shown()); settle(); right_click(icon("Letters")); pick("Compress “Letters”"); check("a folder is compressed", wait(lambda: on_disk(DOCS + "/Letters.zip"), 8), names_in(DOCS))
import zipfile; names = zipfile.ZipFile(DOCS + "/Letters.zip").namelist(); check("with all in it, and by its own name", "Letters/Old/1999.txt" in names and all(n.startswith("Letters/") for n in names), names)
wait(lambda: selected() == ["Letters.zip"]); key(CMD, e.KEY_O); check("a double click unpacks it beside it", wait(lambda: on_disk(DOCS + "/Letters 2/Old/1999.txt") or on_disk(DOCS + "/Letters copy/Old/1999.txt"), 8), names_in(DOCS)); check("nothing is left behind", not any(n.startswith(".larkspur-") for n in os.listdir(DOCS)), os.listdir(DOCS))
with zipfile.ZipFile(DOCS + "/Two.zip", "w") as z: z.writestr("one.txt", "1"); z.writestr("two.txt", "2"); z.writestr("../../escaped.txt", "no")
wait(lambda: "Two.zip" in shown()); click(*icon("Two.zip")); key(CMD, e.KEY_O); time.sleep(1.5); check("one that wants out of its folder cannot", not on_disk(HOME + "/escaped.txt") and not on_disk("/tmp/escaped.txt"), names_in(DOCS))
if has("OK", "button"): shot("19-refused"); key(e.KEY_ENTER); time.sleep(0.3)
with zipfile.ZipFile(DOCS + "/Pair.zip", "w") as z: z.writestr("one.txt", "1"); z.writestr("two.txt", "2")
wait(lambda: "Pair.zip" in shown()); click(*icon("Pair.zip")); key(CMD, e.KEY_O); check("several files come in a folder", wait(lambda: on_disk(DOCS + "/Pair/two.txt"), 8), names_in(DOCS)); settle()
# With a password: asked twice, encrypted, and asked again to open it.
right_click(icon("Alpha.txt")); pick("Compress with Password…"); check("a password is asked for", wait(lambda: has("Password Again", "password text") or has("Compress", "button")), texts()[-8:])
settle(); time.sleep(0.4); type_text("tulip-desk-9"); key(e.KEY_TAB); type_text("tulip-desk-9"); shot("20a-password"); key(e.KEY_ENTER)
check("it is made", wait(lambda: on_disk(DOCS + "/Alpha.txt.zip"), 8), names_in(DOCS))
info = zipfile.ZipFile(DOCS + "/Alpha.txt.zip").infolist(); check("and encrypted", info and all(i.flag_bits & 1 for i in info), [(i.filename, i.flag_bits) for i in info])
check("the password is nowhere among the words of a program", "tulip-desk-9" not in subprocess.run(["ps", "-eo", "args"], capture_output=True, text=True).stdout)
wait(lambda: "Alpha.txt.zip" in shown()); settle(); click(*icon("Alpha.txt.zip")); key(CMD, e.KEY_O)
check("opening asks for it", wait(lambda: any("protected with a password" in t for t in texts()), 8), texts()[-8:]); settle(); time.sleep(0.3); shot("20b-asks")
type_text("wrong"); key(e.KEY_ENTER); check("a wrong one is told", wait(lambda: any("not right" in t for t in texts()), 8), texts()[-8:])
settle(); type_text("tulip-desk-9"); key(e.KEY_ENTER); check("the right one opens it", wait(lambda: on_disk(DOCS + "/Alpha 2.txt") or on_disk(DOCS + "/Alpha.txt 2") or on_disk(DOCS + "/Alpha copy.txt"), 8), names_in(DOCS))
check("as it was", any(open(DOCS + "/" + n, "rb").read() == open(DOCS + "/Alpha.txt", "rb").read() for n in os.listdir(DOCS) if n.startswith("Alpha") and n not in ("Alpha.txt", "Alpha.txt.zip")))
check("nothing is left behind", not any(n.startswith(".larkspur-") for n in os.listdir(DOCS)), os.listdir(DOCS)); settle()
right_click(icon("Alpha.txt")); settle(); shot("20-dots"); dot = next(n for n in everything(files()) if n.get_name() == "Purple" and "menu" in n.get_role_name()); dot.do_action(0); check("a colour from the row", wait(lambda: b"Purple" in os.getxattr(DOCS + "/Alpha.txt", "user.xdg.tags")))
check("it still runs", "crashed" not in open(LOG).read())
finish()
