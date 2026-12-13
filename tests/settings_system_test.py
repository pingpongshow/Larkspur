#!/usr/bin/env python3
"""Settings of the whole computer, and the password they need. Needs SHELL_BAR=1, STATUS=1 and
SHELL_ENV="XDG_SESSION_ID=7 LARKSPUR_PASSWORD_HELPER=$HOME/larkspur/tests/apps/fake_password_helper.py"."""
from settings_rig import *
WORDS = "larkspur in june"
def title(): return settings_window().get_name()
@steady
def prompt(): return next((w for w in children(shell()) if (w.get_name() or "").startswith("Authentication is required")), None)
def prompt_texts(): return steady(lambda: [n.get_name() for n in everything(prompt()) if n.get_name()] + [n.get_description() for n in everything(prompt()) if n.get_description()])()
def answer(words=WORDS):
    ok = wait(prompt, 6); settle(); time.sleep(0.4)
    if not ok: return check("a password is asked for", False, said()[-5:])
    type_text(words); pump(0.1); key(e.KEY_ENTER)
    return wait(lambda: prompt() is None, 6)
def fields(*texts):
    for i, t in enumerate(texts):
        if i: key(e.KEY_TAB); pump(0.1)
        key(CMD, e.KEY_A); type_text(t); pump(0.15)

check("the shell answers for the session", wait(lambda: "keeper of unix-session 7" in said(), 6), said())
start_settings("dateTime"); check("the page", title() == "Date & Time", title()); time.sleep(0.4); shot("01-date")

# --- The password
do("Set by itself"); check("the system asks for a password", wait(prompt, 6)); settle(); time.sleep(0.5); shot("02-password")
check("and says what for", any("network time" in t for t in prompt_texts()), prompt_texts()); check("nothing has happened yet", "automatic time False" not in said())
type_text("wrong"); key(e.KEY_ENTER); check("a wrong one is told", wait(lambda: any("not right" in t for t in prompt_texts()), 5), prompt_texts()); time.sleep(0.4); shot("03-wrong")
type_text(WORDS); key(e.KEY_ENTER); check("the right one is taken", wait(lambda: prompt() is None, 6)); check("and it happens", wait(lambda: "automatic time False" in said()), said()[-4:])
check("the time can be set then", wait(lambda: settings_node("Set…"))); do("Set…"); wait(lambda: settings_node("Minute")); settle(); time.sleep(0.4); shot("04-set"); do("Set"); answer(); check("it is", wait(lambda: any(s.startswith("time 1") for s in said())), said()[-4:])
do("Set by itself"); wait(prompt, 6); settle(); time.sleep(0.3); key(e.KEY_ESC); check("Escape refuses", wait(lambda: "not allowed" in said())); check("the question goes", wait(lambda: prompt() is None)); time.sleep(0.5)
def is_on(name): n = settings_node(name); n.clear_cache_single(); return n.get_state_set().contains(Atspi.StateType.CHECKED)
check("the switch goes back, without a word", wait(lambda: not is_on("Set by itself")) and not any("cannot be changed" in t for t in texts()))

# --- Zone and clock
do("Time zone"); wait(lambda: "Time Zone" in [n.get_name() for n in children(root())]); settle(); time.sleep(0.4); type_text("germany" if os.path.exists("/usr/share/zoneinfo/zone1970.tab") else "berlin"); pump(0.3); shot("05-zones"); key(e.KEY_ENTER); answer(); check("a country finds its zone", wait(lambda: "zone Europe/Berlin" in said()), said()[-4:])
def clock(): return next((t for t in (n.get_name() for n in everything(shell())) if t and ":" in t and len(t) < 40), "")
old = steady(clock)(); do("Seconds"); check("seconds in the menu bar", wait(lambda: steady(clock)().count(":") == 2), (old, steady(clock)()))
do("24-hour time"); check("24 hours", stored("region", lambda s: "uses24Hours" in s)); do("Date"); do("Day of the week"); check("only the time", wait(lambda: len(steady(clock)()) <= 11), steady(clock)()); shot("06-clock")
for name in ("Date", "Day of the week", "Seconds", "24-hour time"): do(name)
check("as it was", wait(lambda: steady(clock)().count(":") == 1), steady(clock)())

