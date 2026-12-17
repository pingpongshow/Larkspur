#!/usr/bin/env python3
"""Music: albums, artists, songs, playlists, what comes next, editing names, and the keys of the keyboard. SHELL_BAR=1."""
import json, colorsys
from PIL import Image, ImageDraw
from app_rig import *
app = App("Music", "Music", "/tmp/music-home"); shutil.rmtree(app.home, ignore_errors=True)
M = app.home + "/Music"; DATA = app.home + "/.local/share"; app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=app.home + "/.cache")
def run(*a): subprocess.run(["ffmpeg", "-y", "-nostdin", "-loglevel", "error", *a], check=True)
def cover(path, hue, kind):
    im = Image.new("RGB", (600, 600)); d = ImageDraw.Draw(im)
    c = lambda h, s, v: tuple(int(255 * x) for x in colorsys.hsv_to_rgb(h % 1, s, v))
    for y in range(600): d.line((0, y, 600, y), fill=c(hue + y / 4000, 0.55, 0.95 - y / 1100))
    if kind % 3 == 0: d.ellipse((150, 150, 450, 450), fill=c(hue + 0.5, 0.35, 0.98))
    elif kind % 3 == 1: [d.polygon([(0, 600 - 90 * k), (300, 330 - 80 * k), (600, 600 - 90 * k), (600, 600), (0, 600)], fill=c(hue + 0.08 * k, 0.5, 0.45 + 0.15 * k)) for k in (2, 1, 0)]
    else: [d.rectangle((60 + 100 * k, 120 + 40 * (k % 3), 130 + 100 * k, 520), fill=c(hue + 0.4 + k / 20, 0.45, 0.9)) for k in range(5)]
    im.save(path, quality=90)
ALBUMS = [("Quiet River", "Ada Park", 2019, "Folk", ["Morning Boat", "Reeds", "Quiet River", "Under the Bridge"]), ("City of Glass", "The Lanterns", 2021, "Electronic", ["Neon", "Elevator", "Glass", "Last Train"]),
          ("Northern Lights", "Ada Park", 2023, "Folk", ["Aurora", "Snow Road"]), ("Paper Planes", "Bo Lindqvist", 2016, "Jazz", ["Fold", "Glide", "Land"]),
          ("Summer Tape", "Various", 2022, "Pop", ["Beach", "Ice Cream", "Sunburn"]), ("Études", "Clara Voss", 2011, "Classical", ["Étude No. 1", "Étude No. 2"])]
number = 0
for i, (album, artist, year, genre, songs) in enumerate(ALBUMS):
    d = f"{M}/{artist}/{album}"; os.makedirs(d); cover("/tmp/music-cover.jpg", i / 6.0 + 0.02, i)
    for k, title in enumerate(songs):
        number += 1; who = ["Mia", "Noah", "Zoë"][k % 3] if artist == "Various" else artist
        run("-f", "lavfi", "-i", f"sine={220 + number * 20}:d={12 + number % 5}", "-i", "/tmp/music-cover.jpg", "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic", "-b:a", "64k", "-metadata", f"title={title}",
            "-metadata", f"artist={who}", "-metadata", f"album={album}", "-metadata", f"date={year}", "-metadata", f"genre={genre}", "-metadata", f"track={k + 1}", *(["-metadata", "compilation=1"] if artist == "Various" else []), f"{d}/{k + 1:02} {title}.mp3")
def mpris(what, *a): return subprocess.run(["busctl", "--user", what, "org.mpris.MediaPlayer2.LarkspurMusic", "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player", *a], env=app.env, capture_output=True, text=True).stdout.strip()
def status(): v = mpris("get-property", "PlaybackStatus"); return v.split('"')[1] if '"' in v else ""
def about(): return mpris("get-property", "Metadata")
def position(): v = mpris("get-property", "Position").split(); return int(v[1]) / 1e6 if len(v) == 2 else -1
def rows(part="", kinds=("list item", "table row", "row")): return [n for n in steady(app.nodes)(None, kinds) if n.get_name().startswith(part)]
def side(part): return [n for n in steady(app.nodes)() if (n.get_name() or "").startswith(part) and role(n) in ("list item", "radio button", "button", "tree item")][0]
def go(part): side(part).do_action(0); pump(0.5); settle()
def at(n): x, y, w, h = app.place(n); return x + w / 2, y + h / 2
def tile(name): return rows(name, ("list item",))[0]
def picture(name): settle(); pump(0.5); shot(name)
def saved(): pump(0.8); return json.load(open(DATA + "/larkspur/music/playlists.json"))

