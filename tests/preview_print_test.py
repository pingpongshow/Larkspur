#!/usr/bin/env python3
"""Printing from Preview with the real CUPS and a printer that only pretends. Expects SHELL_BAR=1 PREVIEW_HOME=1 ARGS=Documents/Protected.pdf."""
import tempfile
from app_rig import *
NAME = "Study Printer"; out = tempfile.mkdtemp(); app = App("Preview", "Preview", "/tmp/preview-home")
printer = subprocess.Popen(["/usr/sbin/ippeveprinter", "-p", "8631", "-M", "Larkspur", "-m", "Laser 9", "-k", "-d", out, "-f", "application/pdf,image/pwg-raster,image/jpeg", NAME], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); atexit.register(printer.kill); time.sleep(1.5)
def files(): return [f for f in sorted(os.listdir(out)) if os.path.getsize(f"{out}/{f}")]
wait(lambda: app.has("“Protected.pdf” is protected."), 10); settle(); type_text("tulip"); key(e.KEY_ENTER); check("it opens", wait(lambda: app.title() == "Protected.pdf", 8), app.titles())
key(CMD, e.KEY_P); check("the dialog", wait(lambda: app.has("Print “Protected.pdf”"))); check("finds the printer", wait(lambda: app.nodes("Print", BUTTON)[-1].get_state_set().contains(Atspi.StateType.ENABLED), 15), app.said()); settle(); shot("1-dialog")
key(CMD, e.KEY_A); type_text("0"); check("no copies are none", wait(lambda: app.has("Copies can be 1 to 999."))); key(CMD, e.KEY_A); type_text("2"); app.press("Print"); check("the dialog closes", wait(lambda: not app.has("Print “Protected.pdf”"), 10), app.said()[-20:])
check("it is printed, though it has a password", wait(files, 60), subprocess.run(["lpstat", "-t"], capture_output=True, text=True).stdout); pump(1); print("     ", [(f, os.path.getsize(f"{out}/{f}")) for f in files()]); pages = [subprocess.run(["pdfinfo", f"{out}/{f}"], capture_output=True, text=True).stdout for f in files() if f.endswith(".pdf")]; print("     ", pages[:1])
app.launch("/tmp/preview-home/Pictures/Photo.jpg"); wait(lambda: app.title() == "Photo.jpg", 8); n = len(files()); key(CMD, e.KEY_P); wait(lambda: app.has("Print “Photo.jpg”")); check("no pages for a picture", not app.has("Which pages")); wait(lambda: app.nodes("Print", BUTTON)[-1].get_state_set().contains(Atspi.StateType.ENABLED), 10); settle(); shot("2-picture"); app.press("Print"); check("a picture too", wait(lambda: len(files()) > n, 60), files())
check("nothing is left behind", not [f for f in os.listdir("/tmp") if f.startswith("larkspur-p")], [f for f in os.listdir("/tmp") if f.startswith("larkspur-p")]); check("nothing crashed", not app.crashed(), app.crashed()); finish()
