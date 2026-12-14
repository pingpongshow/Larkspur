#!/usr/bin/env python3
"""What the recovery entry of the start menu shows, with a disk that is only pretended. First run apps/welcome_setup.sh recovery,
then LARKSPUR_SHELL=/tmp/welcome/start APP="sleep 1" test.sh recovery_test. It never presses Restart or Shut Down: those are real."""
from app_rig import *
NOTE = "/tmp/welcome/repair"; app = App("Installer", "Larkspur Recovery", "/tmp/welcome-home")
def button(name): return app.nodes(name, BUTTON)
def says(text): return any(text in s for s in app.said())
def asked(): return [json.loads(l) for l in open(NOTE)] if os.path.exists(NOTE) else []
def field(text): key(CMD, e.KEY_A); type_text(text); pump(0.15)
check("the choices are there", wait(lambda: button("Change a Password") and button("Start Another Version") and button("Open the Desktop"), 12), app.said()); settle(); pump(0.6); shot("1-choices")
check("nothing to install", not button("Install Larkspur") and not button("Try Larkspur"))
app.press("Change a Password"); check("it asks for a new one", wait(lambda: app.has("Choose a new password."), 6), app.said()); settle(); pump(0.3); shot("2-password")
field("one two"); key(e.KEY_TAB); field("one"); app.press("Change"); check("two different ones are refused", wait(lambda: app.has("The two were not the same."))); check("and nothing was asked for", all(r["command"] == "state" for r in asked()), asked())
field("one two"); app.press("Change"); check("then it is changed", wait(lambda: app.has("The password was changed."), 6), app.said()); r = asked()[-1]; check("for the first user", (r["command"], r["user"], r["password"]) == ("setPassword", "sam", "one two"), r); settle(); shot("3-changed")
app.press("Not Now"); check("the choices come back", wait(lambda: button("Change a Password"), 6), app.said())
app.press("Start Another Version"); check("it names the versions", wait(lambda: app.has("Which version should start?"), 6), app.said()); settle(); pump(0.3); shot("4-version"); app.press("Use This One")
check("the older one is meant", wait(lambda: says("0.1.1 starts from now on."), 6), app.said()); check("and asked for", asked()[-1]["version"] == "0.1.1", asked()[-1]); app.press("Not Now"); wait(lambda: button("Change a Password"), 6)
open(NOTE + ".locked", "w").close()
app.press("Change a Password"); check("an encrypted disk asks first", wait(lambda: app.has("The disk is encrypted."), 6), app.said()); settle(); pump(0.3); shot("5-locked"); field("wrong"); app.press("Open"); check("a wrong key is told", wait(lambda: says("not the password of this disk"), 6), app.said())
field("right key"); app.press("Open"); check("the right one goes on", wait(lambda: app.has("Choose a new password."), 6), app.said()); wait(lambda: app.nodes("New password")); field("short"); key(e.KEY_TAB); field("short"); app.press("Change")
check("the one for the disk must be long", wait(lambda: says("also opens the disk"), 4) or os.path.exists("/dev/tpmrm0"), app.said()); settle(); shot("6-short"); key(e.KEY_ESC); check("Escape leads back", wait(lambda: button("Change a Password"), 6), app.said())
log = open("/tmp/Installer.log").read(); check("nothing crashed", "crashed" not in log and "Fatal" not in log, log[-600:])
finish()