open(f"{M}/The Lanterns/City of Glass/01 Neon.lrc", "w").write("[ar:The Lanterns]\n[00:00.00]Lights come on along the street\n[00:04.00]Every window hums the beat\n[00:08.00]Neon, neon, keep me here\n")
app.launch(); check("the window opens", wait(lambda: app.titles() == ["Recently Added"], 12), app.titles())
check("the albums are found", wait(lambda: len([a for a in ALBUMS if rows(a[0], ("list item",))]) == 6, 15), app.said()); pump(1); picture("recent")
go("Albums"); click(*at(tile("City of Glass"))); check("a click opens an album", wait(lambda: "City of Glass" in app.titles()), app.titles()); picture("album")
check("with its artist and length", app.has("The Lanterns") and any("4 songs" in s and "Electronic" in s and "2021" in s for s in app.said()), app.said())
app.press("Play"); check("it plays", wait(lambda: status() == "Playing", 6), status()); check("its first song", wait(lambda: '"Neon"' in about()), about()); check("with its cover", "artUrl" in about() and "/.cache/" in about(), about()); pump(0.5); picture("playing")
a = position(); time.sleep(1.2); check("the time goes on", 0.9 < position() - a < 1.6, position() - a)
key(CMD, e.KEY_RIGHT); check("the next one", wait(lambda: '"Elevator"' in about()), about()); key(e.KEY_SPACE); check("Space pauses", wait(lambda: status() == "Paused"), status()); key(e.KEY_SPACE); wait(lambda: status() == "Playing")
key(CMD, e.KEY_LEFT); check("and back", wait(lambda: '"Neon"' in about()), about())
sl = app.nodes("Position", ("slider",))[-1]; x, y, w, h = app.place(sl); click(x + w * 0.86, y + h / 2); check("one song follows the other by itself", wait(lambda: '"Elevator"' in about(), 12), about()); check("without stopping", status() == "Playing", status())
mpris("call", "Next"); check("the system can go on", wait(lambda: '"Glass"' in about()), about())
# What comes next.
app.press("Playing Next"); check("what comes next is shown", wait(lambda: rows("Last Train")), app.said()); picture("next"); key(e.KEY_ESC); pump(0.4)
# Artists and songs.
app.press("The Lanterns"); check("the name leads to the artist", wait(lambda: app.titles() == ["Artists"]), app.titles()); picture("artists")
go("Songs"); check("all songs", wait(lambda: len(rows()) >= 15), len(rows())); picture("songs")
titles = lambda: [n.get_name().split(",")[0] for n in rows()]
t = titles(); check("by name", t.index("Aurora") < t.index("Beach") < t.index("Reeds"), t)
key(CMD, e.KEY_F); type_text("ada ri"); check("the search finds by several words", wait(lambda: 0 < len(rows()) <= 5), titles()); picture("search"); key(e.KEY_ESC); pump(0.6)
# A playlist, filled by dragging and from a menu.
key(CMD, e.KEY_N); wait(lambda: app.has("New Playlist")); pump(0.4); type_text("Evening"); key(e.KEY_ENTER); check("a playlist is made", wait(lambda: app.titles() == ["Evening"]), app.titles()); picture("empty-list")
go("Songs"); target = side("Evening")
for name in ("Aurora", "Beach", "Fold"): drag(at(rows(name)[0]), at(target)); pump(0.5)
check("songs can be dragged there", wait(lambda: [p.rsplit("/", 1)[1][3:-4] for p in saved()["playlists"][0]["songs"]] == ["Aurora", "Beach", "Fold"], 5), saved())
go("Evening"); picture("list"); r = rows("Fold")[0]; x, y, w, h = app.place(rows("Aurora")[0]); fx, fy, fw, fh = app.place(r); drag((fx + 120, fy + fh / 2), (x + 120, y + 4))
check("the order changes by dragging", wait(lambda: [p.rsplit("/", 1)[1][3:-4] for p in saved()["playlists"][0]["songs"]] == ["Fold", "Aurora", "Beach"], 5), saved())
click(*at(rows("Beach")[0])); key(e.KEY_BACKSPACE); check("Delete takes a song out", wait(lambda: len(saved()["playlists"][0]["songs"]) == 2, 4), saved())
click(*at(rows("Aurora")[0])); right_click(); app.pick("Add to Favorites"); check("a song can be a favourite", wait(lambda: any(v.get("isLoved") for v in saved()["notes"].values())), saved()); go("Favorites"); check("which are together", wait(lambda: rows("Aurora"))); picture("favourites")
# Names in the files.
click(*at(rows("Aurora")[0])); key(CMD, e.KEY_I); check("names can be edited", wait(lambda: app.has("Edit Names") and app.nodes("Genre", ("text", "entry"))), app.said()); picture("edit")
key(CMD, e.KEY_A); type_text("Polar Light"); key(e.KEY_ENTER); check("the list has the new name", wait(lambda: rows("Polar Light"), 10), titles())
f = f"{M}/Ada Park/Northern Lights/01 Aurora.mp3"; tags = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format_tags=title,artist:stream=codec_name", "-of", "csv=p=0", f], capture_output=True, text=True).stdout
check("and the file too", "Polar Light" in tags and "Ada Park" in tags and "mjpeg" in tags, tags)
# Files that come, move and go.
os.rename(f, f"{M}/Polar.mp3"); pump(3.5); check("a moved song stays a favourite", wait(lambda: rows("Polar Light"), 8), titles())
run("-f", "lavfi", "-i", "sine=500:d=2", "-metadata", "title=New Arrival", "-metadata", "artist=Dov", f"{M}/new.mp3"); go("Songs"); check("new files come by themselves", wait(lambda: rows("New Arrival"), 10), titles())
click(*at(rows("New Arrival")[0])); key(e.KEY_BACKSPACE); check("deleting asks", wait(lambda: app.has("Move “New Arrival” to the Trash?")), app.said()); app.press("Move to Trash"); check("and moves the file", wait(lambda: not os.path.exists(f"{M}/new.mp3"), 5)); check("without a complaint", not any("could not be moved" in s for s in app.said()), app.titles()); check("out of the list", wait(lambda: not rows("New Arrival"), 10), titles())
# The window may close while it plays, and the next day it goes on.
key(CMD, e.KEY_L); check("it goes to what plays", wait(lambda: "City of Glass" in app.titles()), app.titles()); wait(lambda: status() == "Playing", 2) or mpris("call", "Play"); key(CMD, e.KEY_W); pump(1); check("music goes on without a window", not app.titles() and status() == "Playing", (app.titles(), status()))
app.launch(); wait(lambda: app.titles(), 8); settle(); now = about(); key(CMD, e.KEY_Q); check("it quits", wait(lambda: not app.all(), 6)); pump(0.5); app.launch(); check("the last song waits", wait(lambda: app.has("Play", BUTTON) and any(s in app.said() for s in ("Neon", "Elevator", "Glass", "Last Train")), 10), app.said()); pump(1); picture("again")
# Genres, a smart playlist, the words of a song, the equalizer and the MiniPlayer.
go("Genres"); check("genres", wait(lambda: rows("Folk") and rows("Jazz")), app.said()); click(*at(rows("Jazz")[0])); check("with their songs", wait(lambda: rows("Glide")), app.said()); picture("genres")
key(CMD, e.KEY_LEFTALT, e.KEY_N); check("a smart playlist", wait(lambda: app.has("Songs that match")), app.said()); type_text("All of Ada"); click(*at(app.nodes("Value", TEXT)[0])); type_text("ada")
check("it counts what matches", wait(lambda: app.has("6 songs match", None)), [x for x in app.said() if "match" in x]); picture("smart"); app.press("OK")
check("which is shown at once", wait(lambda: app.titles() == ["All of Ada"] and len(rows()) == 6), (app.titles(), len(rows()))); check("and saved", saved()["smart"][0]["rules"][0]["value"] == "ada", saved())
go("Albums"); click(*at(tile("City of Glass"))); wait(lambda: "City of Glass" in app.titles()); app.press("Play"); check("Neon plays", wait(lambda: '"Neon"' in about()), about())
key(CMD, e.KEY_LEFTALT, e.KEY_L); check("its words are shown", wait(lambda: [n for n in app.nodes("Lyrics") if role(n) not in BUTTON]), app.said()); pump(1.5); picture("lyrics"); key(e.KEY_ESC); pump(0.4)
key(CMD, e.KEY_LEFTALT, e.KEY_E); check("the equalizer", wait(lambda: "Equalizer" in app.titles()), app.titles()); app.press("Preset", None); app.pick("Rock")
conf = lambda: json.load(open(app.home + "/.config/larkspur/music.json"))
check("a preset sets the bands and turns it on", wait(lambda: conf()["equalizer"]["isOn"] and conf()["equalizer"]["bands"][0] == 5, 4), conf().get("equalizer")); picture("equalizer")
b = app.nodes("1K Hz", ("slider",))[0]; x, y, w, h = app.place(b); click(x + w / 2, y + 12); check("a band is slid by hand", wait(lambda: conf()["equalizer"]["bands"][5] > 10 and conf()["equalizer"]["preset"] == "", 4), conf().get("equalizer"))
key(CMD, e.KEY_W); pump(0.4); key(CMD, e.KEY_LEFTALT, e.KEY_M); check("the MiniPlayer", wait(lambda: "MiniPlayer" in app.titles()), app.titles()); pump(0.8); picture("mini")
app.press("Pause"); check("it pauses there", wait(lambda: status() == "Paused"), status()); key(CMD, e.KEY_W); pump(0.4)
# Playlist folders, as in Apple Music.
def sh(*c): return subprocess.run(c, capture_output=True, text=True, env=app.env).stdout.strip()
def shown(name): return [n for n in steady(app.nodes)(name) if role(n) in ("list item", "radio button", "button", "tree item")]
click(*at(side("Favorites"))); right_click(); app.pick("New Playlist Folder"); check("a folder is asked for", wait(lambda: app.has("New Playlist Folder")), app.said()); pump(0.4); key(CMD, e.KEY_A); type_text("Moods"); key(e.KEY_ENTER)
check("a folder is made", wait(lambda: app.titles() == ["Moods"] and [f["name"] for f in saved().get("folders", [])] == ["Moods"]), (app.titles(), saved().get("folders")))
check("which is empty yet", wait(lambda: app.has("No songs", None)), app.said())
click(*at(side("Evening"))); right_click(); app.pick("Move to Folder", "Moods"); folder = lambda: saved()["folders"][0]["id"]
check("a playlist goes into it", wait(lambda: saved()["playlists"][0].get("folder") == folder()), saved()["playlists"])
go("Moods"); check("the folder shows the songs of its playlists", wait(lambda: rows("Fold") and rows("Polar Light")), titles()); picture("folder")
x, y, w, h = app.place(side("Evening")); fx, fy, fw, fh = app.place(side("Moods")); check("the playlist is below the folder, moved in", y > fy, (y, fy))
key(CMD, e.KEY_N); wait(lambda: app.has("New Playlist")); pump(0.4); type_text("Late"); key(e.KEY_ENTER)
check("a new playlist goes into the folder in view", wait(lambda: any(p["name"] == "Late" and p.get("folder") == folder() for p in saved()["playlists"])), saved()["playlists"])
conf = lambda: json.load(open(app.home + "/.config/larkspur/music.json"))
click(fx + fw - 12, fy + fh / 2); check("a folder closes by its arrow", wait(lambda: not shown("Evening") and not shown("Late")), app.said()); check("and stays so", wait(lambda: conf().get("closedFolders") == [folder()]), conf().get("closedFolders")); picture("folder-closed")
click(fx + fw - 12, fy + fh / 2); check("and opens again", wait(lambda: shown("Evening") and shown("Late")), app.said())
# Crossfade: the next song begins while the last one fades.
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: "Music Settings" in app.titles()), app.titles()); app.press("Crossfade songs", ("toggle button", "check box", "switch"))
check("crossfading is turned on", wait(lambda: conf().get("crossfades") is True), conf()); picture("settings"); key(CMD, e.KEY_W); pump(0.4)
go("Evening"); app.press("Play"); check("the playlist plays", wait(lambda: '"Fold"' in about() and status() == "Playing", 6), about()); pump(1)
sl = app.nodes("Position", ("slider",))[-1]; x, y, w, h = app.place(sl); began = time.time(); click(x + w * 0.5, y + h / 2)
# Fold is 13 seconds, so it fades over 4.3 of them, from 2.2 seconds after the middle on, where it would end after 6.5.
check("the next song comes before the end of the last", wait(lambda: '"Polar Light"' in about(), 10) and 1 < time.time() - began < 5, time.time() - began)
check("while the last can still be heard", len([l for l in sh("pactl", "list", "short", "sink-inputs").splitlines() if l.strip()]) >= 2, sh("pactl", "list", "short", "sink-inputs"))
pump(5); check("and then it plays by itself", status() == "Playing" and '"Polar Light"' in about(), (status(), about())); app.press("Pause")
check("nothing crashed", not app.crashed(), app.crashed())
finish()
