#!/usr/bin/env python3
"""Alarms that wake a sleeping computer: Clock tells the system service, which
holds a timer of the kind that wakes the computer; while it rings, the computer
stays awake and the displays come on. SHELL_BAR=1 APP="sleep infinity".
The computer itself is not put to sleep: the timer is looked at in the kernel."""
import datetime, json, re
from app_rig import *
app = App("Clock", "Clock", "/tmp/clock-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home + "/.config/larkspur")
app.env.update(LANG="en_US.UTF-8"); FILE = app.home + "/.config/larkspur/clock.json"; EPOCH = 978307200
service = lambda *a: subprocess.run(["systemctl", "--user", *a, "larkspur-clock"], stderr=subprocess.DEVNULL)
service("stop"); service("mask", "--runtime"); atexit.register(service, "unmask", "--runtime")
SRC = os.path.expanduser("~/larkspur/image/wake")
def sudo(*a): return subprocess.run(["sudo", *a], capture_output=True, text=True)

# --- The service, as the package puts it there, with the program of this build.
for f, to in [("larkspur-wake.service", "/etc/systemd/system/larkspur-wake.service"), ("org.larkspur.Wake1.service", "/usr/share/dbus-1/system-services/org.larkspur.Wake1.service"),
              ("org.larkspur.Wake1.conf", "/usr/share/dbus-1/system.d/org.larkspur.Wake1.conf"), ("larkspur-wake.sysusers", "/usr/lib/sysusers.d/larkspur-wake.conf")]:
    sudo("install", "-Dm644", f"{SRC}/{f}", to)
sudo("mkdir", "-p", "/etc/systemd/system/larkspur-wake.service.d")
sudo("sh", "-c", "printf '[Service]\\nExecStart=\\nExecStart=/opt/larkspur/bin/larkspur-wake\\n' >/etc/systemd/system/larkspur-wake.service.d/build.conf")
# The session of this test is reached over SSH, which polkit counts as away from the computer. One that
# sits at it may keep the computer awake; so may this user, for the time of the test.
RULE = "/etc/polkit-1/rules.d/49-larkspur-wake-test.rules"
sudo("sh", "-c", f"""printf '%s\\n' 'polkit.addRule(function (action, subject) {{ if (action.id.indexOf("org.freedesktop.login1.inhibit-block-") == 0 && subject.user == "{os.environ.get("USER", "dev")}") return polkit.Result.YES; }});' >{RULE}""")
atexit.register(sudo, "rm", "-f", RULE)
sudo("systemd-sysusers", "larkspur-wake.conf"); sudo("systemctl", "daemon-reload"); sudo("systemctl", "reload", "dbus"); sudo("systemctl", "stop", "larkspur-wake"); time.sleep(0.5)

def prop(name):
    out = subprocess.run(["busctl", "--system", "get-property", "org.larkspur.Wake1", "/org/larkspur/Wake1", "org.larkspur.Wake1", name], capture_output=True, text=True).stdout.split()
    return out[1] if len(out) == 2 else None
def pid(): return subprocess.run(["pidof", "larkspur-wake"], capture_output=True, text=True).stdout.strip()
def timer():
    """The clock and when, in seconds from now, of the timer the service holds."""
    p = pid()
    for fd in sudo("ls", f"/proc/{p}/fdinfo").stdout.split():
        info = sudo("cat", f"/proc/{p}/fdinfo/{fd}").stdout
        if "clockid:" in info:
            value = re.search(r"it_value: \((\d+), (\d+)\)", info)
            return int(re.search(r"clockid: (\d+)", info).group(1)), (int(value.group(1)) + int(value.group(2)) / 1e9) if value else None
    return None, None
def stored():
    try: return json.load(open(FILE))
    except (OSError, ValueError): return {}
def change(**new):
    s = stored(); s.update(new); open(FILE + ".new", "w").write(json.dumps(s)); os.rename(FILE + ".new", FILE)
def inhibitors(): return sudo("systemd-inhibit", "--list", "--no-pager").stdout
def lock(): return mdbg.send("lock")
def notices(): return [n.get_name() for a in children(Atspi.get_desktop(0)) if a.get_name() not in app.names for w in children(a) for n in everything(w) if n.get_name()]
def answer(name):
    found = [n for a in children(Atspi.get_desktop(0)) if a.get_name() not in app.names for w in children(a) for n in everything(w) if n.get_name() == name and role(n) in BUTTON]
    check(f"the banner has {name}", found, steady(notices)()); found and found[-1].do_action(0); pump(0.5)

# An alarm two hours from now, on the hour of the clock here.
at = datetime.datetime.now().replace(second=0, microsecond=0) + datetime.timedelta(hours=2)
alarm = {"id": "morning", "hour": at.hour, "minute": at.minute, "days": [], "label": "Morning", "sound": "", "canSnooze": True, "isOn": True, "since": time.time() - EPOCH}
change(alarms=[alarm])
run = app.launch("--background")
check("Clock tells the system", wait(lambda: prop("Next") == str(int(at.timestamp())), 12), (prop("Next"), int(at.timestamp())))
check("which can wake the computer", prop("WakesComputer") == "true", prop("WakesComputer"))
check("it runs as its own user", subprocess.run(["ps", "-o", "user=", "-p", pid()], capture_output=True, text=True).stdout.strip() == "larkspur-wake")
caps = next((l.split()[1] for l in sudo("cat", f"/proc/{pid()}/status").stdout.splitlines() if l.startswith("CapEff")), "")
check("with nothing but waking the computer", int(caps or "0", 16) == 1 << 35, caps)
clock, left = timer()
check("its timer wakes a sleeping computer", clock == 8, clock)  # CLOCK_REALTIME_ALARM
check("a little before the alarm", left is not None and abs(left - (at.timestamp() - 20 - time.time())) < 5, (left, at.timestamp() - 20 - time.time()))

change(alarms=[{**alarm, "isOn": False}])
check("an alarm that is off does not wake it", wait(lambda: prop("Next") == "0", 8), prop("Next"))
# Its timer is disarmed then. The kernel can't show that: for timers of this clock it keeps telling the
# time they were set for (alarm_init does not clear it), so Next is what tells.
change(alarms=[alarm]); wait(lambda: prop("Next") == str(int(at.timestamp())), 8)
run.kill(); run.wait()
check("when Clock is gone, its alarms are too", wait(lambda: prop("Next") == "0", 8), prop("Next"))

# --- Ringing while the displays rest
run = app.launch("--background"); wait(lambda: prop("Next") == str(int(at.timestamp())), 10)
mdbg.send("idle 100000")
check("the displays rest", wait(lambda: "dark=true" in lock(), 15), lock())
now = time.time() - EPOCH; change(timers=[{"id": "tea", "seconds": 6, "label": "Tea", "ends": now + 6, "left": 6}])
check("the timer is in the system too", wait(lambda: prop("Next") == str(int(now + EPOCH + 6 + 0.999)), 6), (prop("Next"), now + EPOCH + 6))
check("when it rings, the displays come on", wait(lambda: "dark=false" in lock(), 15), lock())
check("and the computer stays awake", wait(lambda: "An alarm is ringing" in inhibitors(), 5), inhibitors())
settle(); pump(0.3); shot("1-rings")
answer("Stop")
check("until it is stopped", wait(lambda: "An alarm is ringing" not in inhibitors(), 6), inhibitors())
check("then the alarm in the morning is next again", wait(lambda: prop("Next") == str(int(at.timestamp())), 6), prop("Next"))

change(alarms=[], timers=[]); check("with nothing to wait for it ends", wait(lambda: run.poll() is not None, 10), run.poll())
check("and the system forgets", wait(lambda: prop("Next") == "0", 6), prop("Next"))
check("nothing crashed", not app.crashed(), app.crashed())
log = sudo("journalctl", "-u", "larkspur-wake", "--since", "-10min", "--no-pager").stdout
check("the service went well", "cannot" not in log and "error" not in log.lower(), log[-500:])
finish()
