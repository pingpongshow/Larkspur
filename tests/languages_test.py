#!/usr/bin/env python3
"""The shell and several apps in German, French or Spanish: menus, a dialog, Settings, the
system's menu and the Dock say what the catalogs say, and not the English. The language is
the one the shell was started in; the pictures are for looking at text that is cut off.

    SKIP_BUILD=1 SHELL_BAR=1 DOC_DOCK=1 SHELL_ENV=LANG=de_DE.UTF-8 APP="sleep infinity" ./test.sh languages_test languages_de

See docs/languages.md."""
import glob, json, re
from app_rig import *
from settings_rig import start_settings, settings_window, all_nodes

SOURCE = os.path.expanduser("~/larkspur")
def shell_language():
    """As gettext reads it, from the shell's own environment."""
    for environ in glob.glob("/proc/[0-9]*/environ"):
        try:
            if not os.readlink(environ[:-7] + "exe").endswith("/larkspur-shell"): continue
            pairs = dict(p.split("=", 1) for p in open(environ, "rb").read().decode(errors="replace").split("\0") if "=" in p)
        except OSError: continue
        locale = next((pairs[n] for n in ("LC_ALL", "LC_MESSAGES", "LANG") if pairs.get(n)), "")
        plain = not locale or locale in ("C", "POSIX") or locale.startswith("C.")
        for wanted in ([] if plain else pairs.get("LANGUAGE", "").split(":")) + [locale]:
            code = re.split(r"[_.@-]", wanted)[0].lower()
            if code in ("de", "fr", "es"): return code
        return "en"
    return None
LANG = shell_language()
if LANG in (None, "en"): check("the shell runs in German, French or Spanish (SHELL_ENV=LANG=de_DE.UTF-8)", False, LANG); finish()
print(f"      language: {LANG}")
# The apps started here speak it too.
os.environ.update(LANG={"de": "de_DE.UTF-8", "fr": "fr_FR.UTF-8", "es": "es_ES.UTF-8"}[LANG], LANGUAGE=LANG)
os.environ.pop("LC_ALL", None); os.environ.pop("LC_MESSAGES", None)

catalogs = {}
def T(key, *modules, context=None):
    """What the catalogs say for an English text, in the module or, after it, in LarkspurKit."""
    full = f"[{context}] {key}" if context else key
    for module in modules + ("LarkspurKit",):
        if module not in catalogs:
            try: catalogs[module] = json.load(open(f"{SOURCE}/languages/{LANG}/{module}.json", encoding="utf-8"))
            except OSError: catalogs[module] = {}
        if full in catalogs[module]: return catalogs[module][full]
    raise KeyError(f"{full} is in no catalog of {modules}")
def named(path):
    """The name of a launcher in the language, as its .desktop file gives it."""
    text = open(f"{SOURCE}/image/session/files/{path}", encoding="utf-8").read()
    return re.search(rf"^Name\[{LANG}\]=(.*)$", text, re.M).group(1)
# The menus of an app are in the shell's menu bar, not in the app.
def bar_items():
    bar = next((w for w in children(shell()) if w.get_name() == T("Menu Bar", "larkspur_shell")), None)
    return [n for n in everything(bar) if n.get_role_name() == "menu item" and n.get_name()] if bar else []
def menu_titles(app): return {n.get_name() for n in bar_items()}
def open_menu(title):
    item = next((n for n in bar_items() if n.get_name() == title), None)
    if not check(f"the menu bar has {title}", item is not None, sorted(menu_titles(None))): return
    item.get_action_iface().do_action(0); check(f"{title} opens", wait(menus))
def shows_menus(app, english, module):
    wanted = {T(t, module) for t in english}
    check(f"{app.exe}: the menus are {sorted(wanted)}", wait(lambda: wanted <= menu_titles(app), 6), sorted(menu_titles(app)))
    check(f"{app.exe}: and none is in English", not {t for t in english if t != T(t, module)} & menu_titles(app), sorted(menu_titles(app)))

# --- The shell: the system's menu, the Dock, the menu bar
check("the shell is there", wait(lambda: any(a.get_name() == "larkspur-shell" for a in children(Atspi.get_desktop(0))), 10))
settle(); time.sleep(0.5); shot("01-desktop")
click(20, 12); check("the system's menu opens", wait(menus))
said = [i for m in menus() for i in items(m)]
check("it says About This Computer", T("About This Computer", "larkspur_shell") in said, said)
check("and Settings…", T("Settings…", "larkspur_shell") in said, said)
check("and Lock Screen", T("Lock Screen", "larkspur_shell", context="action") in said, said)
check("none of them in English", not {"About This Computer", "Settings…", "Log Out…"} & set(said), said)
settle(); shot("02-system-menu"); key(e.KEY_ESC); wait(lambda: not popups())
docked = names()
for launcher in ("org.larkspur.Files.desktop", "org.larkspur.Settings.desktop", "org.larkspur.Calendar.desktop"):
    check(f"the Dock names {launcher} in the language", named(launcher) in docked, docked)