# --- Language and region
open_page("Language & Region"); time.sleep(0.3); shot("07-region"); do("Region"); settle(); time.sleep(0.4); type_text("japan"); key(e.KEY_ENTER); check("a region", stored("region", lambda s: s.get("region") == "JP"), file("region")); settle(); time.sleep(0.3); shot("08-japan")
pick("First day of the week", "Monday"); check("the first day", stored("region", lambda s: s.get("firstWeekday") == 2))
do("Language of apps"); settle(); time.sleep(0.4); type_text("german germany"); pump(0.3); shot("09-languages"); key(e.KEY_ENTER); answer(); check("a language", wait(lambda: "locale LANG=de_DE.UTF-8" in said()), said()[-3:])

# --- Users
open_page("Users"); check("oneself and others", wait(lambda: "Robin Fields" in texts() and "Kim Meadow" in texts()), texts()); time.sleep(0.3); shot("10-users")
def option(who, what): do("Options for " + who); wait(popups); pump(0.3); m = next(n for n in all_nodes() if n.get_role_name() == "menu"); n = next(n for n in children(m) if n.get_name() == what); (n.get_action_iface().do_action(0) if n.get_action_iface() else key(e.KEY_ESC)); wait(lambda: not popups()); settle(); time.sleep(0.4)
option("Robin Fields", "Make Standard User"); check("the last administrator stays one", prompt() is None and "kind 0" not in said())
option("Kim Meadow", "Make Administrator"); answer(); check("another one", wait(lambda: "kind 1" in said()), said()[-3:])
option("Kim Meadow", "Change Name…"); key(CMD, e.KEY_A); type_text("Kim Hill"); key(e.KEY_ENTER); answer(); check("another name", wait(lambda: "Kim Hill" in texts()), said()[-3:])
do("Add User…"); settle(); time.sleep(0.4); type_text("Anna Berg"); pump(0.2); shot("11-add"); key(e.KEY_TAB); key(e.KEY_TAB); type_text("short"); key(e.KEY_TAB); type_text("short"); key(e.KEY_ENTER)
check("a short password is not enough", wait(lambda: any("at least 8" in t for t in texts() + [n.get_description() or "" for n in all_nodes()]))); settle(); time.sleep(0.4); shot("12-short")
key(e.KEY_TAB); key(e.KEY_TAB); type_text("eight words"); key(e.KEY_TAB); type_text("eight words"); key(e.KEY_ENTER); answer(); check("a new user", wait(lambda: "new anna Anna Berg 0" in said()), said()[-4:]); check("only the hash is sent", wait(lambda: "hash $y$" in said()), said()[-4:])
check("is in the list", wait(lambda: "Anna Berg" in texts())); option("Anna Berg", "Delete User…"); time.sleep(0.3); shot("13-delete"); do("Delete, and Keep the Files"); answer(); check("and gone again", wait(lambda: "delete 1500 False" in said() and "Anna Berg" not in texts()), said()[-3:])

# --- The name of the computer
open_page("About"); do("Rename…"); settle(); time.sleep(0.4); key(CMD, e.KEY_A); type_text("Robin's Desk"); key(e.KEY_ENTER); answer(); check("the computer's name", wait(lambda: "host robins-desk" in said()), said()[-3:]); time.sleep(0.3); shot("14-name"); check("is shown", "Robin's Desk" in texts())

# --- Search
open_page("Search"); do("Find words in documents"); check("names only", stored("search", lambda s: s["contents"] is False)); do("Find words in documents"); shot("15-search")
# The screen reader is a program of its own, which the shell keeps running.
reading = lambda: subprocess.run(["pgrep", "-u", str(os.getuid()), "-f", "bin/orca --replace"], capture_output=True, text=True).stdout.split()
open_page("Accessibility"); do("Read the screen aloud"); check("the screen reader runs", wait(reading, 8)); first = reading()
if first: os.kill(int(first[0]), 9); check("and comes back when it fails", wait(lambda: reading() and reading() != first, 10), (first, reading()))
do("Read the screen aloud"); check("until it is switched off", wait(lambda: not reading(), 8), reading())
check("nothing went wrong", "rror" not in open("/tmp/settings.log").read(), open("/tmp/settings.log").read()[-600:])
finish()
