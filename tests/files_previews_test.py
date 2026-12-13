#!/usr/bin/env python3
"""Pictures of documents and films, and Quick Look. Expects SHELL_BAR=1 FILES=1."""
from files_rig import *
import glob
PICTURES = os.path.dirname(DOCS) + "/Pictures"; CACHE = os.path.dirname(DOCS) + "/.cache/thumbnails"
def pdf(path, pages):
    out, at = b"%PDF-1.4\n", []
    def add(body):
        nonlocal out
        at.append(len(out)); out += b"%d 0 obj\n" % len(at) + body + b"\nendobj\n"
    add(b"<</Type/Catalog/Pages 2 0 R>>"); add(b"<</Type/Pages/Count %d/Kids[%s]>>" % (pages, b" ".join(b"%d 0 R" % (4 + i * 2) for i in range(pages)))); add(b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>")
    for i in range(pages):
        add(b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents %d 0 R/Resources<</Font<</F 3 0 R>>>>>>" % (5 + i * 2))
        text = b"BT /F 48 Tf 72 700 Td (Page %d of a report) Tj ET 0.2 0.4 0.8 rg 72 400 %d 200 re f" % (i + 1, 100 + i * 100); add(b"<</Length %d>>stream\n" % len(text) + text + b"\nendstream")
    start = len(out); out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(at) + 1) + b"".join(b"%010d 00000 n \n" % a for a in at) + b"trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF" % (len(at) + 1, start)
    open(path, "wb").write(out)
pdf(PICTURES + "/Report.pdf", 4)
subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=1920x1080:duration=3", "-pix_fmt", "yuv420p", PICTURES + "/Film.mp4"], check=True)
subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=3000x1500", "-frames:v", "1", "-update", "1", PICTURES + "/Wide.jpg"], check=True)
wait(lambda: len(shown()) == 9); settle(); click(*place("Pictures"))
check("they are all there", wait(lambda: {"Report.pdf", "Film.mp4", "Wide.jpg"} <= set(shown())), shown()); time.sleep(3); shot("1-icons")
kept = glob.glob(CACHE + "/*/*.png"); check("pictures are kept for the next time", len(kept) >= 3, kept[:4])
def look(name, label):
    click(*icon(name)); key(e.KEY_SPACE); check("Quick Look of " + name, wait(lambda: name in titles(), 6), titles()); time.sleep(1.2); shot(label); key(e.KEY_SPACE); wait(lambda: name not in titles())
look("Wide.jpg", "2-wide"); look("Report.pdf", "3-pdf"); look("Film.mp4", "4-film"); look("Colour 1.png", "5-small")
# An arrow shows the next one in the same window.
click(*icon("Colour 1.png")); key(e.KEY_SPACE); wait(lambda: "Colour 1.png" in titles()); settle(); key(e.KEY_RIGHT); check("the arrows go on", wait(lambda: "Colour 2.png" in titles()), titles())
check("it still runs", "crashed" not in open(LOG).read())
finish()
