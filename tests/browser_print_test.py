#!/usr/bin/env python3
"""Printing web pages: the print dialog lays a page out for the paper and orientation chosen, and
saves it as a PDF document with its text as text; Export as PDF does it at once. SHELL_BAR=1 FILES=1."""
import http.server, threading
from app_rig import *
app = App("Browser", "Browser", "/tmp/browser-print-home"); shutil.rmtree(app.home, ignore_errors=True); H = app.home
files = App("Files", "Files", H)
for d in ("/.config/larkspur", "/data", "/Documents", "/Downloads"): os.makedirs(H + d)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=H + "/data", XDG_CACHE_HOME=H + "/.cache", XDG_CONFIG_HOME=H + "/.config", LD_LIBRARY_PATH="/opt/larkspur/lib:/usr/lib/larkspur/webkit/lib")
# A long page, with a dark background on screen that is not printed, and a part only for paper.
PAGE = ("<!doctype html><title>Long Story</title><style>body { background: #102030; color: #eee; font: 14px serif }"
        " .paper { display: none } @media print { .paper { display: block } .screen { display: none } }</style>"
        "<p class=screen>Only on screen</p><p class=paper>Only on paper</p>"
        + "".join(f"<p>Paragraph {i} of the story goes on for a while so that it fills a line or two.</p>" for i in range(1, 201))).encode()
class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Type", "text/html; charset=utf-8"); self.send_header("Content-Length", str(len(PAGE))); self.end_headers(); self.wfile.write(PAGE)
    def log_message(self, *a): pass
site = http.server.ThreadingHTTPServer(("127.0.0.1", 8298), Site); threading.Thread(target=site.serve_forever, daemon=True).start()

def pdf_info(path): return subprocess.run(["pdfinfo", path], capture_output=True, text=True).stdout
def pdf_pages(info): return int(next((l.split()[-1] for l in info.splitlines() if l.startswith("Pages:")), "0"))
def pdf_text(path): return subprocess.run(["pdftotext", path, "-"], capture_output=True, text=True).stdout
def choose(label, item):
    app.nodes(label, ("combo box",))[-1].do_action(0); pump(0.3)
    if wait(lambda: app.nodes(item, ("menu item", "check menu item", "radio menu item"))): app.nodes(item, ("menu item", "check menu item", "radio menu item"))[-1].do_action(0); pump(0.35)
    else: check(f"{label} offers {item}", False, app.said()[-20:])
def pages_said(): return next((int(t.split()[0]) for t in app.said() if t.endswith(" in all") and t.split()[0].isdigit()), 0)

app.launch(); check("a window", wait(lambda: app.title() == "New Tab", 15), app.titles()); settle()
key(CMD, e.KEY_L); pump(0.3); type_text("localhost:8298/story"); key(e.KEY_ENTER)
check("the page", wait(lambda: app.title() == "Long Story", 15), app.title()); settle()

key(CMD, e.KEY_P); check("the print dialog", wait(lambda: app.has("Print “Long Story”"), 8), app.said()[-20:])
check("paper and orientation can be chosen", wait(lambda: app.has("Paper size") and app.has("Orientation")), app.said()[-30:])
check("it knows how many pages it makes", wait(lambda: pages_said() >= 4, 15), app.said()[-30:])
upright = pages_said(); settle(); shot("1-dialog")
choose("Orientation", "Landscape")
check("laid out again across", wait(lambda: pages_said() > upright, 15), (upright, app.said()[-30:]))
across = pages_said(); choose("Orientation", "Portrait"); wait(lambda: pages_said() == upright, 15)

OUT = H + "/Documents/Long Story.pdf"
app.press("Save as PDF…"); check("Files asks where", wait(lambda: "Save as PDF" in files.titles(), 10), files.titles()); settle(); pump(0.5); shot("2-where")
key(e.KEY_ENTER); check("it is saved", wait(lambda: os.path.exists(OUT) and os.path.getsize(OUT) > 1000, 20), os.listdir(H + "/Documents"))
check("the print dialog closes", wait(lambda: not app.has("Print “Long Story”"), 8), app.said()[-10:])
info = pdf_info(OUT)
check("as many pages as it said", pdf_pages(info) == upright, (pdf_pages(info), upright, info))
size = next((l.split() for l in info.splitlines() if l.startswith("Page size:")), ["", "", "0", "", "0"])
check("on the paper chosen", any(abs(float(size[2]) - w) < 1 and abs(float(size[4]) - h) < 1 for w, h in ((595.28, 841.89), (612, 792))), info)
text = pdf_text(OUT)
check("its text is text, all of it", all(f"Paragraph {i} of the story" in text for i in (1, 100, 200)), text[:300])
check("for paper as the page says", "Only on paper" in text and "Only on screen" not in text, text[:200])
for f in os.listdir("/tmp"):
    if f.startswith("webprint"): os.remove("/tmp/" + f)
subprocess.run(["pdftoppm", "-r", "40", "-f", "2", "-l", "2", "-gray", OUT, "/tmp/webprint"], check=True)
img = open(next(f"/tmp/{f}" for f in os.listdir("/tmp") if f.startswith("webprint") and f.endswith(".pgm")), "rb").read()
pixels = img[img.index(b"255\n") + 4:]
check("backgrounds are left out, as browsers do", sum(pixels) / len(pixels) > 200, sum(pixels) / len(pixels))
check("with a margin", min(pixels[: 40 * 4]) > 240, min(pixels[:160]))

# Export as PDF from the File menu, on the usual paper, without the dialog.
OUT2 = H + "/Documents/Long Story 2.pdf"
x, y, w, h = app.frames()[-1][:4]; click(x + w / 2, y + 12); wait(lambda: app.title() == "Long Story")
# From the keyboard: Control-F2 opens the first menu, the menu of Larkspur; then the app's, then File.
key(CTRL, e.KEY_F2); pump(0.3); key(e.KEY_RIGHT); pump(0.2); key(e.KEY_RIGHT); pump(0.3)
# The menu bar is the shell's, and so are its open menus.
shell_app = lambda: next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "larkspur-shell")
export = lambda: [n for n in everything(shell_app()) if n.get_name() == "Export as PDF…" and "menu" in role(n)]
if check("the menu has Export as PDF…", wait(export, 6), [n.get_name() for n in everything(shell_app()) if "menu" in role(n)][:30]):
    shot("3-menu"); export()[-1].do_action(0); pump(0.3)
app.answer_dialog(OUT2)
check("exported", wait(lambda: os.path.exists(OUT2) and os.path.getsize(OUT2) > 1000, 20), os.listdir(H + "/Documents"))
check("the same pages", pdf_pages(pdf_info(OUT2)) == upright and "Paragraph 200 of the story" in pdf_text(OUT2), pdf_info(OUT2))
check("nothing is left behind", not [f for f in os.listdir("/tmp") if f.startswith("larkspur-print")], os.listdir("/tmp"))
check("nothing crashed", not app.crashed(), app.crashed()); site.shutdown(); finish()
