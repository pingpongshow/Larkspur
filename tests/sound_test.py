#!/usr/bin/env python3
"""Sounds, as they come out of the sound system. Expects the shell with an empty session."""
import json, os, signal, subprocess
import numpy as np
from settings_rig import *
FILE = "/tmp/shell/config/larkspur/sound.json"; RATE = 48000
def chosen(): return json.load(open(FILE))
def kept(test): return wait(lambda: test(chosen()), 3)
def write(**values):
    with open(FILE + ".new", "w") as f: json.dump(values, f)
    os.rename(FILE + ".new", FILE); time.sleep(0.5)
def node(title, role=None): return next(n for n in everything(shell()) if n.get_name() == title and (not role or n.get_role_name() == role))

class Recorder:
    """What one would hear."""
    def __enter__(self):
        self.p = subprocess.Popen(["pw-record", "-P", "{ stream.capture.sink = true }", "--rate", str(RATE), "--channels", "2", "--format", "s16", "/tmp/heard.wav"], stderr=subprocess.DEVNULL)
        time.sleep(0.6); return self
    def __exit__(self, *_): self.p.send_signal(signal.SIGINT); self.p.wait()
def heard(action, seconds=1.6):
    """Level in dB, and the strongest frequency."""
    with Recorder(): action(); time.sleep(seconds)
    x = np.frombuffer(open("/tmp/heard.wav", "rb").read()[44:], "<i2").astype(float).reshape(-1, 2).mean(1) / 32768
    size = RATE // 10; power = [np.sqrt((x[i:i + size] ** 2).mean()) for i in range(0, max(1, len(x) - size), size)]
    level = 20 * np.log10(max(power, default=0) + 1e-6); s = np.abs(np.fft.rfft(x)); s[:20] = 0
    return round(level, 1), round(float(np.argmax(s)) * RATE / len(x))
LOUD, SILENT = lambda h: h[0] > -50, lambda h: h[0] < -70

subprocess.run(["systemctl", "--user", "start", "pipewire", "pipewire-pulse", "wireplumber"], check=True); time.sleep(1.5)
h = heard(lambda: None); check("it is quiet first", SILENT(h), h)

# --- An alert, asked for by Linux apps in two ways
def bell(): subprocess.run(["python3", "-c", "import gi; gi.require_version('Gtk', '3.0'); gi.require_version('Gdk', '3.0'); from gi.repository import Gdk, Gtk; Gtk.init(); d = Gdk.Display.get_default(); d.beep(); d.sync()"], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display(), "GDK_BACKEND": "wayland"})
bell(); time.sleep(1.5); h = heard(bell, 2.5); check("a GTK app can beep", LOUD(h) and near((h[1],), (1175,), 40) or near((h[1],), (880,), 40), h)

# --- The page
start_settings("sound"); check("the page opens", wait(lambda: settings_node("Alert volume"))); click(*spot("Petal", "list item")); settle(); time.sleep(0.6); shot("1-window")
h = heard(lambda: key(e.KEY_DOWN)); picked = chosen()["alert"]; check("choosing an alert plays it", LOUD(h) and picked == "Tower", (h, picked))
for name, hz in (("Tower", 587), ("Chime", 1480)):
    write(alert=name); h = heard(bell); check(f"{name} sounds", LOUD(h) and near((h[1],), (hz,), 12), h)
write(alert="Tower", alertVolume=1.0); loud = heard(bell)[0]; write(alert="Tower", alertVolume=0.25); low = heard(bell)[0]
check("the volume of alerts", near((loud - low,), (24,), 2), (loud, low))
write(alert="Tower", alertVolume=0); h = heard(bell); check("and none at all", SILENT(h), h); write(alert="Petal")

h = heard(lambda: write(alert="Chime")); check("a change from elsewhere is not played", SILENT(h), h)
write(alert="Petal")

# --- What nobody can do
h = heard(lambda: key(e.KEY_LEFTMETA, e.KEY_J)); check("a shortcut that nothing has beeps", LOUD(h), h)

# --- The trash
def empty(): os.makedirs(TRASH + "/files", exist_ok=True); os.makedirs(TRASH + "/info", exist_ok=True); open(f"{TRASH}/files/a", "w").close(); time.sleep(3.2); right("Trash"); choose("Empty Trash"); time.sleep(0.4); node("Empty Trash").do_action(0)
h = heard(empty); check("emptying the trash", LOUD(h), h)
write(effects=False); h = heard(empty); check("but not without effects", SILENT(h), h); check("Linux apps know it too", subprocess.run(["gsettings", "get", "org.gnome.desktop.sound", "event-sounds"], capture_output=True, text=True).stdout.strip() == "false")
write(effects=True); time.sleep(0.5); check("and that they are on again", subprocess.run(["gsettings", "get", "org.gnome.desktop.sound", "event-sounds"], capture_output=True, text=True).stdout.strip() == "true")
check("without sound, nothing hangs", (subprocess.run(["systemctl", "--user", "stop", "pipewire-pulse.socket", "pipewire-pulse", "pipewire.socket", "pipewire", "wireplumber"]), bell(), time.sleep(0.5), wait(lambda: settings_node("Alert volume")))[-1])
# It tries again every two seconds. That must not become more and more work.
def work():
    pid = subprocess.run(["pgrep", "-xn", "larkspur-shell"], capture_output=True, text=True).stdout.strip(); f = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split(); return (int(f[11]) + int(f[12])) / 100
time.sleep(20); before = work(); time.sleep(10); used = work() - before; check("nor does looking for it cost more and more", used < 1, used)
subprocess.run(["systemctl", "--user", "start", "pipewire.socket", "pipewire-pulse.socket", "pipewire", "pipewire-pulse", "wireplumber"]); time.sleep(4); h = heard(bell); check("and it sounds again once there is one", LOUD(h), h)
finish()