# --- Calculator: menus and its window
calculator = App("Calculator", T("Calculator", "Calculator"), "/tmp/languages-home"); shutil.rmtree(calculator.home, ignore_errors=True); os.makedirs(calculator.home)
calculator.launch(); check("Calculator: the window is named in the language", wait(lambda: calculator.tops() and calculator.title() == T("Calculator", "Calculator"), 10), calculator.titles())
shows_menus(calculator, ["File", "Edit", "View", "Window"], "Calculator"); settle(); shot("03-calculator")
open_menu(T("View", "Calculator")); pump(0.3); settle(); shot("04-calculator-view-menu"); key(e.KEY_ESC); wait(lambda: not popups())
key(CMD, e.KEY_Q); wait(lambda: not calculator.tops())

# --- Text Editor: menus, and the dialog when closing what was not saved
editor = App("TextEditor", T("Text Editor", "TextEditor"), calculator.home)
editor.launch(); check("Text Editor: a new text is untitled in the language", wait(lambda: editor.tops() and editor.title() == T("Untitled", "TextEditor"), 10), editor.titles())
shows_menus(editor, ["File", "Edit", "Format", "View", "Window"], "TextEditor")
open_menu(T("File", "TextEditor")); pump(0.3); settle(); shot("05-editor-file-menu"); key(e.KEY_ESC); wait(lambda: not popups())
type_text("Larkspur"); key(CMD, e.KEY_W)
check("Text Editor: closing asks, in the language", wait(lambda: editor.has(T("Don’t Save", "TextEditor"), BUTTON), 6), editor.said())
question = T("Do you want to save the changes you made to “{0}”?", "TextEditor").replace("{0}", T("Untitled", "TextEditor"))
check("with the question", wait(lambda: question in editor.said()), editor.said())
check("and its buttons", editor.has(T("Cancel", "TextEditor"), BUTTON) and editor.has(T("Save", "TextEditor"), BUTTON), editor.said())
settle(); pump(0.3); shot("06-editor-dialog")
editor.press(T("Don’t Save", "TextEditor")); check("Text Editor: and closes", wait(lambda: not editor.tops(), 6), editor.titles())

# --- Dictionary: a window with its notes
dictionary = App("Dictionary", T("Dictionary", "Dictionary"), calculator.home)
dictionary.launch(); check("Dictionary: the window is there", wait(lambda: dictionary.tops(), 10))
shows_menus(dictionary, ["File", "Edit", "View", "Window"], "Dictionary"); settle(); pump(0.5); shot("07-dictionary")
key(CMD, e.KEY_Q); wait(lambda: not dictionary.tops())

# --- Settings: the list of pages and a page
def window_title(): return settings_window().get_name()
start_settings("keyboard")
check("Settings: the page is named in the language", wait(lambda: window_title() == T("Keyboard", "Settings", "LarkspurSystem"), 8), window_title())
texts = [n.get_name() for n in all_nodes() if n.get_name()]
for page in ("Appearance", "Language & Region", "Sound", "Displays"):
    check(f"Settings: the page {page} is listed in the language", T(page, "Settings", "LarkspurSystem") in texts, texts[:60])
english = {t for t in ("Appearance", "Language & Region", "Displays", "Sound") if T(t, "Settings", "LarkspurSystem") != t}
check("Settings: none in English", not english & set(texts), texts[:60])
settle(); shot("08-settings-keyboard")
next(n for n in all_nodes() if n.get_name() == T("Language & Region", "Settings", "LarkspurSystem") and n.get_role_name() == "list item").get_action_iface().do_action(0)
check("Settings: Language & Region opens", wait(lambda: window_title() == T("Language & Region", "Settings", "LarkspurSystem"), 6), window_title()); settle(); pump(0.4); shot("09-settings-language")
next(n for n in all_nodes() if n.get_name() == T("Appearance", "Settings", "LarkspurSystem") and n.get_role_name() == "list item").get_action_iface().do_action(0)
wait(lambda: window_title() == T("Appearance", "Settings", "LarkspurSystem"), 6); settle(); pump(0.4); shot("10-settings-appearance")
key(CMD, e.KEY_Q)

check("nothing crashed", not (calculator.crashed() or editor.crashed() or dictionary.crashed()), calculator.crashed() + editor.crashed() + dictionary.crashed())
finish()
