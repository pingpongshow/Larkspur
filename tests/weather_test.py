#!/usr/bin/env python3
"""The weather in the menu bar, with a service that is only pretended. Needs SHELL_BAR=1 STATUS=1."""
import json, os
from status_rig import *
LOG, FILE = "/tmp/shell/weather.log", "/tmp/shell/config/larkspur/weather.json"
BAR = "/tmp/shell/config/larkspur/menu-bar.json"
def asked(): return open(LOG).read().splitlines() if os.path.exists(LOG) else []
def texts(): return " | ".join(filter(None, (n.get_name() for n in inside("Weather"))))
def kept(): return [p["region"] for p in json.load(open(FILE))["places"]] if os.path.exists(FILE) else []
def open_part(): press_part("Weather"); wait(lambda: "Weather" in window_names()); calm()

wait(lambda: part("Wi-Fi")); calm(); check("it is not there unless wanted", not part("Weather"), list(parts()))
with open(BAR + ".new", "w") as f: json.dump({"shown": {"weather": True}}, f)
os.rename(BAR + ".new", BAR); check("it joins the bar", wait(lambda: part("Weather")), list(parts())); time.sleep(1); check("nothing is asked before there is a place", asked() == [], asked())
open_part(); shot("1-first"); check("it says what it would send", "Open-Meteo" in texts() and "nothing is sent" in texts(), texts()); check("a place can be typed", find("City", "Weather"))
type_text("spri"); check("it finds places", wait(lambda: buttons("Weather").count("Springfield") == 2, 6), buttons("Weather")); calm(); shot("2-found")
check("in one go, not for each letter", len(asked()) <= 2, asked())
press_button("Springfield", "Weather"); check("the first one is chosen", wait(lambda: kept() == ["Illinois"]), kept())
check("the weather there", wait(lambda: "Partly Cloudy" in texts(), 6), texts()); check("and a warning", "Severe Thunderstorm Watch" in texts(), texts()); calm(); shot("3-weather")
check("and in the bar", "Springfield" in part_note("Weather") and "°" in part_note("Weather"), part_note("Weather"))
check("it tells nothing about the computer", all(line.endswith(" Larkspur") for line in asked()) and all("latitude=39.80&longitude=-89.64" in l for l in asked() if "forecast" in l), asked())
before = part_note("Weather"); press_button("Use °C" if "Use °C" in buttons("Weather") else "Use °F", "Weather"); check("the other unit", wait(lambda: part_note("Weather") != before), part_note("Weather"))
press_button("Add Place…", "Weather"); wait(lambda: find("City", "Weather")); calm(); type_text("paris"); wait(lambda: "Paris" in buttons("Weather"), 6); press_button("Paris", "Weather"); check("a second place", wait(lambda: kept() == ["Illinois", "Île-de-France"]), kept())
check("is shown at once", wait(lambda: "Paris, Rain" in texts(), 6), texts()); check("beside the first", "Springfield" in buttons("Weather"), buttons("Weather")); calm(); shot("4-two")
check("the bar keeps the first", "Springfield" in part_note("Weather"), part_note("Weather"))
key(e.KEY_ESC); check("Escape closes it", wait(lambda: "Weather" not in window_names()))
open_part(); press_button("Open Weather", "Weather"); check("its app opens", wait(lambda: any("Weather" in line for line in mdbg.send("windows").splitlines()), 15), mdbg.send("windows")); calm(); shot("5-app"); finish()
