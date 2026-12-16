#!/usr/bin/env python3
"""Pictures of documents and films, and Quick Preview. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
import glob
from apps.documents import pdf
PICTURES = os.path.dirname(DOCS) + "/Pictures"; CACHE = os.path.dirname(DOCS) + "/.cache/thumbnails"
pdf(PICTURES + "/Report.pdf", 4)
subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:duration=3", "-pix_fmt", "yuv420p", PICTURES + "/Film.mp4"], check=True)
subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=3000x1500", "-frames:v", "1", "-update", "1", PICTURES + "/Wide.jpg"], check=True)
wait(lambda: len(shown()) == 9); settle(); click(*place("Pictures"))
check("they are all there", wait(lambda: {"Report.pdf", "Film.mp4", "Wide.jpg"} <= set(shown())), shown()); time.sleep(3); shot("1-icons")
kept = glob.glob(CACHE + "/*/*.png"); check("pictures are kept for the next time", len(kept) >= 3, kept[:4])
def look(name, label):
    click(*icon(name)); key(e.KEY_SPACE); check("Quick Preview of " + name, wait(lambda: name in titles(), 6), titles()); time.sleep(1.2); shot(label); key(e.KEY_SPACE); wait(lambda: name not in titles())
look("Wide.jpg", "2-wide"); look("Report.pdf", "3-pdf"); look("Film.mp4", "4-film"); look("Colour 1.png", "5-small")
# An arrow shows the next one in the same window.
click(*icon("Colour 1.png")); key(e.KEY_SPACE); wait(lambda: "Colour 1.png" in titles()); settle(); key(e.KEY_RIGHT); check("the arrows go on", wait(lambda: "Colour 2.png" in titles()), titles())
check("it still runs", "crashed" not in open(LOG).read())
finish()
