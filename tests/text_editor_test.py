#!/usr/bin/env python3
"""Our Text Editor. Expects SHELL_BAR=1 EDITOR_HOME=1."""
import atexit, shutil
from dock_rig import *
HOME = "/tmp/editor-home"; DOCS = HOME + "/Documents"; EXE = os.path.expanduser("~/larkspur/apps/TextEditor/.build/release/TextEditor")
PLAIN.update({"/": e.KEY_SLASH, ";": e.KEY_SEMICOLON, "=": e.KEY_EQUAL, "[": e.KEY_LEFTBRACE, "]": e.KEY_RIGHTBRACE})
def steady(f):
    def out(*a, **k):
        end = time.time() + 5
        while True:
            try: return f(*a, **k)
            except (GLib.Error, StopIteration, IndexError, AttributeError):
                if time.time() > end: raise
                pump(0.05)
    return out
def apps(name): return [a for a in children(Atspi.get_desktop(0)) if a.get_name() == name]
def tops(): return [w for a in apps("TextEditor") + apps("Text Editor") for w in children(a)]
def role(n): return n.get_role_name()
def front(): return next(w for w in tops() if w.get_state_set().contains(Atspi.StateType.ACTIVE))
@steady
def title(): return front().get_name()
def titles(): return sorted(w.get_name() for w in tops())
def nodes(name=None, kinds=None, inside=None): return [n for w in ([inside] if inside else tops()) for n in everything(w) if (name is None or n.get_name() == name) and (kinds is None or role(n) in kinds)]
BUTTON = ("button", "push button"); has = steady(lambda *a: bool(nodes(*a)))
@steady
def area():
    n = next(n for n in everything(front()) if n.get_name() == "Text" and role(n) in ("text", "entry", "text area")); n.clear_cache_single(); return n
@steady
def text(): t = area().get_text_iface(); return Atspi.Text.get_text(t, 0, Atspi.Text.get_character_count(t))
def shows(want): return wait(lambda: text() == want) or print("      ", repr(text()[:200]))
@steady
def status(): return next(n.get_name() for n in everything(front()) if n.get_name().startswith("Line ") and "Column" in n.get_name())
def chosen(name): return next((n.get_name()[len(name) + 2:] for n in everything(front()) if n.get_name().startswith(name + ": ")), None)
def press_button(name): wait(lambda: nodes(name, BUTTON)) or print("no button", name); nodes(name, BUTTON)[-1].do_action(0); pump(0.35)
def menu_items(): return [c for m in nodes(None, ("menu",)) for c in children(m)]
def pick(*path):
    for name in path:
        if not wait(lambda: any(n.get_name() == name for n in menu_items())): return check(f"the menu has {name}", False, [n.get_name() for n in menu_items()])
        next(n for n in reversed(menu_items()) if n.get_name() == name).do_action(0); pump(0.35)
def menu(*path):
    """Chooses in the menu bar, through submenus."""
    bar = next(n for n in everything(shell()) if role(n) == "menu bar"); next(n for n in children(bar) if n.get_name() == path[0]).do_action(0)
    for item in path[1:]:
        found = lambda: [n for m in everything(shell()) if role(m) == "menu" for n in children(m) if n.get_name() == item]
        if not wait(found): key(e.KEY_ESC); return check(f"the menu has {item}", False, [n.get_name() for m in everything(shell()) if role(m) == "menu" for n in children(m)])
        settle(); found()[-1].do_action(0); pump(0.4)
