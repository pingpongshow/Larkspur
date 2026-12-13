#!/usr/bin/env python3
"""Logging in, locking and logging out with everything real: greetd, PAM, logind, polkit and the
accounts service. Runs as root on the USB test system, whose user "larkspur" has the password
"larkspur". Restarts the desktop several times; everything is as before after a restart.
  sudo python3 real_login_test.py OUTPUT-FOLDER [PATIENCE]   PATIENCE is larger on slow computers"""
import os, pwd, subprocess, sys, time
os.environ.setdefault("XDG_RUNTIME_DIR", "/run/user/1000")
from evdev import UInput, ecodes as e
import mdbg
OUT = sys.argv[1]; PATIENCE = float(sys.argv[2]) if len(sys.argv) > 2 else 1; os.makedirs(OUT, exist_ok=True)
USER = "larkspur"; failures = 0
def sh(command): return subprocess.run(["bash", "-c", command], capture_output=True, text=True).stdout.strip()
def check(name, ok, detail=""):
    global failures; failures += not ok; print(f"{'PASS' if ok else 'FAIL'}  {name}  {'' if ok else detail}", flush=True); return ok
def wait(condition, timeout=20):
    end = time.time() + timeout * PATIENCE
    while time.time() < end:
        try:
            if condition(): return True
        except (OSError, KeyError, ValueError, IndexError): pass
        time.sleep(0.2)
    return False
def at(user): mdbg.RUNTIME = f"/run/user/{pwd.getpwnam(user).pw_uid}"
def lock(): return dict(p.split("=") for p in mdbg.send("lock").split())
def shot(name): mdbg.shot(f"{OUT}/{name}.png")
def sessions():
    """Kind, kind of screen and user of each session at the PC itself."""
    out = []
    for id in sh("loginctl list-sessions --no-legend | awk '{print $1}'").split():
        v = dict(l.split("=", 1) for l in sh(f"loginctl show-session {id} -p Class -p Type -p Name -p Seat -p State -p LockedHint").splitlines())
        if v.get("Seat") and v["State"] != "closing": out.append(v)
    return out
def has(kind, user): return any(s["Class"] == kind and s["Name"] == user and s["Type"] == "wayland" for s in sessions())
os.makedirs("/run/larkspur", exist_ok=True); open("/run/larkspur/greeter.env", "w").write("LARKSPUR_DEBUG=1\n"); sh("systemctl stop larkspur-keep 2>/dev/null")
keyboard = UInput({e.EV_KEY: list(range(1, 128))}, name="larkspur-test-keyboard"); time.sleep(2 * PATIENCE ** 0.5)
def key(*keys):
    for k in keys: keyboard.write(e.EV_KEY, k, 1); keyboard.syn(); time.sleep(0.03)
    for k in reversed(keys): keyboard.write(e.EV_KEY, k, 0); keyboard.syn(); time.sleep(0.03)
def type_text(text):
    for c in text: key(getattr(e, "KEY_" + c.upper()))
    time.sleep(0.3 * PATIENCE)
def enter(password): type_text(password); key(e.KEY_ENTER)
def desktop(): at(USER); return wait(lambda: has("user", USER) and lock()["locked"] == "false", 40)
def greeter(): at("_greetd"); return wait(lambda: has("greeter", "_greetd") and lock()["login"] == "true" and lock()["shown"] == "1.00", 40)

check("it logs in by itself at the start", desktop(), sessions()); time.sleep(3 * PATIENCE); shot("1-desktop")
check("the session is a real one", "larkspur-server" in sh(f"ps -u {USER} -o comm=") and sh(f"systemctl --user -M {USER}@ is-active larkspur-session.target") == "active", sh(f"ps -u {USER} -o comm="))

