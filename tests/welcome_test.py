#!/usr/bin/env python3
"""What the system on a USB stick starts with. First run apps/welcome_setup.sh,
then LARKSPUR_SHELL=/tmp/welcome/start APP="sleep 1" test.sh welcome_test.
It never presses Restart or Shut Down: those are real."""
from app_rig import *
app = App("Installer", "Install Larkspur", "/tmp/welcome-home")
def button(name): return app.nodes(name, BUTTON)
def bar(): return any(a.get_name() == "larkspur-shell" for a in children(Atspi.get_desktop(0)))
check("the welcome screen comes first", wait(lambda: button("Try Larkspur") and button("Install Larkspur"), 12), app.said()); settle(); pump(0.6); shot("1-welcome")
check("with a way out", button("Restart") and button("Shut Down"), app.said()); check("without menu bar and Dock", not bar())
check("and the first choice has the focus", wait(lambda: button("Try Larkspur")[0].get_state_set().contains(Atspi.StateType.FOCUSED)))
key(e.KEY_TAB); pump(0.4); shot("2-focus"); key(e.KEY_SPACE)
check("Install opens the installer", wait(lambda: app.has("Language and Keyboard"), 6), app.said()); check("and takes the choice away", not button("Try Larkspur")); settle(); pump(0.5); shot("3-installer")
app.press("Continue"); check("the disks are there", wait(lambda: button("Second Drive"))); app.press("Close"); check("closing it leads back", wait(lambda: button("Try Larkspur")), app.said()); settle(); pump(0.4); shot("4-back")
x, y, w, h = [int(v) for v in (lambda r: (r.x, r.y, r.width, r.height))(button("Try Larkspur")[0].get_extents(Atspi.CoordType.WINDOW))]; click(x + w / 2, y + h / 2)
check("Try brings the menu bar and the Dock", wait(bar, 10)); check("and the welcome is gone", not button("Try Larkspur")); settle(); pump(1.5); shot("5-try")
log = open("/tmp/Installer.log").read(); check("nothing crashed", "crashed" not in log and "Fatal" not in log, log[-600:])
finish()
