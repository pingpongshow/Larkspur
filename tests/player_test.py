#!/usr/bin/env python3
"""Player: films, their controls, texts and chapters, music, trimming, and the keys of the keyboard. SHELL_BAR=1."""
import glob
from app_rig import *
app = App("Player", "Player", "/tmp/player-home"); shutil.rmtree(app.home, ignore_errors=True)
D = app.home + "/Movies"; os.makedirs(D); app.env.update(LANG="en_US.UTF-8")
def make(name, *a): subprocess.run(["ffmpeg", "-y", "-nostdin", "-loglevel", "error", *a, f"{D}/{name}"], check=True); return f"{D}/{name}"
open(f"{D}/about.txt", "w").write(";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=30\ntitle=Morning\n[CHAPTER]\nTIMEBASE=1/1\nSTART=30\nEND=60\ntitle=Evening\n")
open(f"{D}/Walk.en.srt", "w").write("1\n00:00:00,000 --> 00:00:30,000\nGood morning\n\n2\n00:00:30,000 --> 00:01:00,000\nGood evening\n")
# Red, then blue, with a small clock of brightness in the middle.
walk = make("Walk.mkv", "-f", "lavfi", "-i", "color=red:s=960x540:r=25:d=30", "-f", "lavfi", "-i", "color=blue:s=960x540:r=25:d=30", "-f", "lavfi", "-i", "sine=440:r=48000:d=60", "-i", f"{D}/about.txt",
            "-filter_complex", "[0][1]concat=n=2,format=yuv420p[v]", "-map", "[v]", "-map", "2", "-map_chapters", "3", "-c:v", "libx264", "-preset", "ultrafast", "-g", "50", "-c:a", "aac")
scene = make("Garden.mp4", "-f", "lavfi", "-i", "testsrc2=s=1280x720:r=30:d=20", "-f", "lavfi", "-i", "sine=300:d=20", "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-g", "30", "-c:a", "aac")
song = make("Song.mp3", "-f", "lavfi", "-i", "sine=440:d=20", "-metadata", "title=Quiet River", "-metadata", "artist=Ada Park", "-metadata", "album=Trees")
def mpris(what, *a): return subprocess.run(["busctl", "--user", what, "org.mpris.MediaPlayer2.LarkspurPlayer", "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", *a], env=app.env, capture_output=True, text=True).stdout.strip()
def status(): return mpris("get-property", "PlaybackStatus").split('"')[1] if '"' in mpris("get-property", "PlaybackStatus") else ""
def position(): v = mpris("get-property", "Position").split(); return int(v[1]) / 1e6 if len(v) == 2 else -1
def rect(): return app.frames()[-1][:4]
def colour(x, y): img = shot("look"); return None
from PIL import Image
def pixel(fx, fy, name="look"): shot(name); x, y, w, h = rect(); im = Image.open(f"{OUT}/{name}.png").convert("RGB"); s = im.width / WIDTH; return im.getpixel((int((x + w * fx) * s), int((y + h * fy) * s)))
def red(c): return c[0] > 180 and c[2] < 80
def blue(c): return c[2] > 180 and c[0] < 80
def slider(name="Position"): return app.nodes(name, ("slider",))[-1]
def time_of(): return slider().get_value_iface().get_current_value() if hasattr(slider(), "get_value_iface") else slider().get_current_value()

# Without a file there is a place to open one.
app.launch()
check("the welcome window opens", wait(lambda: app.titles() == ["Player"], 12), app.titles()); settle(); pump(0.5)
check("it offers to open", app.has("Open…", BUTTON) and app.has("Open Address…", BUTTON) and app.has("Nothing yet")); shot("welcome")
app.press("Open Address…"); check("it asks for an address", wait(lambda: app.has("Open an address")), app.said()); shot("address"); settle()
type_text("walk"); pump(0.3); node = [n for n in app.nodes("Open", BUTTON)][-1]
check("which must be one", not node.get_state_set().contains(Atspi.StateType.SENSITIVE)); key(e.KEY_ESC); pump(0.6)

