#!/usr/bin/env python3
"""Print Center with the real CUPS and a printer that only pretends (ippeveprinter). SHELL_BAR=1."""
from app_rig import *
import tempfile
app = App("PrintCenter", "Print Center", "/tmp/print-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home)
out = tempfile.mkdtemp()
def run(*a): return subprocess.run(a, capture_output=True, text=True).stdout
run("sudo", "/usr/sbin/lpadmin", "-x", "Larkdesk")
printer = subprocess.Popen(["/usr/sbin/ippeveprinter", "-p", "8633", "-M", "Larkspur", "-m", "Laser 9", "-l", "Upstairs", "-k", "-d", out, "Desk Printer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(1.5)
import atexit; atexit.register(printer.kill); atexit.register(lambda: run("sudo", "/usr/sbin/lpadmin", "-x", "Larkdesk"))
run("sudo", "/usr/sbin/lpadmin", "-p", "Larkdesk", "-E", "-v", "ipp://localhost:8633/ipp/print", "-m", "everywhere", "-D", "Desk Printer", "-L", "Upstairs"); run("sudo", "/usr/sbin/cupsdisable", "Larkdesk")
def send(title): run("lp", "-d", "Larkdesk", "-t", title, "/usr/share/cups/data/default-testpage.pdf")
def says(part): return any(part in t for t in steady(app.said)())
def sees(name, part, time=8): check(name, wait(lambda: says(part), time), [t[:60] for t in steady(app.said)()][-40:])
def row(title): x, y, w, h = app.place(next(n for n in app.nodes(None) if (n.get_name() or "").startswith(title))); return x + 40, y + h / 2
send("Letter"); send("Photo")

app.launch(); sees("what waits is shown", "Letter", 12); sees("both", "Photo"); settle(); pump(0.4); shot("1-waiting")
app.press("Desk Printer"); sees("the printer is paused", "Paused"); settle(); shot("2-printer")
click(*row("Letter")); app.press("Hold"); check("one can be held", wait(lambda: "job-hold" in run("lpstat", "-l", "-o", "Larkdesk") or says("Held")), run("lpstat", "-l")); settle(); shot("3-held")
click(*row("Photo")); app.press("Cancel Printing"); check("another cancelled", wait(lambda: not says("Photo")), app.said()[-30:])
click(*row("Letter")); app.press("Go On"); check("the held one waits again", wait(lambda: not says("Held")), app.said()[-30:]); pump(0.5)
run("sudo", "/usr/sbin/cupsenable", "Larkdesk"); check("it is printed", wait(lambda: os.listdir(out), 40), run("lpstat", "-t"))
check("nothing waits any more", wait(lambda: any("Nothing is waiting" in (n.get_description() or "") for n in app.nodes()), 30), app.said()[-30:]); app.press("Printed"); sees("it is among the old ones", "Letter", 15); settle(); shot("4-printed")
check("nothing crashed", not app.crashed(), app.crashed()); finish()