# --- The lock screen, with PAM
key(e.KEY_LEFTCTRL, e.KEY_LEFTMETA, e.KEY_Q); check("it locks", wait(lambda: lock()["locked"] == "true" and lock()["shown"] == "1.00"), lock()); time.sleep(PATIENCE); shot("2-locked")
check("logind knows", wait(lambda: any(s["LockedHint"] == "yes" for s in sessions())), sessions())
enter("wrong"); time.sleep(5 * PATIENCE ** 0.5); check("the system refuses a wrong password", lock()["locked"] == "true", lock()); shot("3-wrong")
enter("larkspur"); check("and takes the right one", wait(lambda: lock()["locked"] == "false" and lock()["cover"] == "0.00"), (lock(), sh("journalctl -b -o cat -n 8 -t unix_chkpwd -t Login"))); check("logind knows that too", wait(lambda: any(s["Class"] == "user" and s["LockedHint"] == "no" for s in sessions())), sessions())
sh("loginctl lock-sessions"); check("logind can lock it", wait(lambda: lock()["locked"] == "true" and lock()["shown"] == "1.00"), lock()); sh("loginctl unlock-sessions"); time.sleep(PATIENCE); check("but not open it", lock()["locked"] == "true", lock()); enter("larkspur"); wait(lambda: lock()["locked"] == "false")

# --- Our password dialog, with polkit
before = len(mdbg.send("windows").splitlines())
ask = subprocess.Popen(["systemd-run", "--user", "-M", f"{USER}@", "--quiet", "--wait", "timedatectl", "set-timezone", "Asia/Tokyo"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
check("polkit asks through our dialog", wait(lambda: len(mdbg.send("windows").splitlines()) > before, 15), mdbg.send("focus")); time.sleep(2 * PATIENCE); shot("4-polkit"); enter("larkspur")
check("the right password allows it", wait(lambda: "Tokyo" in sh("readlink /etc/localtime")), sh("readlink /etc/localtime")); ask.wait(); sh("timedatectl set-timezone UTC")

# --- Log out, and in again
key(e.KEY_LEFTMETA, e.KEY_LEFTSHIFT, e.KEY_Q); time.sleep(3 * PATIENCE); shot("5-log-out"); key(e.KEY_ENTER)
check("logging out leads to the login screen", greeter(), sessions()); time.sleep(2 * PATIENCE); shot("6-login"); check("nobody is logged in", not has("user", USER), sessions())
enter("wrong"); time.sleep(6 * PATIENCE ** 0.5); check("a wrong password does not log in", lock()["login"] == "true" and not has("user", USER), sessions()); shot("7-login-wrong")
enter("larkspur"); check("the right one does", desktop(), (sessions(), sh("journalctl -b -o cat -n 12 -t larkspur-login -t greetd"))); time.sleep(3 * PATIENCE); shot("8-again")
check("with a service manager and sound", sh(f"systemctl --user -M {USER}@ is-active larkspur-session.target") == "active" and wait(lambda: "pipewire" in sh(f"ps -u {USER} -o comm=")), None)

# --- The window server fails
sh(f"pkill -9 -u {USER} -x larkspur-server"); check("if the window server is killed, the login screen comes", greeter(), sessions()); shot("9-failed")
sh("pkill -9 -u _greetd -x larkspur-server"); time.sleep(2 * PATIENCE); check("and that comes back too", greeter(), sessions())

# --- Without logging in by itself
os.rename("/etc/larkspur/automatic-login", "/etc/larkspur/automatic-login.off"); sh("systemctl restart larkspur"); time.sleep(3)
check("without automatic login it asks at the start", greeter() and not has("user", USER), sessions())
sh("/usr/lib/larkspur/bin/larkspur-automatic-login nobody-like-this"); check("nobody unknown can be chosen", not os.path.exists("/etc/larkspur/automatic-login"), None)
sh(f"/usr/lib/larkspur/bin/larkspur-automatic-login {USER}"); os.path.exists("/etc/larkspur/automatic-login.off") and os.remove("/etc/larkspur/automatic-login.off"); sh("systemctl restart larkspur"); time.sleep(3); check("and with it, it does not", desktop(), sessions())
keyboard.close(); print("ALL PASSED" if not failures else f"{failures} FAILED"); sys.exit(failures > 0)
