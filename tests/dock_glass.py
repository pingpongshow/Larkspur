#!/usr/bin/env python3
"""Pictures of the Dock's glass above a landscape, and above a page of text."""
import math, os, random, subprocess
from rig import *
random.seed(4); W, H = int(WIDTH), int(HEIGHT)
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><defs><linearGradient id="w" x2="0" y2="1"><stop stop-color="#5a9999"/><stop offset="1" stop-color="#336b6b"/></linearGradient><linearGradient id="r" x2="1" y2="1"><stop stop-color="#bab4a8"/><stop offset="1" stop-color="#38383a"/></linearGradient></defs>'
land = svg + f'<rect width="{W}" height="{H}" fill="url(#w)"/>'
for i in range(1500):
    x, y, l = random.random() * W, H / 2 + random.random() * H / 2, 20 + random.random() * 70
    land += f'<path d="M{x:.0f} {y:.0f} q{l/2:.0f} {random.random()*12-6:.0f} {l:.0f} 0" fill="none" stroke="{random.choice(["#c0e0d8", "#1e4d55", "#99bf8c"])}" stroke-opacity=".4" stroke-width="{1+3*random.random():.1f}"/>'
for cx, r in ((W * .57, 130), (W * .66, 190), (W * .42, 60)):
    points = " ".join(f"{cx + r*math.cos(a)*(.9+.1*random.random()):.0f},{H - r*.9*math.sin(a)*(.9+.1*random.random()):.0f}" for a in (math.pi * i / 20 for i in range(21)))
    land += f'<polygon points="{points}" fill="url(#r)"/>'
text = svg + f'<rect width="{W}" height="{H}" fill="white"/>' + "".join(f'<text x="14" y="{18*i}" font-size="13">{"The quick brown fox jumps over the lazy dog, and on it goes along the whole line. " * 4}</text>' for i in range(H // 18 + 1))
SHOW = 'import sys, gi; gi.require_version("Gtk", "3.0"); from gi.repository import Gtk; w = Gtk.Window(); w.set_decorated(False); w.add(Gtk.Image.new_from_file(sys.argv[1])); w.show_all(); w.fullscreen(); Gtk.main()'
time.sleep(1.5)
for kind, picture in (("landscape", land), ("text", text)):
    open(f"/tmp/{kind}.svg", "w").write(picture + "</svg>")
    app = subprocess.Popen(["python3", "-c", SHOW, f"/tmp/{kind}.svg"], env={**os.environ, "WAYLAND_DISPLAY": mdbg.display()}); time.sleep(2.5); settle()
    move(WIDTH / 2 - 60, HEIGHT - 1); time.sleep(0.9); move(WIDTH / 2 - 60, HEIGHT - 34); time.sleep(0.6); shot(kind); app.kill(); time.sleep(0.8)
finish()
