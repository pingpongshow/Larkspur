#!/usr/bin/env python3
"""System Information: every chapter, the keyboard, copying and the report. SHELL_BAR=1."""
from app_rig import *
app = App("SystemInformation", "System Information", "/tmp/information-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home)
def text_of(b): return b.decode() if isinstance(b, bytes) else b or ""
def says(part): return any(part in t for t in steady(app.said)())
def sees(name, part, time=8): check(name, wait(lambda: says(part), time), [t[:50] for t in steady(app.said)()][:60])
def chapter(name, part): app.press(name); sees(name, part); settle(); pump(0.4)

app.launch(); sees("the computer", "Firmware", 12); settle(); pump(0.4); shot("1-overview")
check("its title", app.title() == "Overview", app.title())
key(e.KEY_DOWN); sees("the arrow keys move on", "Encrypts by itself"); settle(); shot("2-processor")
chapter("Memory", "Installed"); shot("3-memory"); chapter("Graphics and Displays", "Draws with"); shot("4-graphics")
chapter("Storage", "Connected by"); shot("5-storage"); chapter("USB", "Speed"); shot("6-usb"); chapter("Cards and Chips", "Numbers"); shot("7-cards")
chapter("Connections", "Hardware address"); shot("8-network"); chapter("System", "Kernel"); shot("9-system")
chapter("Power", "no battery"); shot("a-power"); chapter("Applications", "Activity Monitor"); shot("b-applications"); chapter("Drivers", "virtio"); shot("c-drivers")
chapter("System", "Kernel"); key(CMD, e.KEY_LEFTSHIFT, e.KEY_C); check("the chapter is copied", wait(lambda: "Kernel: Linux" in text_of(copied(app))), copied(app))
REPORT = app.home + "/report.txt"
key(CMD, e.KEY_S); app.answer_dialog(REPORT); check("the report is written", wait(lambda: os.path.exists(REPORT) and "Drivers" in open(REPORT).read(), 15), os.path.exists(REPORT))
text = open(REPORT).read() if os.path.exists(REPORT) else ""; check("with all chapters", all(w in text for w in ("Overview", "Graphics and Displays", "Connections", "Applications", "virtio")), text[:600])
check("nothing crashed", not app.crashed(), app.crashed()); finish()
