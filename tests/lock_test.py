#!/usr/bin/env python3
"""The lock screen. Whatever happens, nothing of the desktop may be seen and nothing typed may
reach it until the password was right. Needs SHELL_BAR=1 STATUS=1, the server on the pretended
system bus, LARKSPUR_LOCK and LARKSPUR_TEST_PASSWORD=larkspur; the app is the Gallery's page "menus"."""
import signal, subprocess
from status_rig import *

def lock(): return dict(p.split("=") for p in mdbg.send("lock").split())
def locked(): return lock()["locked"] == "true"
def ready(): return wait(lambda: lock()["connected"] == "true" and lock()["shown"] == "1.00" and lock()["cover"] == "1.00", 8)
def program(): return [int(p) for p in subprocess.run(["pgrep", "-x", "Login"], capture_output=True, text=True).stdout.split()]
def login(): return next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "Login")
@steady
def seen(): return [n.get_name() or Atspi.Text.get_text(n, 0, -1) for n in everything(login()) if n.get_role_name() in ("label", "heading", "static")]
@steady
def field(): return next(n for n in everything(login()) if n.get_role_name() == "password text")
def unlock(): type_text("larkspur"); key(e.KEY_ENTER); return wait(lambda: not locked() and lock()["cover"] == "0.00" and lock()["running"] == "false", 6)
def lock_now(): key(e.KEY_LEFTCTRL, e.KEY_LEFTMETA, e.KEY_Q); return wait(locked) and ready()
WINDOW = next(w for w in windows() if w[5] == "Gallery")
PLAIN = b"\xf6\xf6\xf8" if os.environ.get("LARKSPUR_APPEARANCE") != "dark" else b"\x24\x26\x2b"
def desktop_seen(picture=None):
    """How much of the window's plain background is on screen."""
    w, h, rgb = picture or mdbg.pixels(); s = w / WIDTH; n = 0
    x0, x1 = int((WINDOW[0] + 20) * s), int((WINDOW[0] + WINDOW[2] - 20) * s)
    for y in range(int((WINDOW[1] + 110) * s), int((WINDOW[1] + WINDOW[3] - 20) * s), 8):
        row = rgb[(y * w + x0) * 3:(y * w + x1) * 3]; n += sum(row[i:i + 3] == PLAIN for i in range(0, len(row), 24))
    return n
def typed(): return next(n for n in everything(next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "Gallery")) if n.get_role_name() in ("text", "entry"))
def text(): n = typed(); return Atspi.Text.get_text(n, 0, Atspi.Text.get_character_count(n))
def settings(**v): json.dump(v, open("/tmp/shell/config/larkspur/lock.json.new", "w")); os.rename("/tmp/shell/config/larkspur/lock.json.new", "/tmp/shell/config/larkspur/lock.json"); time.sleep(0.3)

wait(lambda: part(CLOCK)); move(WIDTH / 2, HEIGHT / 2); calm()
check("the window can be seen before", desktop_seen() > 300, desktop_seen()); check("it is not locked", not locked() and not program(), lock())

# --- Locking
key(e.KEY_LEFTCTRL, e.KEY_LEFTMETA, e.KEY_Q); check("Control-Command-Q locks", wait(locked), lock())
check("the desktop is gone within half a second", wait(lambda: lock()["cover"] == "1.00", 0.7) and desktop_seen() == 0, (lock(), desktop_seen()))
check("the lock screen comes", ready(), lock()); calm(); shot("1-locked")
check("it says whose computer this is, and the time", wait(lambda: "Robin Fields" in seen()) and any(":" in t for t in seen()), seen())
check("the password field is ready", wait(lambda: field().get_state_set().contains(Atspi.StateType.FOCUSED)), None)
check("others hear about it", "locked True" in said(), said()[-4:])

# --- Nothing reaches the desktop
before = windows(); type_text("wrong"); check("typing goes to the lock screen", wait(lambda: Atspi.Text.get_character_count(field()) == 5), Atspi.Text.get_character_count(field()))
check("where it cannot be read", "wrong" not in (Atspi.Text.get_text(field(), 0, -1) or ""), None)
key(e.KEY_ESC); check("Escape empties it", wait(lambda: Atspi.Text.get_character_count(field()) == 0), None)
for keys in [(e.KEY_LEFTMETA, e.KEY_SPACE), (e.KEY_LEFTMETA, e.KEY_TAB), (e.KEY_LEFTMETA, e.KEY_Q), (e.KEY_LEFTMETA, e.KEY_W), (e.KEY_LEFTCTRL, e.KEY_UP), (e.KEY_LEFTCTRL, e.KEY_RIGHT), (e.KEY_F3,), (e.KEY_F11,), (e.KEY_LEFTMETA, e.KEY_LEFTALT, e.KEY_ESC), (e.KEY_LEFTMETA, e.KEY_LEFTALT, e.KEY_D), (e.KEY_LEFTMETA, SHIFT, e.KEY_Q), (e.KEY_LEFTCTRL, e.KEY_F2)]:
    key(*keys); time.sleep(0.05)