def disk(name): return open(f"{DOCS}/{name}", "rb").read()
def frames(): return [w for w in windows() if w[5] == "TextEditor" and w[4] not in ("hidden", "minimized")]
env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "HOME": HOME, "CFFIXED_USER_HOME": HOME, "XDG_CONFIG_HOME": HOME + "/.config", "XDG_STATE_HOME": HOME + "/.local/state", "XDG_CURRENT_DESKTOP": "Larkspur"}
def launch(*args): p = subprocess.Popen([EXE, *args], env=env, stdout=open("/tmp/editor.log", "a"), stderr=subprocess.STDOUT); atexit.register(p.kill); return p
def dialog(): return next(iter(apps("Files") + apps("Home")), None)
def in_dialog(name): return [n for w in children(dialog()) for n in everything(w) if n.get_name() == name] if dialog() else []
def put(s):
    p = subprocess.Popen(["wl-copy", "-f", "-t", "text/plain;charset=utf-8"], env=env, stdin=subprocess.PIPE); p.stdin.write(s.encode()); p.stdin.close(); atexit.register(p.kill); time.sleep(0.25)
FOX = open(DOCS + "/Notes.txt").read()

check("it opens with an empty text", wait(lambda: title() == "Untitled", 8), titles()); settle(); shot("01-empty")
check("new documents are rich text, as on the Mac", wait(lambda: has("Font Family") and has("Bold")), [n.get_name() for n in nodes()][:30])
key(CMD, SHIFT, e.KEY_T); check("Make Plain Text", wait(lambda: not has("Font Family") and chosen("Text Encoding") is not None), [n.get_name() for n in nodes()][:30])
type_text("Hello there"); key(e.KEY_ENTER); type_text("second"); check("typing", shows("Hello there\nsecond")); check("where one is", wait(lambda: status() == "Line 2, Column 7"), status())
key(CMD, e.KEY_Z); check("undo", wait(lambda: text() != "Hello there\nsecond"), text()); key(CMD, SHIFT, e.KEY_Z); check("redo", shows("Hello there\nsecond"))
# --- Saving with a name
key(CMD, e.KEY_S); check("it asks for a name", wait(lambda: in_dialog("Name"), 10)); settle(); pump(0.6); shot("02-save"); check("and an encoding", bool(in_dialog("Plain Text Encoding")) or any("UTF-8" in n.get_name() for w in children(dialog()) for n in everything(w)))
key(CMD, SHIFT, e.KEY_O); pump(0.5); key(CMD, e.KEY_A); type_text("First.txt"); key(e.KEY_ENTER)
target = next((p for p in (DOCS + "/First.txt", os.path.expanduser("~/Documents/First.txt"), os.path.expanduser("~/First.txt"), "/tmp/files-home/Documents/First.txt") if wait(lambda: os.path.exists(p), 2)), None)
check("saved", target and open(target).read() == "Hello there\nsecond", target); check("the window has its name", wait(lambda: title() == "First.txt"), titles())
if target: atexit.register(lambda: os.path.exists(target) and os.remove(target))
type_text(" more"); key(CMD, e.KEY_S); check("saved again without a question", target and wait(lambda: open(target).read() == "Hello there\nsecond more"), target and open(target).read())
# --- Opening
launch(DOCS + "/Notes.txt"); check("a file opens in the app that runs", wait(lambda: title() == "Notes.txt"), titles()); check("with its text", shows(FOX)); check("one app", len(apps("TextEditor") + apps("Text Editor")) == 1); settle(); shot("03-notes")
launch(DOCS + "/Notes.txt"); pump(0.8); check("only once", titles().count("Notes.txt") == 1, titles())
# --- Finding
key(CMD, e.KEY_F); pump(0.4); type_text("dog"); check("all places are counted", wait(lambda: has("1 of 3")), [n.get_name() for n in nodes()][:40]); settle(); pump(0.3); shot("04-find")
key(e.KEY_ENTER); check("Return goes on", wait(lambda: has("2 of 3"))); key(CMD, SHIFT, e.KEY_G); check("and back", wait(lambda: has("1 of 3"))); key(CMD, SHIFT, e.KEY_G); check("around the start", wait(lambda: has("3 of 3")))
key(CMD, ALT, e.KEY_F); pump(0.4); check("with a field to replace", has("Replace All", BUTTON)); key(e.KEY_TAB)
type_text("cat"); pump(0.3); shot("05-replace"); press_button("Replace All"); check("all replaced", shows(FOX.replace("dog", "cat"))); check("says how many", has("3 replaced") or has("Not found"))
press_button("Done"); key(CMD, e.KEY_Z); check("one undo brings them back", shows(FOX))
key(CMD, e.KEY_F); pump(0.3); key(CMD, e.KEY_A); type_text("the"); count = lambda: next((n.get_name() for n in nodes() if " of " in n.get_name()[:6] or n.get_name().endswith(" found")), None); check("any case", wait(lambda: count() and "6" in count()), count()); nodes("Match Case")[0].do_action(0); check("matching case", wait(lambda: count() and "4" in count()), count()); shot("05b-case"); nodes("Match Case")[0].do_action(0)
nodes("Regular Expression")[0].do_action(0); put("(\\w+) (\\w+)\\."); key(CMD, e.KEY_A); key(CMD, e.KEY_V); check("expressions", wait(lambda: count() == "3 of 3"), count()); put("("); key(CMD, e.KEY_A); key(CMD, e.KEY_V); pump(0.8); shot("05c-expression"); check("says if one is wrong", wait(lambda: has("Not a valid expression")), [n.get_name() for n in everything(front())][:30]); key(e.KEY_BACKSPACE); nodes("Regular Expression")[0].do_action(0); press_button("Done")
# --- Lines
key(CMD, e.KEY_L); wait(lambda: has("Go", BUTTON)); settle(); type_text("2"); key(e.KEY_ENTER); check("to a line", wait(lambda: status() == "Line 2, Column 1"), status())
key(CMD, SHIFT, e.KEY_L); settle(); pump(0.3); shot("06-numbers"); key(CMD, e.KEY_RIGHTBRACE); check("shifted to the right", shows(FOX.replace("\nThe", "\n\tThe"))); key(CMD, e.KEY_LEFTBRACE); check("and back", shows(FOX))
key(CMD, ALT, e.KEY_W); settle(); pump(0.4); shot("07-unwrapped"); key(CMD, e.KEY_DOWN); key(e.KEY_UP); key(CMD, e.KEY_RIGHT); settle(); pump(0.5); shot("08-far-right"); key(CMD, ALT, e.KEY_W); pump(0.3)
# --- Encodings and line endings
launch(DOCS + "/Windows.txt", DOCS + "/Japanese.txt"); wait(lambda: "Japanese.txt" in titles() and "Windows.txt" in titles()); pump(0.5)
check("Japanese", wait(lambda: any(n.get_name() == "Text Encoding: Japanese (Shift JIS)" for n in nodes())), [n.get_name() for n in nodes() if "Encoding" in n.get_name()])
launch(DOCS + "/Windows.txt"); wait(lambda: title() == "Windows.txt"); pump(0.3); check("Western", shows("Größe\nzweite Zeile\n")); check("it says so", (chosen("Text Encoding"), chosen("Line Endings")) == ("Western (Windows)", "Windows (CR LF)"), (chosen("Text Encoding"), chosen("Line Endings")))
key(CMD, e.KEY_DOWN); type_text("drei"); key(CMD, e.KEY_S); check("both stay", wait(lambda: disk("Windows.txt") == "Größe\r\nzweite Zeile\r\ndrei".encode("cp1252")), disk("Windows.txt"))
next(n for n in everything(front()) if n.get_name().startswith("Line Endings: ")).do_action(0); pump(0.4); shot("09-endings"); pick("Unix (LF)"); key(CMD, e.KEY_S); check("changed for this file", wait(lambda: disk("Windows.txt") == "Größe\nzweite Zeile\ndrei".encode("cp1252")), disk("Windows.txt"))
put("日本"); key(CMD, e.KEY_V); pump(0.3); key(CMD, e.KEY_S); check("it says what cannot be written", wait(lambda: has("Save as UTF-8", BUTTON))); settle(); shot("10-cannot"); press_button("Save as UTF-8"); check("saved as Unicode", wait(lambda: disk("Windows.txt").decode("utf-8", "replace").endswith("drei日本")), disk("Windows.txt"))
# --- Other apps change the file
open(DOCS + "/Windows.txt", "w").write("new from outside\n"); check("shown at once", shows("new from outside\n")); type_text("mine "); pump(0.2); open(DOCS + "/Windows.txt", "w").write("again\n"); pump(0.6); check("not over what one wrote", "mine " in text(), text()); key(CMD, e.KEY_S); check("it asks first", wait(lambda: has("Save Anyway", BUTTON))); settle(); shot("11-changed"); press_button("Cancel"); check("nothing was saved", disk("Windows.txt") == b"again\n")
# --- Rich text, as in TextEdit
def saved_as(name): return next((p for p in (DOCS + "/" + name, os.path.expanduser("~/Documents/" + name), os.path.expanduser("~/" + name), "/tmp/files-home/Documents/" + name) if wait(lambda: os.path.exists(p), 2)), None)
def here(name): return any(n.get_name() == name for n in everything(front()))
key(CMD, e.KEY_N); check("a new rich document", wait(lambda: title() == "Untitled" and has("Font Family"), 6), titles())
type_text("Dear friend"); key(e.KEY_ENTER); type_text("plain words"); key(CMD, e.KEY_UP); key(CMD, SHIFT, e.KEY_RIGHT)
key(CMD, e.KEY_B); nodes("Font Size")[0].do_action(0); pick("24"); nodes("Center")[0].do_action(0); nodes("Text Color")[0].do_action(0); wait(lambda: has("#D93B3B") or has("Automatic")); settle(); shot("18-colors")
swatches = [n for n in nodes() if n.get_name().startswith("#") and role(n) in BUTTON]; red = swatches[40] if len(swatches) > 40 else None; red and red.do_action(0); pump(0.4)
check("the bar shows bold", wait(lambda: nodes("Bold", ("check box",))[0].get_state_set().contains(Atspi.StateType.CHECKED)), [n.get_role_name() for n in nodes("Bold")])
key(CMD, e.KEY_DOWN); key(CMD, e.KEY_I); type_text(" in italics"); settle(); pump(0.3); shot("19-rich")
key(CMD, e.KEY_S); check("it asks for a name and a format", wait(lambda: in_dialog("Name"), 10) and wait(lambda: in_dialog("File Format") or any("Rich Text Document" in n.get_name() for w in children(dialog()) for n in everything(w)), 4)); settle(); pump(0.4); shot("20-save-rich")
key(CMD, SHIFT, e.KEY_O); pump(0.5); key(CMD, e.KEY_A); type_text("Letter"); key(e.KEY_ENTER)
letter = saved_as("Letter.rtf"); rtf = open(letter, "rb").read().decode("latin-1") if letter else ""
check("saved as RTF", rtf.startswith("{\\rtf1") and "Dear friend" in rtf, rtf[:200]); check("with its looks", all(w in rtf for w in ("\\b", "\\fs48", "\\qc", "\\i", "\\cf1", "\\red")), rtf[:600]); check("named for it", wait(lambda: title() == "Letter.rtf"), titles())
if letter: atexit.register(lambda: os.path.exists(letter) and os.remove(letter))
open(DOCS + "/From Mac.rtf", "w").write("{\\rtf1\\ansi\\ansicpg1252\\cocoartf2822\n{\\fonttbl\\f0\\fswiss\\fcharset0 Helvetica;}\n{\\colortbl;\\red255\\green255\\blue255;\\red0\\green0\\blue255;}\n\\pard\\qc\\f0\\b\\fs36 \\cf2 Caf\\'e9 menu\\\n\\pard\\ql\\b0\\fs24 \\cf0 Soup {\\i of the day}\\\n}")
atexit.register(lambda: os.path.exists(DOCS + "/From Mac.rtf") and os.remove(DOCS + "/From Mac.rtf"))
launch(DOCS + "/From Mac.rtf"); check("an RTF file from a Mac opens", wait(lambda: title() == "From Mac.rtf", 8), titles()); check("as rich text", shows("Café menu\nSoup of the day") and has("Font Family")); settle(); pump(0.4); shot("21-from-mac")
key(CMD, SHIFT, e.KEY_T); check("Make Plain Text asks first", wait(lambda: has("OK", BUTTON))); settle(); shot("22-make-plain"); press_button("OK"); check("then it is plain", wait(lambda: not here("Font Family") and chosen("Text Encoding") is not None), [n.get_name() for n in everything(front())][:30])
key(CMD, e.KEY_S); check("and saving asks for a plain name", wait(lambda: in_dialog("Name"), 10)); key(e.KEY_ESC); pump(0.5)
key(CMD, e.KEY_W); wait(lambda: has("Don’t Save", BUTTON)); press_button("Don’t Save"); wait(lambda: "From Mac.rtf" not in titles())
key(CMD, e.KEY_W); wait(lambda: "Letter.rtf" not in titles(), 4)
# --- Duplicate, Rename and Move To, as on the Mac
open(DOCS + "/Notes.txt", "w").write("keep me\n"); launch(DOCS + "/Notes.txt"); check("another file", wait(lambda: title() == "Notes.txt", 8), titles())
key(CMD, e.KEY_LEFTSHIFT, e.KEY_S); check("Duplicate makes a copy", wait(lambda: title() == "Notes copy.txt"), titles()); check("with the same text", shows("keep me\n"))
key(CMD, e.KEY_W); check("which is not saved yet", wait(lambda: has("Don’t Save", BUTTON))); press_button("Don’t Save"); check("and closes", wait(lambda: title() == "Notes.txt"), titles())
menu("File", "Rename…"); check("Rename asks for a name", wait(lambda: has("Rename", BUTTON))); settle(); shot("11b-rename"); type_text("Ideas"); key(e.KEY_ENTER)
check("the file has the new name", wait(lambda: os.path.exists(DOCS + "/Ideas.txt") and not os.path.exists(DOCS + "/Notes.txt")), os.listdir(DOCS)); check("and so has the window", wait(lambda: title() == "Ideas.txt"), titles())
type_text("more "); key(CMD, e.KEY_S); check("saved under it", wait(lambda: disk("Ideas.txt") in (b"more keep me\n", b"keep me\nmore ")), disk("Ideas.txt")); key(CMD, e.KEY_W); wait(lambda: "Ideas.txt" not in titles())
# --- Closing
key(CMD, e.KEY_W); check("closing asks", wait(lambda: has("Don’t Save", BUTTON))); settle(); shot("12-close"); key(e.KEY_ESC); pump(0.3); check("still there", "Windows.txt" in titles()); key(CMD, e.KEY_W); wait(lambda: has("Don’t Save", BUTTON)); press_button("Don’t Save"); check("closed", wait(lambda: "Windows.txt" not in titles()), titles())
# --- Code
launch(DOCS + "/code.py"); wait(lambda: title() == "code.py"); pump(0.3); check("its own indentation", wait(lambda: chosen("Indentation") == "Spaces: 4"), chosen("Indentation")); key(CMD, e.KEY_DOWN); key(e.KEY_LEFT); key(e.KEY_ENTER); type_text("pass"); check("a new line starts below", wait(lambda: text().endswith("    return 2\n    pass\n")), repr(text()[-40:])); settle(); shot("13-code")
# --- Tabs
key(CMD, e.KEY_T); check("a tab", wait(lambda: len(nodes(None, ("page tab",))) == 2)); settle(); pump(0.3); type_text("in a tab"); shot("14-tabs"); key(CTRL, e.KEY_TAB); check("the next one", wait(lambda: title() == "code.py"), title()); key(CTRL, e.KEY_TAB); key(CMD, e.KEY_A); key(e.KEY_BACKSPACE); key(CMD, e.KEY_W); check("the tab closes, not the window", wait(lambda: title() == "code.py" and not nodes(None, ("page tab",))), titles())
key(CMD, e.KEY_T); wait(lambda: len(nodes(None, ("page tab",))) == 2); type_text("moved"); before = len(frames()); subprocess.run(["true"]); tab = nodes(None, ("page tab",))[-1]; tab.clear_cache_single(); r, at = tab.get_extents(Atspi.CoordType.WINDOW), frames()[-1]; move(at[0] + r.x + r.width / 2, at[1] + r.y + r.height / 2)
for d in (1, 0): mouse.write(e.EV_KEY, e.BTN_RIGHT, d); mouse.syn(); time.sleep(0.04)
pump(0.4); pick("Move Tab to New Window"); check("a tab becomes a window", wait(lambda: len(frames()) == before + 1 and text() == "moved"), (len(frames()), titles())); key(CMD, e.KEY_W); press_button("Don’t Save"); wait(lambda: title() == "code.py")
# --- What is no text, what is long
launch(DOCS + "/program.bin"); check("it warns of other files", wait(lambda: has("Open Anyway", BUTTON))); press_button("Cancel")
t0 = time.time(); launch(DOCS + "/big.txt"); check("10 MB open quickly", wait(lambda: title() == "big.txt", 10) and time.time() - t0 < 4, time.time() - t0); print(f"      opened in {time.time() - t0:.2f} s"); settle()
key(CMD, e.KEY_DOWN); check("to the end", wait(lambda: status().startswith("Line 160001")), status()); settle(); t0 = time.time(); type_text("the end of it"); check("typing stays quick", wait(lambda: status() == "Line 160001, Column 14"), status()); print(f"      13 letters took {time.time() - t0:.2f} s"); check("in time", time.time() - t0 < 1.2, time.time() - t0); shot("15-big")
key(CMD, e.KEY_UP); key(CMD, e.KEY_F); pump(0.3); type_text("line"); check("found in all of it", wait(lambda: has("1 of 320,000") or has("1 of 320000"), 8), [n.get_name() for n in nodes() if " of " in n.get_name() or "found" in n.get_name()]); press_button("Done")
# --- Nothing is lost when the app ends all of a sudden
pump(2); pid = subprocess.run(["pgrep", "-x", "TextEditor"], capture_output=True, text=True).stdout.split(); subprocess.run(["kill", "-9", *pid]); wait(lambda: not frames()); pump(0.5); check("it had not ended before", "ended: 137" in open(LOG).read(), open(LOG).read()[-300:])
drafts = os.listdir(HOME + "/.local/state/larkspur/text-editor"); check("drafts are kept", len(drafts) == 2, drafts)
last = launch(); check("they come back", wait(lambda: {"big.txt", "code.py"} <= set(titles()), 10), titles()); pump(0.5); check("with what was not saved", disk("code.py").endswith(b"return 2\n")); settle(); shot("16-recovered")
# --- Quitting
key(CMD, e.KEY_Q); check("quitting asks", wait(lambda: has("Review Changes…", BUTTON))); settle(); shot("17-quit"); press_button("Discard Changes"); check("it ends", wait(lambda: not frames() and last.poll() == 0), last.poll()); check("no drafts are left", os.listdir(HOME + "/.local/state/larkspur/text-editor") == [])
logs = open("/tmp/editor.log").read() + open(LOG).read(); check("nothing crashed", not any(w in logs for w in ("crashed", "Fatal", "ended: 133", "ended: 134", "ended: 139")), logs[-600:])
finish()