app.launch(walk)
check("a film opens in a window of its own", wait(lambda: app.titles() == ["Walk.mkv"], 12), app.titles()); settle()
x, y, w, h = rect(); check("which has its shape", near((w, h), (960 / SCALE, 540 / SCALE), 1), (w, h))
check("it plays", wait(lambda: status() == "Playing", 5), status())
check("it shows its picture", red(pixel(0.5, 0.4)), pixel(0.5, 0.4)); shot("film")
check("which reaches to its top", red(pixel(0.8, 0.14)), pixel(0.8, 0.14))
a, t = position(), time.time(); time.sleep(1.5); b = position(); check("its time goes on as it should", abs((b - a) - (time.time() - t)) < 0.25, (a, b))
# The controls go when the mouse rests, and come back.
move(x + w * 0.5, y + h * 0.3); pump(0.3); bar = app.place(app.nodes("Pause", BUTTON)[-1]); under = (bar[0] - 190 - x) / w, (bar[1] + 45 - y) / h
shown = pixel(*under); time.sleep(3.6); hidden = pixel(*under)
check("the controls fade after a while", red(hidden) and not (shown[0] > 200 and shown[1] < 30), (shown, hidden)); shot("resting"); check("and the pointer with them", cursor().startswith(("hidden", "none")) or "hidden" in cursor().lower() or cursor() == "None", cursor())
move(x + w * 0.4, y + h * 0.35); move(x + w * 0.45, y + h * 0.4); pump(0.5); check("a move brings both back", pixel(*under) != hidden and cursor() not in ("None", "Hidden"), (pixel(*under), cursor()))
key(e.KEY_SPACE); check("Space pauses", wait(lambda: status() == "Paused"), status()); check("the button says Play", app.has("Play", BUTTON))
pump(0.3); p = position(); key(e.KEY_RIGHT); pump(0.3); q = position(); check("an arrow goes one picture on", 0 < q - p < 0.045, (p, q)); key(e.KEY_RIGHT); pump(0.3); check("and another", abs(position() - q - 0.04) < 0.005, (q, position())); key(e.KEY_LEFT); pump(0.4); check("and back", abs(position() - q) < 0.03, (q, position())); p = position()
app.press("Forward 10 Seconds"); check("10 seconds on", wait(lambda: abs(position() - p - 10) < 0.1), (p, position())); app.press("Back 10 Seconds"); check("and back again", wait(lambda: abs(position() - p) < 0.1), (p, position()))
# The line of time: pointing shows a picture, and sliding goes there.
sx, sy, sw, sh = app.place(slider()); move(sx + sw * 0.8, sy + sh / 2); move(sx + sw * 0.8 + 2, sy + sh / 2); pump(1.2); shot("glimpse")
fx, fy = (sx + sw * 0.8 - x) / w, (sy - 110 - y) / h; check("pointing at a moment shows it", blue(pixel(fx, fy)), pixel(fx, fy))
click(sx + sw * 0.8, sy + sh / 2); check("a click goes there", wait(lambda: 45 < position() < 55), position()); check("and shows it", wait(lambda: blue(pixel(0.5, 0.4))), pixel(0.5, 0.4))
# Texts from the file beside it, and chapters.
app.press("Subtitles"); check("the texts beside the film are there", wait(lambda: len(app.menu_items()) >= 3), [n.get_name() for n in app.menu_items()]); check("with their language", any(n.get_name() == "English" for n in app.menu_items())); pump(0.3); shot("texts-menu")
app.pick(next((n.get_name() for n in app.menu_items() if n.get_name() not in ("Off", "Subtitles", "", "Add from File…")), "?")); pump(0.6); shot("texts")
check("and are shown", any("Good evening" in (n.get_name() or "") + (n.get_description() or "") for n in app.nodes()) or max(pixel(0.5, 0.0 + k / 100)[1] for k in range(55, 99)) > 200)
app.press("More"); app.pick("Chapters"); names = [n.get_name() for n in app.menu_items()]; check("the chapters have their names", any(n.startswith("Morning") for n in names) and any(n.startswith("Evening") for n in names), names)
app.pick(next(n for n in names if n.startswith("Morning"))); check("choosing one goes there", wait(lambda: position() < 0.2), position())
app.press("More"); app.pick("Speed", "2×"); key(e.KEY_SPACE); pump(0.4); a, t = position(), time.time(); time.sleep(1.2); speed = (position() - a) / (time.time() - t); check("twice as fast", 1.7 < speed < 2.3, speed)
app.press("More"); app.pick("Speed", "Normal")
# The system controls it.
mpris("call", "Pause"); check("the system can pause it", wait(lambda: status() == "Paused"), status()); mpris("call", "SetPosition", "ox", mpris("get-property", "Metadata").split('mpris:trackid" o "')[1].split('"')[0], "20000000"); check("and send it elsewhere", wait(lambda: abs(position() - 20) < 0.1), position())
key(e.KEY_UP); key(e.KEY_DOWN); key(e.KEY_DOWN); check("arrows change how loud it is", wait(lambda: 0.89 < app.nodes("Volume", ("slider",))[-1].get_value_iface().get_current_value() < 0.91), app.nodes("Volume", ("slider",))[-1].get_value_iface().get_current_value()); key(e.KEY_UP); key(e.KEY_UP)
# The whole screen, by a double click and by a key.
move(x + w * 0.5, y + h * 0.35); click(x + w * 0.5, y + h * 0.35, 2); check("a double click fills the screen", wait(lambda: rect()[2:4] == (WIDTH, HEIGHT)), rect()); pump(0.8); settle(); shot("full")
key(e.KEY_F); check("F goes back", wait(lambda: rect()[2] == w), rect()); pump(0.8); settle()
drag((x + w * 0.5, y + h * 0.4), (x + w * 0.5 - 60, y + h * 0.4 - 30)); pump(0.5); check("the film can be dragged like a title bar", near(rect()[:2], (x - 60, y - 30), 3), (rect(), (x, y)))
# Trimming writes a new file.
key(CMD, e.KEY_T); check("it can be trimmed", wait(lambda: app.has("Start", ("slider",))), app.said()); pump(1.5); settle(); shot("trim")
start, end = app.nodes("Start", ("slider",))[-1], app.nodes("End", ("slider",))[-1]
sx, sy, sw, sh = app.place(start); ex, ey, ew, eh = app.place(end); full = ex - sx - sw
drag((sx + sw / 2, sy + sh / 2), (sx + sw / 2 + full / 3, sy + sh / 2)); pump(0.3); drag((ex + ew / 2, ey + eh / 2), (ex + ew / 2 - full / 3, ey + eh / 2)); pump(0.6); settle(); shot("trimmed")
a, b = (app.nodes(n, ("slider",))[-1].get_value_iface().get_current_value() for n in ("Start", "End")); check("the handles follow the mouse", abs(a - 20) < 0.6 and abs(b - 40) < 0.6, (a, b))
app.press("Save…"); app.answer_dialog(f"{D}/Short.mkv"); check("the part is saved", wait(lambda: os.path.exists(f"{D}/Short.mkv"), 10), os.listdir(D)); check("and opens", wait(lambda: "Short.mkv" in app.titles(), 8), app.titles())
length = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", f"{D}/Short.mkv"], capture_output=True, text=True).stdout or 0); check("it is as long as chosen", abs(length - (b - a)) < 2.2, (length, b - a))
check("nothing half done is left", not glob.glob(D + "/.*"), glob.glob(D + "/.*")); check("the film itself is as before", os.path.getsize(walk) > 1000)
key(CMD, e.KEY_I); check("it says what it is", wait(lambda: any(t.endswith("Info") for t in app.titles())), app.titles()); pump(0.4); settle(); shot("info"); check("such as its format", any("H.264" in s for s in app.said()), app.said()); key(CMD, e.KEY_W); pump(0.5)
key(CMD, e.KEY_W); pump(0.5); key(CMD, e.KEY_W); check("the windows close", wait(lambda: not app.titles()), app.titles())
# Another size, and only the sound.
app.launch(f"{D}/Short.mkv"); wait(lambda: app.titles() == ["Short.mkv"], 8); settle(); app.press("More"); app.pick("Export As", "480p…"); app.answer_dialog(f"{D}/Small.mp4")
check("it shows how far it is", wait(lambda: app.has("Exporting “Small.mp4”…"), 5), app.said()); shot("export"); check("a smaller film is written", wait(lambda: os.path.exists(f"{D}/Small.mp4"), 60), os.listdir(D))
said = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name,height", "-of", "csv=p=0", f"{D}/Small.mp4"], capture_output=True, text=True).stdout.split(); check("with picture and sound", said[:2] == ["h264,480", "aac"], said)
pump(1.5); settle(); app.press("More"); app.pick("Export As", "Sound Only…"); app.answer_dialog(f"{D}/Only.m4a"); check("the sound alone is written", wait(lambda: os.path.exists(f"{D}/Only.m4a"), 30), os.listdir(D))
# Turned as QuickTime Player turns it, and saved so.
pump(1.5); settle(); x, y, w0, h0 = rect(); click(x + 40, y + h0 / 2); pump(0.5); key(CMD, e.KEY_LEFTSHIFT, e.KEY_R); check("Rotate Right stands the film up", wait(lambda: rect()[3] > rect()[2] and h0 < w0, 4), (w0, h0, rect()))
check("and says it is edited", wait(lambda: app.titles() == ["Short.mkv — Edited"]), app.titles()); pump(0.6); settle(); shot("turned")
key(CMD, e.KEY_S); app.answer_dialog(f"{D}/Turned.mp4"); check("Save writes it turned", wait(lambda: os.path.exists(f"{D}/Turned.mp4"), 60), os.listdir(D))
size = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", f"{D}/Turned.mp4"], capture_output=True, text=True).stdout.strip(); check("upright", size == "540,960", size)
check("and it is no longer edited", wait(lambda: app.titles() == ["Short.mkv"], 4), app.titles())
pump(1.5); settle(); app.press("Close"); check("the window closes after an export", wait(lambda: not app.titles()), app.titles())
# Music has a small window.
app.launch(song); check("music has its title", wait(lambda: app.titles() == ["Quiet River"], 8), app.titles()); settle(); pump(0.5); shot("music")
check("and its artist", any("Ada Park — Trees" in s for s in app.said()), app.said()); check("the system knows it", "Quiet River" in mpris("get-property", "Metadata") and "Ada Park" in mpris("get-property", "Metadata"), mpris("get-property", "Metadata"))
key(CMD, e.KEY_T); check("music can be trimmed too", wait(lambda: app.has("Start", ("slider",)))); pump(1); settle(); shot("music-trim"); app.press("Cancel"); check("or not", wait(lambda: not app.has("Start", ("slider",)))); pump(0.3)
key(CMD, e.KEY_W); check("then it is silent", wait(lambda: status() in ("Stopped", "")), status())
# A film of everything, for the eye; and where one stopped.
app.launch(scene); check("another film", wait(lambda: app.titles() == ["Garden.mp4"], 8), app.titles()); settle(); x, y, w, h = rect(); move(x + w / 2, y + h / 2); move(x + w / 2 + 5, y + h / 2); pump(1); shot("garden"); key(CMD, e.KEY_W); pump(0.5)
open(f"{D}/no.mp4", "w").write("no film"); app.launch(f"{D}/no.mp4"); check("what is no film is told", wait(lambda: any("can’t be opened" in s for s in app.said()), 8), app.said()); pump(0.3); shot("problem"); key(e.KEY_ENTER); pump(0.4)
app.launch(); check("the last files are offered", wait(lambda: app.has("Garden.mp4"), 8) and app.has("Walk.mkv"), app.said()); settle(); pump(0.8); shot("welcome-again")
check("nothing crashed", not app.crashed(), app.crashed())
finish()