time.sleep(0.6); check("no shortcut does anything", locked() and windows() == before and desktop_seen() == 0, (windows(), before)); shot("2-shortcuts")
x, y = WINDOW[0], WINDOW[1]; click(x + 14, y + 19); click(x + 150, y + 60); click(20, 12); click(WIDTH / 2, HEIGHT - 40); drag((x + 150, y + 15), (x + 400, y + 200)); mouse.write(e.EV_KEY, e.BTN_RIGHT, 1); mouse.syn(); time.sleep(0.05); mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); mouse.syn(); time.sleep(0.4)
check("no click either", locked() and windows() == before and desktop_seen() == 0 and not popups(), (windows(), before, popups())); shot("3-clicks")
# One that starts now, or asks for the front, stays behind.
late = subprocess.Popen(["python3", os.path.expanduser("~/larkspur/tests/apps/film.py")], env=os.environ | {"WAYLAND_DISPLAY": mdbg.display(), "GDK_BACKEND": "wayland"})
wait(lambda: any(w[5] == "org.example.Film" for w in windows()), 10); time.sleep(0.6); shot("4-late"); check("a new window stays behind it", desktop_seen() == 0 and locked(), None)
type_text("no"); check("and does not get the keyboard", wait(lambda: Atspi.Text.get_character_count(field()) == 2), key_window()); key(e.KEY_ESC)
globals_seen = subprocess.run(["wayland-info"], capture_output=True, text=True, env=os.environ | {"WAYLAND_DISPLAY": mdbg.display()}).stdout
check("other programs cannot see how to unlock", "wl_compositor" in globals_seen and not [n for n in ("larkspur_lock", "layer_shell", "larkspur_shell") if n in globals_seen], None)

# --- The password
type_text("wrong"); key(e.KEY_ENTER); check("a wrong one is refused", wait(lambda: "The password is wrong." in seen(), 5) and locked(), seen()); calm(); shot("5-wrong")
key(e.KEY_ENTER); time.sleep(0.6); check("nothing is not a password", locked(), None)
key(e.KEY_CAPSLOCK); check("it warns about Caps Lock", wait(lambda: any("Caps Lock" in t for t in seen())), seen()); shot("6-caps"); key(e.KEY_CAPSLOCK)

# --- Other apps of the same user
def peeks(pid):
    try: open(f"/proc/{pid}/mem", "rb").close(); return True
    except PermissionError: return False
check("nobody can look into it while the password is typed", program() and not any(peeks(p) for p in program()), program())

# --- The program fails
for i in range(4):
    for p in program(): os.kill(p, signal.SIGKILL)
    leaks = [desktop_seen() for _ in range(6)]
    if not check(f"killed, nothing is revealed ({i + 1})", locked() and not any(leaks), leaks): break
    if i == 0: shot("7-killed")
    type_text("ls"); check("it comes back", ready(), lock())
for p in program(): os.kill(p, signal.SIGSTOP)
type_text("larkspur"); key(e.KEY_ENTER); time.sleep(1); check("stuck, it stays locked", locked() and desktop_seen() == 0, lock())
for p in program(): os.kill(p, signal.SIGKILL)
check("and can be replaced", ready(), lock()); calm()

# --- Open
check("the right one opens it", unlock(), lock()); calm(); shot("8-open"); check("the desktop is back", desktop_seen() > 300 or any(w[5] == "org.example.Film" for w in windows()), desktop_seen())
check("nothing was typed into the window", text() == "", text()); check("nor was anything moved", [w[:4] for w in windows() if w[5] == "Gallery"] == [WINDOW[:4]], windows()); check("the program is gone", wait(lambda: not program()), program())
check("others hear about that too", said()[-1] == "locked False" or "locked False" in said(), said()[-4:])

