#!/usr/bin/env python3
"""The installer's window, with a helper that only pretends (fake_install.py)."""
import json
from app_rig import *
ORDER = "/tmp/larkspur-order.json"
if os.path.exists(ORDER): os.remove(ORDER)
app = App("Installer", "Install Larkspur", "/tmp/installer-home"); os.makedirs(app.home, exist_ok=True)
app.env.update(LARKSPUR_INSTALL_TOOL=os.path.expanduser("~/larkspur/tests/fake_install.py"), FAKE_INSTALL_ORDER=ORDER)
def on(name): return any(n.get_state_set().contains(Atspi.StateType.SENSITIVE) for n in app.nodes(name, BUTTON))
def heading(text): return wait(lambda: any(text in (n.get_name() or "") for n in app.nodes(None, ("heading",))), 6)
def rows(): return [n.get_name() for n in app.nodes(None, BUTTON)]
def choose(row, search, title, button="Choose"):
    app.press(row); wait(lambda: app.has(button, BUTTON)); pump(0.4); type_text(search); pump(0.4); shot(title); key(e.KEY_ENTER); pump(0.5)

app.launch(); check("it opens with the language", heading("Language and Keyboard"), app.said()); settle(); shot("01-region")
choose("Language", "german germany", "02-language")
said = " ".join(app.said()) + " ".join(n.get_description() or "" for n in app.nodes(None, BUTTON))
check("keyboard and time zone follow the language", "German" in said and "Berlin" in said, said)
check("and the installer speaks it", heading("Sprache und Tastatur") and app.has("Fortfahren", BUTTON) and app.has("Tastatur ausprobieren"), app.said()); settle(); shot("03-german")
app.press("Fortfahren"); check("on every step", heading("Installationsort"), app.said()); settle(); shot("03b-german-disks"); app.press("Zurück"); heading("Sprache und Tastatur")
choose("Sprache", "english united states", "04-english", "Auswählen")
check("and English again", heading("Language and Keyboard") and app.has("Continue", BUTTON), app.said())
key(e.KEY_ENTER); check("then the disk", heading("Where to Install"), app.said()); wait(lambda: app.has("Second Drive", BUTTON)); settle(); shot("05-disks")
check("without the stick it runs from", not app.has("Larkspur Stick"), rows()); check("none of two is chosen by itself", not on("Continue")); check("a disk too small cannot be chosen", not on("Small Stick"), rows())
app.press("Shared Drive"); check("next to Windows comes first", wait(lambda: any("keep Windows" in (n.get_name() or "") and n.get_state_set().contains(Atspi.StateType.CHECKED) for n in app.nodes(None, ("radio button",)))), app.said()); settle(); shot("05b-shared")
app.press("Continue"); heading("Encrypt This Disk?"); app.press("Back"); check("the choice is kept", wait(lambda: any("keep Windows" in s for s in app.said())) and on("Continue"))
app.press("Test Drive 980"); check("without room it says how to keep Windows", wait(lambda: any("Disk Management" in s for s in app.said())) and not app.nodes(None, ("radio button",)), app.said()); check("after choosing it goes on", on("Continue")); settle(); shot("06-chosen"); app.press("Continue")

check("then encryption", heading("Encrypt This Disk?")); check("which is off and needs nothing", on("Continue")); check("and no key is shown", not app.has("Recovery Key")); settle(); shot("09-encryption")
app.nodes("Encrypt the disk")[-1].do_action(0); check("switched on it shows a key", wait(lambda: app.has("Recovery Key"))); check("which must be noted", not on("Continue")); settle(); pump(0.4); shot("10-key")
app.nodes("I have written down the recovery key")[0].do_action(0); check("then it goes on", wait(lambda: on("Continue")))
app.nodes("Also make a recovery USB drive")[-1].do_action(0); check("a recovery drive is found", wait(lambda: app.nodes("HOLIDAY (30.9 GB)", ("radio button",))), app.said()); check("and chosen, as there is one", wait(lambda: on("Continue"))); check("not the stick, nor a system's drive", len(app.nodes(None, ("radio button",))) == 1); settle(); pump(0.4); shot("10b-drive"); app.press("Continue")

