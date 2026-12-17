#!/usr/bin/env python3
"""The Clock: cities, alarms, stopwatch, timers, and ringing without a window. SHELL_BAR=1."""
import json, datetime
from app_rig import *
app = App("Clock", "Clock", "/tmp/clock-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home + "/.config/larkspur")
app.env.update(LANG="en_US.UTF-8"); FILE = app.home + "/.config/larkspur/clock.json"; SWITCH = ("toggle button", "switch"); EPOCH = 978307200
# By itself, not as the service of this computer, which has other settings.
service = lambda *a: subprocess.run(["systemctl", "--user", *a, "larkspur-clock"], stderr=subprocess.DEVNULL)
service("stop"); service("mask", "--runtime"); atexit.register(service, "unmask", "--runtime")
def stored():
    try: return json.load(open(FILE))
    except (OSError, ValueError): return {}
def change(**new):
    """As another program would, all at once."""
    s = stored(); s.update(new); open(FILE + ".new", "w").write(json.dumps(s)); os.rename(FILE + ".new", FILE)
def texts(part): return [t for t in steady(app.said)() if part in t]
def sees(name, part, time=5): check(name, wait(lambda: texts(part), time), steady(app.said)())
def notices(): return [n.get_name() for a in children(Atspi.get_desktop(0)) if a.get_name() not in app.names for w in children(a) for n in everything(w) if n.get_name()]
def rung(text, time=6): return wait(lambda: any(text in n for n in steady(notices)()), time)
def banner_buttons(name): return [n for a in children(Atspi.get_desktop(0)) if a.get_name() not in app.names for w in children(a) for n in everything(w) if n.get_name() == name and role(n) in BUTTON]
def answer(name):
    wait(lambda: banner_buttons(name), 6); found = banner_buttons(name)
    check(f"the banner has {name}", found, steady(notices)()); found and found[-1].do_action(0); pump(0.5)

# --- World clock
run = app.launch(); check("it starts", wait(lambda: app.nodes("World clocks"), 12), app.said()); settle(); pump(0.4); shot("1-world")
sees("a city has its time", "London, "); check("and how far ahead it is", any("hour" in t or "Same" in t for t in texts("Tokyo, ")), texts("Tokyo"))
check("and when the sun rises or sets there", all("Sunrise: " in t or "Sunset: " in t for t in texts("London, ")), texts("London"))
check("above them a map of the world", app.nodes("World map"), app.said())
key(CMD, e.KEY_N); check("cities to choose from", wait(lambda: app.nodes("Cities")), app.said()); type_text("reykja"); settle(); pump(0.3); shot("2-cities"); key(e.KEY_ENTER); sees("one more", "Reykjavík, ")
check("it is kept", wait(lambda: stored().get("cities", [{}])[-1].get("zone") == "Atlantic/Reykjavik"), stored()); app.press("Remove New York"); check("one less", wait(lambda: not texts("New York, ")), app.said())

# --- Alarms
key(CMD, e.KEY_2); check("no alarms yet", wait(lambda: app.has("No Alarms")), app.said()); settle(); shot("3-none")
key(CMD, e.KEY_N); check("a sheet", wait(lambda: app.nodes("Hour")), app.said()); settle(); pump(0.3)
type_text("630"); pump(0.3); app.press("AM", None); app.press("Monday", None); app.press("Wednesday", None); settle(); pump(0.2); shot("4-edit")
check("snoozing can be longer", app.nodes("Snooze Duration")); app.press("Save")
sees("typed as one says it", "6:30"); check("on two days", wait(lambda: stored().get("alarms") and stored()["alarms"][0]["days"] and sorted(stored()["alarms"][0]["days"]) == [2, 4]), stored()); a = stored()["alarms"][0]; check("at half past six in the morning", (a["hour"], a["minute"]) == (6, 30), a)
settle(); pump(0.3); shot("5-alarms"); sw = app.nodes(None, SWITCH); check("with a switch", sw, [(n.get_name(), role(n)) for n in app.nodes()]); sw and sw[0].do_action(0); check("turned off", wait(lambda: stored()["alarms"][0]["isOn"] is False), stored()["alarms"])

# --- It rings
now = time.time() - EPOCH; soon = {"id": "one", "hour": 3, "minute": 0, "days": [], "label": "Wake up", "sound": "", "canSnooze": True, "isOn": False, "since": now, "snoozed": now + 2.5}
change(alarms=stored()["alarms"] + [soon]); check("an alarm rings", rung("Wake up"), notices()); settle(); pump(0.3); shot("6-rings"); answer("Snooze")
sees("it comes again later", "Snoozed until"); check("in nine minutes", 530 < next(a for a in stored()["alarms"] if a["id"] == "one").get("snoozed", 0) - (time.time() - EPOCH) < 545, stored()["alarms"])
app.press(next(t for t in app.said() if t.startswith("Delete Alarm 3:00"))); check("deleted", wait(lambda: len(stored()["alarms"]) == 1), stored()["alarms"])

# --- Stopwatch
key(CMD, e.KEY_3); check("the stopwatch", wait(lambda: app.nodes("Start", BUTTON)), app.said()); key(e.KEY_SPACE); check("Space starts it", wait(lambda: app.nodes("Stop", BUTTON)), app.said()); pump(0.8); app.press("Lap"); pump(0.5); key(CMD, e.KEY_L); pump(0.3); key(CMD, e.KEY_L); pump(0.5); settle(); shot("7-laps")
app.press("Stop"); sees("the laps", "Lap 1"); check("the fastest is marked", texts("fastest"), app.said()); check("and the slowest", texts("slowest"), app.said()); time1 = texts("Lap 4"); pump(0.5); check("it stands still", texts("Lap 4") == time1, (time1, texts("Lap 4"))); shot("8-stopped")
change(analogStopwatch=True); settle(); pump(0.4); shot("8b-analog"); change(analogStopwatch=False); app.press("Reset"); check("back to nothing", wait(lambda: not texts("Lap 1") and app.has("00:00.00")), app.said())

# --- Timers
key(CMD, e.KEY_4); check("the timers", wait(lambda: app.nodes("Minutes")), app.said()); settle(); pump(0.3); shot("9-timers"); type_text("0"); key(e.KEY_RIGHT); type_text("0"); key(e.KEY_RIGHT); type_text("04"); key(e.KEY_ENTER); check("Return starts one", wait(lambda: len(stored().get("timers", [])) == 1), app.said())
key(CMD, e.KEY_N); check("a new one while it runs", wait(lambda: app.nodes("Back to Timers")), app.said()); check("with the one before in Recents", wait(lambda: app.nodes("Start 4 sec")), app.said()); settle(); pump(0.3); shot("9b-new")
app.press("Start"); sees("another one at once", "5 min, ends at")
def in_bar(): return [n.get_description() or "" for a in children(Atspi.get_desktop(0)) if a.get_name() not in app.names for w in children(a) for n in everything(w) if n.get_name() == "Timer" and role(n) in BUTTON]
check("the menu bar counts down", wait(lambda: any(d.startswith("4:5") for d in in_bar()), 5), in_bar()); shot("9c-menu-bar")
app.press("Pause"); sees("and holds it", "5 min, paused"); settle(); pump(0.3); shot("10-running"); check("the short one is over", rung("Timer", 8), notices()); check("with its length", rung("Time is up: 4 sec"), notices())
answer("Repeat"); check("it starts again", wait(lambda: len(stored()["timers"]) == 2), stored()); check("its banner goes", wait(lambda: not banner_buttons("Repeat"), 4))
check("and it is over again", wait(lambda: banner_buttons("Repeat"), 9), notices()); answer("Stop"); check("it is gone", wait(lambda: len(stored()["timers"]) == 1), stored())

# --- Without a window
app.press("Resume"); now = time.time() - EPOCH; change(alarms=[], timers=stored()["timers"] + [{"id": "tea", "seconds": 6, "label": "Tea", "ends": now + 6, "left": 6}])
key(CMD, e.KEY_Q); check("the window closes", wait(lambda: not app.frames())); check("but it goes on", run.poll() is None); check("and rings", rung("Tea", 9), notices()); settle(); pump(0.2); shot("11-no-window"); check("still there for the other timer", run.poll() is None)
answer("Stop"); change(timers=[]); check("with nothing to wait for it ends", wait(lambda: run.poll() is not None, 8), run.poll()); check("well", run.poll() == 0, run.poll())
# What it missed is told, without ringing.
late = time.time() - EPOCH - 3600; change(alarms=[{**soon, "label": "Missed one", "isOn": False, "since": late - 60, "snoozed": late}]); p = app.launch("--background"); check("what was missed is told", rung("Missed one", 12), notices()); check("as such", rung("while the computer was off"), notices()); check("and then it ends", wait(lambda: p.poll() == 0, 12), p.poll())
check("nothing crashed", not app.crashed(), app.crashed()); finish()