# --- Nobody is there. A film comes first.
settings(displayOff=1, displayOffOnBattery=1, askAfter=3)
mdbg.send("idle 70"); time.sleep(1.2); check("displays stay on while a film plays", lock()["dark"] == "false" and lock()["inhibitors"] != "0", lock()); late.terminate(); late.wait(); wait(lambda: lock()["inhibitors"] == "0")
mdbg.send("idle 30"); time.sleep(0.4); check("they stay on until it is time", lock()["dark"] == "false", lock())
mdbg.send("idle 70"); check("then they go dark", wait(lambda: lock()["dark"] == "true", 4), lock()); type_text("a"); check("a key turns them on again", wait(lambda: lock()["dark"] == "false" and lock()["dim"] == "0.00"), lock()); check("without a password so soon", not locked(), lock()); calm(); check("and does nothing else", text() == "", text()); shot("9-awake")
mdbg.send("idle 70"); wait(lambda: lock()["dark"] == "true", 4); check("later it locks by itself", wait(locked, 6), lock()); time.sleep(0.5); move(300, 300); check("and shows the lock screen first", wait(lambda: lock()["dark"] == "false") and desktop_seen() == 0 and ready(), lock()); calm(); shot("10-woken"); check("the password opens it", unlock(), lock())
settings(displayOff=0, displayOffOnBattery=0, askAfter=-1); mdbg.send("idle 80000"); time.sleep(1.2); check("never means never", lock()["dark"] == "false", lock())

# --- It sleeps by itself, unless something works
settings(displayOff=1, displayOffOnBattery=1, askAfter=5, sleep=3, sleepOnBattery=3); fake("log.clear()"); fake("login.Set('org.freedesktop.login1.Manager', 'BlockInhibited', 'sleep:shutdown')")
mdbg.send("idle 100"); wait(lambda: lock()["dark"] == "true", 4); time.sleep(1.5); check("dark, it stays awake until it is time", "suspend" not in said(), said()); mdbg.send("idle 200"); time.sleep(2.5); check("not while something works", "suspend" not in said(), said())
type_text("a"); wait(lambda: lock()["dark"] == "false"); fake("login.Set('org.freedesktop.login1.Manager', 'BlockInhibited', '')"); (unlock() if locked() else calm()); mdbg.send("idle 200"); check("it sleeps when nothing does", wait(lambda: "suspend" in said(), 8), said()); time.sleep(2); check("and is told so once", said().count("suspend") == 1, said())
type_text("a"); wait(lambda: lock()["dark"] == "false"); (unlock() if locked() else calm())

# --- The computer sleeps
settings(displayOff=10, displayOffOnBattery=4, askAfter=5)
fake("log.clear()"); fake("login.PrepareForSleep(True)"); check("sleep waits until it is locked", wait(lambda: "let" in said()) and locked() and lock()["cover"] == "1.00", (said(), lock())); check("the desktop is gone by then", desktop_seen() == 0, None)
fake("login.PrepareForSleep(False)"); check("afterwards it is ready for the next time", wait(lambda: "hold sleep delay" in said()), said()); check("and asks", ready(), lock())
fake("session.Unlock()"); time.sleep(0.5); check("nobody else can unlock it", locked(), lock()); check("but with the password", unlock(), lock())
fake("session.Lock()"); check("the system can lock it", wait(locked), lock()); ready(); unlock()

# --- Again while it opens
lock_now(); type_text("larkspur"); key(e.KEY_ENTER); wait(lambda: not locked()); key(e.KEY_LEFTCTRL, e.KEY_LEFTMETA, e.KEY_Q); check("it can be locked again at once", wait(locked) and ready() and desktop_seen() == 0, lock()); calm()
check("the field is empty and works", wait(lambda: Atspi.Text.get_character_count(field()) == 0) and unlock(), lock()); calm()

# --- Log out, last
key(e.KEY_LEFTMETA, SHIFT, e.KEY_Q); check("Shift-Command-Q asks", wait(lambda: any("log out" in t for w in window_names() for t in text_of(w)) or any("log out" in n for n in window_names())), window_names()); calm(); shot("11-log-out")
key(e.KEY_ESC); check("and may be taken back", wait(lambda: not any("log out" in n for n in window_names())), window_names())
key(e.KEY_LEFTMETA, SHIFT, e.KEY_Q); time.sleep(0.8); key(e.KEY_ENTER)
def running(): return subprocess.run(["systemctl", "--user", "is-active", "larkspur"], capture_output=True, text=True).stdout.strip() == "active"
check("then apps quit and the session ends", wait(lambda: not running(), 10), None)
finish()