check("then the account", heading("Your Account")); check("which is needed", not on("Continue")); pump(0.3); type_text("Robin Fields"); pump(0.3)
texts = [Atspi.Text.get_text(n, 0, -1) for n in app.nodes(None, TEXT)]; check("names follow the full name", "robin" in texts and "robins-computer" in texts, texts)
key(e.KEY_TAB); key(e.KEY_TAB); type_text("short"); pump(0.3); check("without a chip a short password is refused", any("at least 12" in s for s in app.said()), app.said()); shot("07-short")
type_text(" but longer"); key(e.KEY_TAB); type_text("other"); pump(0.3); check("two different ones too", any("not the same" in s for s in app.said()) and not on("Continue")); key(CMD, e.KEY_A); type_text("short but longer"); pump(0.3); check("then it goes on", on("Continue"), app.said()); settle(); shot("08-account"); app.press("Back"); heading("Encrypt This Disk?"); app.nodes("Encrypt the disk")[-1].do_action(0); pump(0.4); app.press("Continue"); heading("Your Account"); settle()
key(e.KEY_TAB); key(e.KEY_TAB); key(CMD, e.KEY_A); type_text("lark42"); key(e.KEY_TAB); key(CMD, e.KEY_A); type_text("lark42"); pump(0.3); check("not encrypted, a short one will do", on("Continue"), app.said()); key(e.KEY_ENTER)

check("then the summary", heading("Ready to Install")); settle(); shot("11-summary"); check("which names what is lost", any("Windows" in s for s in app.said()), app.said())
app.press("Install…"); check("it asks once more", wait(lambda: app.has("Erase and Install", BUTTON))); settle(); shot("12-sure"); key(e.KEY_ENTER); pump(0.4); check("Return does not erase", not os.path.exists(ORDER)); app.press("Cancel"); check("nor does Cancel", not os.path.exists(ORDER))
app.press("Back"); check("Back goes back", heading("Your Account")); app.press("Continue"); app.press("Install…"); wait(lambda: app.has("Erase and Install", BUTTON)); app.press("Erase and Install")
check("it installs", heading("Installing Larkspur")); pump(0.5); shot("13-progress"); check("and is done", heading("Larkspur Is Installed"), app.said()); settle(); shot("14-done")
order = json.load(open(ORDER)); check("the order is right", order["disk"] == "/dev/test0" and order["place"] == "wholeDisk" and order["user"] == dict(name="robin", fullName="Robin Fields", password="lark42") and order["computer"] == "robins-computer" and order["language"] == "en_US.UTF-8" and order["keyboard"] == "us", {**order, "user": "…"}); check("without encryption", "recoveryKey" not in order and "recoveryDrive" not in order and not order["usesChip"], order)
# --- Encrypted, with a security chip, and a failure in the middle
app.env.update(FAKE_INSTALL_CHIP="1", FAKE_INSTALL_FAILS="1", FAKE_INSTALL_DISKS="1")
app.press("Close"); check("it closes", wait(lambda: not app.tops())); app.launch(); heading("Language and Keyboard"); app.press("Continue"); check("a single disk is chosen", wait(lambda: on("Continue")), app.said()); app.press("Continue"); heading("Encrypt This Disk?")
check("it knows the chip", any("may be short" in s for s in app.said()), app.said()); app.nodes("Encrypt the disk")[-1].do_action(0); wait(lambda: app.has("Recovery Key")); app.nodes("I have written down the recovery key")[0].do_action(0); settle(); shot("15-chip"); app.press("Continue")
heading("Your Account"); pump(0.3); type_text("Robin"); key(e.KEY_TAB); key(e.KEY_TAB); type_text("lark42"); key(e.KEY_TAB); type_text("lark42"); pump(0.3); check("then a short password protects the disk", on("Continue"), app.said()); app.press("Continue"); heading("Ready to Install"); app.press("Install…"); wait(lambda: app.has("Erase and Install", BUTTON)); app.press("Erase and Install")
check("a failure is told", heading("Could Not Be Installed"), app.said()); check("with what it means", any("already changed" in s for s in app.said()), app.said()); settle(); shot("16-failed"); order = json.load(open(ORDER)); check("the chip was asked for", order["usesChip"] and "recoveryKey" in order); app.press("Try Again"); check("and one can try again", heading("Where to Install"))
check("nothing crashed", not app.crashed(), app.crashed())
finish()
