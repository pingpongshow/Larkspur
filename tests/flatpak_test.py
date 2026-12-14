#!/usr/bin/env python3
"""With the real Flathub, and org.gnome.clocks installed from there: not in the complete run, as it needs the internet. SHELL_BAR=1 APP="sleep infinity"."""
from app_rig import *
home = os.path.expanduser("~"); app = App("Software", "Software", home); app.env["XDG_DATA_HOME"] = home + "/.local/share"
def tiles(): return [n.get_name() for n in app.nodes(None, ("list item",))]
t = time.time(); app.launch(); check("the real catalogue is there", wait(lambda: len(tiles()) > 10, 60), tiles()); print(f"      after {time.time() - t:.1f} s"); settle(); pump(2); shot("1-discover")
app.press("LibreOffice", ("list item",)); wait(lambda: any("to load" in s for s in app.said()), 20); pump(6); settle(); shot("2-page"); app.press("Installed"); check("Clocks is here", wait(lambda: "Clocks" in tiles(), 5), tiles()); app.press("Clocks", ("list item",)); pump(3); shot("3-clocks"); before = len(windows()); app.press("Open")
check("it opens, in its container", wait(lambda: len(windows()) > before, 25), mdbg.send("windows")); pump(2); settle(); shot("4-open"); check("by its own name", "org.gnome.clocks" in mdbg.send("apps") + mdbg.send("shell"), mdbg.send("shell"))
subprocess.run(["flatpak", "kill", "org.gnome.clocks"]); check("nothing crashed", not app.crashed(), app.crashed()); finish()
