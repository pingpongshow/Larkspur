#!/usr/bin/env python3
"""Print to PDF from an app, with no printer: the print dialog lays the pages out
and saves them through the dialog of Files. Expects SHELL_BAR=1 FILES=1."""
from app_rig import *
HOME = "/tmp/editor-home"; OUT = HOME + "/Documents/Letter.pdf"
app = App("TextEditor", "Text Editor", HOME); files = App("Files", "Files", HOME)
subprocess.run(["python3", os.path.expanduser("~/larkspur/tests/apps/editor_setup.py")], check=True)
# Without a printer: one that another test left would be chosen.
for old in ("Study_Printer", "localhost", "Larkdesk"): subprocess.run(["/usr/sbin/lpadmin", "-x", old], capture_output=True)
app.launch(HOME + "/Documents/Letter.txt")
check("it opens", wait(lambda: app.title() == "Letter.txt", 15), app.titles()); settle()
key(CMD, e.KEY_P); check("the dialog", wait(lambda: app.has("Print “Letter.txt”"), 8), app.said()[-20:])
check("paper and orientation can be chosen", wait(lambda: app.has("Paper size") and app.has("Orientation")), app.said()[-30:])
check("without a printer it says what can be done", wait(lambda: app.has("No printer yet: save it as a PDF."), 15), app.said()[-20:])
count = next((int(t.split()[0]) for t in app.said() if t.endswith(" in all") and t.split()[0].isdigit()), 0)
check("several pages", count >= 5, app.said()[-30:]); settle(); shot("1-dialog")
app.press("Save as PDF…"); check("Files asks where", wait(lambda: "Save as PDF" in files.titles(), 10), files.titles()); settle(); pump(0.5); shot("2-where")
key(e.KEY_ENTER); check("it is saved", wait(lambda: os.path.exists(OUT) and os.path.getsize(OUT) > 1000, 15), os.listdir(HOME + "/Documents"))
check("the print dialog closes", wait(lambda: not app.has("Print “Letter.txt”"), 8), app.said()[-10:])
info = subprocess.run(["pdfinfo", OUT], capture_output=True, text=True).stdout
pages = int(next((l.split()[-1] for l in info.splitlines() if l.startswith("Pages:")), "0"))
check("as many pages as it said", pages == count, (pages, count, info))
def paper(info):
    """The size of the pages in points; Skia makes them whole pixels at 300 dpi, a tenth of a point at most from it."""
    l = next((l for l in info.splitlines() if l.startswith("Page size:")), "Page size: 0 x 0").split(); return float(l[2]), float(l[4])
def near_paper(info): return any(abs(paper(info)[0] - w) < 0.5 and abs(paper(info)[1] - h) < 0.5 for w, h in ((595.28, 841.89), (612, 792)))
check("on the usual paper", near_paper(info), info)
check("with its title", any(l.startswith("Title:") and l.split(":", 1)[1].strip() == "Letter.txt" for l in info.splitlines()), info)
text = subprocess.run(["pdftotext", OUT, "-"], capture_output=True, text=True).stdout
check("its text is text", "Line 1 of a letter" in text and "Line 300 of a letter" in text, text[:300])
check("no line is lost or doubled at the breaks", all(text.count(f"Line {i} of") == 1 for i in range(1, 301)), [i for i in range(1, 301) if text.count(f"Line {i} of") != 1][:10])
flat = text.replace(" ", "")
check("page numbers", f"1/{count}" in flat and f"{count}/{count}" in flat, text[-200:])
# On paper it is black on white, also in the dark look.
for f in os.listdir("/tmp"):
    if f.startswith("printed"): os.remove("/tmp/" + f)
subprocess.run(["pdftoppm", "-r", "40", "-f", "1", "-l", "1", "-gray", OUT, "/tmp/printed"], check=True)
img = open(next(f"/tmp/{f}" for f in os.listdir("/tmp") if f.startswith("printed") and f.endswith(".pgm")), "rb").read()
pixels = img[img.index(b"255\n") + 4:]
check("white paper", sum(pixels) / len(pixels) > 200, sum(pixels) / len(pixels))
check("dark letters", min(pixels) < 80, min(pixels))
check("nothing is left behind", not [f for f in os.listdir("/tmp") if f.startswith("larkspur-print")], os.listdir("/tmp"))
check("nothing crashed", not app.crashed(), app.crashed()); finish()
