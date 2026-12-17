#!/usr/bin/env python3
"""Print Center with the real CUPS and a printer that only pretends (ippeveprinter). SHELL_BAR=1."""
from app_rig import *
import tempfile
app = App("PrintCenter", "Print Center", "/tmp/print-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home)
out = tempfile.mkdtemp()
def run(*a): return subprocess.run(a, capture_output=True, text=True).stdout
run("sudo", "/usr/sbin/lpadmin", "-x", "Larkdesk"); run("sudo", "/usr/sbin/lpadmin", "-x", "Hall_Printer")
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
app.press("Supply Levels"); check("Supply Levels, from the printer itself", wait(lambda: any("Black Toner: 75%" in (n.get_description() or "") for n in app.nodes()), 10), app.said()[-20:]); settle(); pump(0.3); shot("2b-supplies"); app.press("OK"); pump(0.4)
click(*row("Letter")); app.press("Hold"); check("one can be held", wait(lambda: "job-hold" in run("lpstat", "-l", "-o", "Larkdesk") or says("Held")), run("lpstat", "-l")); settle(); shot("3-held")
click(*row("Photo")); app.press("Cancel Printing"); check("another cancelled", wait(lambda: not says("Photo")), app.said()[-30:])
click(*row("Letter")); app.press("Go On"); check("the held one waits again", wait(lambda: not says("Held")), app.said()[-30:]); pump(0.5)
run("sudo", "/usr/sbin/cupsenable", "Larkdesk"); check("it is printed", wait(lambda: os.listdir(out), 40), run("lpstat", "-t"))
check("nothing waits any more", wait(lambda: any("Nothing is waiting" in (n.get_description() or "") for n in app.nodes()), 30), app.said()[-30:]); app.press("Printed"); sees("it is among the old ones", "Letter", 15); settle(); shot("4-printed")

# --- Printers are added, renamed and removed here too
hall = subprocess.Popen(["/usr/sbin/ippeveprinter", "-p", "8634", "-M", "Larkspur", "-m", "Inkjet 2", "-k", "-d", out, "Hall"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); time.sleep(1.5)
atexit.register(hall.kill); atexit.register(lambda: run("sudo", "/usr/sbin/lpadmin", "-x", "Hall_Printer"))
app.press("Add Printer"); app.pick("Add Printer…"); settle(); pump(0.4); app.press("Address", ("radio button",)); pump(0.3); type_text("localhost:8634")
x, y, w, h = app.place(app.nodes("Name", TEXT)[0]); click(x + w / 2, y + h / 2); pump(0.2); key(CMD, e.KEY_A); type_text("Hall Printer"); shot("5-address"); app.press("Add")
check("one is added by its address", wait(lambda: "Hall_Printer" in run("lpstat", "-v"), 30), (run("lpstat", "-v"), app.said()[-10:])); sees("and is in the list", "Hall Printer", 10); check("and is chosen", wait(lambda: app.title() == "Hall Printer", 8), app.title()); settle(); shot("6-added")
def printer_menu(item, who):
    x, y, w, h = app.place(next(n for n in app.nodes(who) if role(n) in BUTTON)); move(x + w / 2, y + h / 2); right_click(); app.pick(item); pump(0.4)
printer_menu("Rename…", "Hall Printer"); key(CMD, e.KEY_A); type_text("Hall Inkjet"); key(e.KEY_ENTER); sees("it can be renamed", "Hall Inkjet", 10)
printer_menu("Remove Printer…", "Hall Inkjet"); app.press("Remove")
check("and removed", wait(lambda: "Hall_Printer" not in run("lpstat", "-v"), 15), run("lpstat", "-v")); check("and leaves the list", wait(lambda: not says("Hall Inkjet"), 10), app.said()[-10:])
check("nothing crashed", not app.crashed(), app.crashed()); finish()
