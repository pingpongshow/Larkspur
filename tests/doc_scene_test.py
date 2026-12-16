#!/usr/bin/env python3
"""Pictures of the whole screen for the documentation: the desktop with apps, the Dock, Overview, the app
switcher and Search. Not a test of its own; run by image/dev-vm/doc-shots.sh after the tests of Music and
Photos, whose libraries in /tmp it opens. SHELL_BAR=1 FILES=1 DOC_DOCK=1 DOC_SHOTS=1."""
from app_rig import *

def opened(exe, name, home):
    app = App(exe, name, home)
    app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=home + "/.local/share", XDG_CACHE_HOME=home + "/.cache")
    app.launch(); check(f"{name} opens", wait(lambda: app.frames(), 15), app.said()); settle(); pump(0.6)
    return app

def put_at(app, x, y):
    """Drags the app's window by its title bar until its top left corner is at x, y."""
    fx, fy, fw, fh = app.frames()[-1][:4]
    drag((fx + fw / 2, fy + 14), (x + fw / 2, y + 14), seconds=0.5); settle(); pump(0.3)

files = App("Files", "Files", "/tmp/files-home")
check("Files is there", wait(lambda: files.frames(), 15)); settle(); pump(0.5)
shot("00-files")

have = lambda p: os.path.isdir(p)
photos = opened("Photos", "Photos", "/tmp/photos-home") if have("/tmp/photos-home/Pictures") else None
music = opened("Music", "Music", "/tmp/music-home") if have("/tmp/music-home/Music") else None
check("the libraries of Music and Photos are there", photos and music)

# Files at the back on the left, Photos in the middle, Music in front on the right.
if files.frames(): put_at(files, 70, 70)
if photos: put_at(photos, int(WIDTH * 0.26), 120)
if music:
    fw = music.frames()[-1][2]; put_at(music, int(WIDTH - fw - 90), int(HEIGHT * 0.34))
move(WIDTH * 0.5, HEIGHT * 0.5); pump(0.4); settle(); pump(0.6)
shot("01-desktop")

# The Dock, magnified under the pointer.
move(WIDTH * 0.5 - 60, HEIGHT - 30); pump(0.8); settle(); pump(0.4)
shot("02-dock")
move(WIDTH * 0.5, HEIGHT * 0.5); pump(0.6); settle()

# Overview, with the row of desktops shown.
key(CTRL, e.KEY_UP); pump(0.8); settle(); move(WIDTH * 0.5, 8); pump(1.0); settle(); pump(0.4)
shot("03-overview")
key(e.KEY_ESC); pump(0.8); settle()

# The app switcher, held open.
keyboard.write(e.EV_KEY, CMD, 1); keyboard.syn(); pump(0.1)
for _ in range(2): key(e.KEY_TAB); pump(0.3)
pump(0.6); settle(); shot("04-switcher")
key(e.KEY_ESC); keyboard.write(e.EV_KEY, CMD, 0); keyboard.syn(); pump(0.6); settle()

# Search.
key(CMD, e.KEY_SPACE); pump(0.6); type_text("cal"); pump(1.5); settle(); pump(0.4)
shot("05-search")
key(e.KEY_ESC); pump(0.6); settle()
finish()
