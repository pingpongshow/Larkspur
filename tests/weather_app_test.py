#!/usr/bin/env python3
"""The Weather app: places, all that is told about them, units and menus, with a service that is only pretended. SHELL_BAR=1."""
import json, sys
from app_rig import *
app = App("Weather", "Weather", "/tmp/weather-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home + "/.config/larkspur"); os.makedirs("/tmp/shell", exist_ok=True)
LOG2, FILE = "/tmp/shell/weather.log", app.home + "/.config/larkspur/weather.json"
if os.path.exists(LOG2): os.remove(LOG2)
server = subprocess.Popen([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "apps/fake_weather.py"), "8766"]); atexit.register(server.kill)
app.env.update(LANG="en_US.UTF-8", LARKSPUR_WEATHER="http://127.0.0.1:8766")
open(app.home + "/.config/larkspur/region.json", "w").write(json.dumps({"region": "US"}))
wheel = UInput({e.EV_KEY: [e.BTN_LEFT, e.BTN_RIGHT, e.BTN_MIDDLE], e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL]}, name="larkspur-test-wheel")
def asked(): return open(LOG2).read().splitlines() if os.path.exists(LOG2) else []
def kept(): return [p["name"] + " " + p["region"] for p in json.load(open(FILE))["places"]] if os.path.exists(FILE) else []
def texts(part): return [t for t in steady(app.said)() if part in t]
def sees(name, part, time=6): check(name, wait(lambda: texts(part), time), [t[:70] for t in steady(app.said)()])
def add(text, name):
    key(CMD, e.KEY_N); type_text(text); check(f"finds {name}", wait(lambda: app.nodes(name, BUTTON), 6), app.said()); app.press(name)

app.launch(); check("it starts", wait(lambda: app.has("Weather"), 12), app.said()); settle(); pump(0.4); shot("1-first"); sees("it says what it would send", "Before that, nothing is sent"); check("and sends nothing", asked() == [], asked())
type_text("spri"); check("it finds places", wait(lambda: len(texts("Add Springfield")) == 2, 6), app.said()); check("not for each letter", len(asked()) <= 2, asked()); settle(); shot("2-found")
app.press("Add Springfield, Illinois, United States"); sees("the weather there", "Springfield, 71°, Partly Cloudy"); check("kept", wait(lambda: kept() == ["Springfield Illinois"]), kept()); settle(); pump(0.4); shot("3-weather")
for name, part in (("a warning", "Severe Thunderstorm Watch"), ("the hours", "Now: Partly Cloudy, 71°"), ("with the sun", "Sunset"), ("the days", "Today: "), ("how it feels", "Feels Like: 63°"), ("the sun's strength", "UV Index: 4, Moderate, Up to 6 today."), ("the wind", "Wind: 11 mph, from the southwest"), ("the pressure", "Pressure: 29.99 inHg"), ("the air", "Air Quality: 58, Moderate"), ("rain", "Rain and Snow: 0.09 in"), ("who tells it", "Weather data by Open-Meteo.com"), ("the moon", "% lit")): sees(name, part, 2)
check("ten days", texts("Today: ")[0].count(";") == 9, texts("Today: ")); check("it tells nothing about the computer", all(l.endswith(" Larkspur") for l in asked()), asked()); check("and the place only roughly", all("latitude=39.80&longitude=-89.64" in l for l in asked() if "/forecast" in l or "air" in l), asked())
move(640, 500); [ (wheel.write(e.EV_REL, e.REL_WHEEL, 1), wheel.syn(), time.sleep(0.03)) for _ in range(14) ]; settle(); pump(0.5); shot("4-below")
add("spri", "Add Springfield, Oregon, United States"); sees("a clear night there", "Springfield, 48°, Clear"); settle(); pump(0.4); shot("5-night"); add("pari", "Add Paris, Île-de-France, France"); sees("rain there", "Paris, 48°, Rain"); settle(); pump(0.4); shot("6-rain"); add("oslo", "Add Oslo, Norway"); sees("snow there", "Oslo, 48°, Snow"); settle(); pump(0.4); shot("7-snow")
check("the first one stays first", kept()[0] == "Springfield Illinois" and len(kept()) == 4, kept()); key(CMD, e.KEY_1); sees("a key for each", "Springfield, 71°, Partly Cloudy");
app.press(texts("Paris, ")[0]); sees("a click chooses", "Paris, 48°, Rain"); key(e.KEY_DOWN); sees("the arrow keys go on", "Oslo, 48°, Snow")
s = json.load(open(FILE)); s["unit"] = "celsius"; open(FILE + ".new", "w").write(json.dumps(s)); os.rename(FILE + ".new", FILE); sees("in Celsius", "Oslo, 9°, Snow")
s = json.load(open(FILE)); s["speed"], s["pressure"] = "knots", "hectopascals"; open(FILE + ".new", "w").write(json.dumps(s)); os.rename(FILE + ".new", FILE); key(CMD, e.KEY_1)
sees("the wind in another unit", "Wind: 10 kn, from the southwest"); sees("and the pressure", "Pressure: 1,016 hPa")
key(CMD, e.KEY_W); check("the window closes", wait(lambda: not app.frames())); server.kill(); server.wait(); app.launch(); check("without an answer it says so", wait(lambda: app.has("No Weather Right Now"), 12), app.said()); settle(); shot("8-offline"); check("nothing crashed", not app.crashed(), app.crashed()); finish()
