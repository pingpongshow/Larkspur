#!/usr/bin/env python3
"""The folder Applications, apps that are one folder, and how the system gets to know them.
Expects SHELL_BAR=1 FILES=1 SHELL_ENV="HOME=/tmp/files-home CFFIXED_USER_HOME=/tmp/files-home"."""
import shutil
from files_rig import *
ALL = "/Applications"; OWN = HOME + "/Applications"; LOADS = HOME + "/Downloads"; KNOWN = "/tmp/shell/data/larkspur/apps/applications"
KIT = os.path.expanduser("~/larkspur/kit/make-app.sh"); HELLO = os.path.expanduser("~/larkspur/apps/Hello/.build/release/Hello"); ICON = os.path.expanduser("~/larkspur/tests/apps/sample.svg")
def make(name, to, *more):
    """A bundle from our first app, which is called differently then."""
    exe = f"/tmp/{name.replace(' ', '')}"; shutil.copy(HELLO, exe)
    path = subprocess.run([KIT, exe, name, "com.example." + name.replace(" ", "").lower(), "--to", to, "--icon", ICON, *more], check=True, capture_output=True, text=True).stdout.strip()
    # In the test VM our libraries are elsewhere.
    for program in glob.glob(path + "/Contents/Linux-*/*"): subprocess.run(["patchelf", "--add-rpath", "/opt/larkspur/lib:/opt/swift/usr/lib/swift/linux", program], check=True)
    return path
def running(name): return subprocess.run(["pgrep", "-f", f"/{name}.app/Contents/"], capture_output=True).returncode == 0
def asks(text): return wait(lambda: any(text in (n.get_name() or "") + " " + (n.get_text_iface() and Atspi.Text.get_text(n, 0, -1) or "") for a in children(Atspi.get_desktop(0)) for w in children(a) for n in everything(w)), 4)
def answer(name): wait(lambda: has(name, "button")); press_button(name)
def all_shown(*names): return wait(lambda: all(n in shown() for n in names), 8)
def clean():
    for path in (ALL + "/Sample.app", ALL + "/Utilities/Sample Tool.app", OWN): shutil.rmtree(path, ignore_errors=True)
import atexit, glob; clean(); atexit.register(clean); atexit.register(lambda: subprocess.run(["pkill", "-f", r"/Sample.*\.app/Contents/"]))
sample = make("Sample", LOADS, "--version", "1.2", "--copyright", "Nobody & Co.", "--opens", "Sample document:sampledoc"); open(DOCS + "/Try me.sampledoc", "w").write("x")

# --- The folders
check("Files is there", wait(lambda: window().get_name() == "Documents"))
key(CMD, SHIFT, e.KEY_A); check("the folder Applications", wait(lambda: window().get_name() == "Applications"), titles())
check("has our apps and others", all_shown("Files", "Settings", "Preview") and (key(e.KEY_END), all_shown("Text Editor", "Utilities"))[1], shown()); check("but not the tools", "Terminal" not in shown()); check("and no endings", not any(n.endswith((".desktop", ".app")) for n in shown()), shown()); settle(); time.sleep(1); shot("01-applications")
key(CMD, SHIFT, e.KEY_U); check("the folder Utilities", wait(lambda: window().get_name() == "Utilities") and all_shown("Terminal", "Activity Monitor"), shown()); settle(); time.sleep(1); shot("02-utilities")
key(CMD, e.KEY_UP); check("is in Applications", wait(lambda: window().get_name() == "Applications"))
wait(lambda: "Text Editor" in shown()); click(*icon("Text Editor")); wait(lambda: selected() == ["Text Editor"]); key(CMD, e.KEY_BACKSPACE); check("an app of the system stays", asks("Text Editor” can’t be moved to the Trash")); shot("03-stays"); key(e.KEY_ENTER); time.sleep(0.5)
click(*icon("Text Editor")); key(CMD, e.KEY_O); check("and opens", wait(lambda: "TextEditor" in apps(), 10), apps()); key(CMD, e.KEY_Q); wait(lambda: "TextEditor" not in apps()); check("when an app quits, the one before it is in front", wait(lambda: "front=Files" in mdbg.send("shell") and window().get_state_set().contains(Atspi.StateType.ACTIVE)))

# --- One that was downloaded
key(CMD, ALT, e.KEY_L); check("the downloads", wait(lambda: window().get_name() == "Downloads")); type_text("sample"); check("show the app without its ending", wait(lambda: selected() == ["Sample"]), selected()); settle(); shot("04-download")
key(CMD, e.KEY_O); check("the first time it asks", asks("Are you sure you want to open “Sample”?")); settle(); shot("05-asks")
answer("Cancel"); time.sleep(1); check("no means no", not running("Sample"))
key(CMD, e.KEY_O); asks("Are you sure"); answer("Open"); check("yes means yes", wait(lambda: running("Sample") and "Sample" in apps(), 10), apps())
check("it is known from then on", wait(lambda: on_disk(KNOWN + "/com.example.sample.desktop"), 3)); settle(); time.sleep(0.5); shot("06-runs")
click(*place("Downloads")); time.sleep(0.4); type_text("sample"); wait(lambda: selected() == ["Sample"]); key(CMD, e.KEY_BACKSPACE); check("while it runs it is not thrown away", asks("because it is open")); key(e.KEY_ENTER); time.sleep(0.5); check("still there", on_disk(sample))
subprocess.run(["pkill", "-f", r"/Sample\.app/Contents/"]); wait(lambda: not running("Sample"))

# --- Signed by its developer, whom Larkspur vouches for. A key of this test does that here.
SIGN = os.path.expanduser("~/larkspur/image/signing/larkspur-sign"); KEYS = "/tmp/signing-keys"; AUTHORITY = "/usr/lib/larkspur/developer-key.pem"
shutil.rmtree(KEYS, ignore_errors=True); os.makedirs(KEYS)
subprocess.run(["openssl", "genpkey", "-algorithm", "ed25519", "-out", KEYS + "/authority.pem"], check=True)
subprocess.run(["sudo", "sh", "-c", f"mkdir -p /usr/lib/larkspur && openssl pkey -in {KEYS}/authority.pem -pubout -out {AUTHORITY}"], check=True)
developer = subprocess.run([SIGN, "key", KEYS + "/developer.pem"], check=True, capture_output=True, text=True).stdout.strip()
subprocess.run([SIGN, "vouch", KEYS + "/authority.pem", "Example Developer", "example", developer, KEYS + "/vouched"], check=True)
def signed(name):
    path = make(name, LOADS); subprocess.run([SIGN, "app", path, KEYS + "/developer.pem", KEYS + "/vouched"], check=True, capture_output=True); return path
signed("Signed"); altered = signed("Altered")
with open(glob.glob(altered + "/Contents/Linux-*/*")[0], "ab") as f: f.write(b"\0")
type_text("signed"); wait(lambda: selected() == ["Signed"]); key(CMD, e.KEY_O)
check("a signed one says by whom", asks("is an app from “Example Developer”")); settle(); time.sleep(0.3); shot("06a-signed")
check("and that it was checked", asks("was not changed since")); answer("Open"); check("and opens", wait(lambda: running("Signed"), 10))
subprocess.run(["pkill", "-f", r"/Signed\.app/Contents/"]); wait(lambda: not running("Signed")); wait(lambda: "front=Files" in mdbg.send("shell")); time.sleep(0.4)
type_text("altered"); wait(lambda: selected() == ["Altered"]); key(CMD, e.KEY_O)
check("one changed after it was signed is refused", asks("“Altered” can’t be opened") and asks("changed after it was signed")); settle(); time.sleep(0.3); shot("06b-altered")
answer("OK"); time.sleep(1); check("and does not run", not running("Altered"))
time.sleep(0.6); type_text("signed"); wait(lambda: selected() == ["Signed"]); key(CMD, e.KEY_I); wait(lambda: window().get_name() == "Signed Info")
check("Get Info says who signed it", wait(lambda: any(n.get_name() == "Example Developer" for n in everything(window())), 8)); key(CMD, e.KEY_W); time.sleep(0.4)
check("nor with a key Larkspur does not know", (subprocess.run(["sudo", "sh", "-c", f"openssl genpkey -algorithm ed25519 | openssl pkey -pubout -out {AUTHORITY}"]), True)[1])
shutil.rmtree(altered); altered = signed("Altered"); time.sleep(0.6); type_text("altered"); wait(lambda: selected() == ["Altered"]); key(CMD, e.KEY_O); check("is refused too", asks("does not know")); answer("OK"); time.sleep(0.5)
for name in ("Signed", "Altered"): shutil.rmtree(f"{LOADS}/{name}.app", ignore_errors=True)
subprocess.run(["sudo", "rm", "-f", AUTHORITY])
key(CMD, ALT, e.KEY_L); wait(lambda: window().get_name() == "Downloads"); time.sleep(0.5); type_text("sample"); check("the downloads again", wait(lambda: selected() == ["Sample"]), selected()); settle(); time.sleep(0.4)

# --- Installing it
carry(icon("Sample"), place("Applications")); check("dragging it to Applications installs it", wait(lambda: on_disk(ALL + "/Sample.app/Contents/Info.plist")), names_in(ALL)); settle(); time.sleep(0.5); shutil.rmtree(sample, ignore_errors=True)  # It is on another disk here, so it was copied.
check("the system knows it", wait(lambda: f"X-Larkspur-Bundle={ALL}/Sample.app" in (open(KNOWN + "/com.example.sample.desktop").read() if on_disk(KNOWN + "/com.example.sample.desktop") else "")))
folders = dict(l.split("=", 1) for l in subprocess.run(["systemctl", "--user", "show-environment"], capture_output=True, text=True).stdout.splitlines() if "=" in l).get("XDG_DATA_DIRS", "")
check("other programs are told where to look", folders.endswith("/larkspur/apps"), folders)
folders = folders.replace(os.path.expanduser("~/.local/share"), "/tmp/shell/data")  # Where the test has it.
found = subprocess.run(["python3", "-c", "from gi.repository import Gio; a = Gio.AppInfo.get_default_for_type(Gio.content_type_guess('a.sampledoc')[0], False); print(a and a.get_name(), '|', Gio.content_type_get_description(Gio.content_type_guess('a.sampledoc')[0]))"], env={**os.environ, "XDG_DATA_DIRS": folders}, capture_output=True, text=True).stdout.strip()
check("and find it for its documents", wait(lambda: True) and found.startswith("Sample | Sample document"), found)
key(CMD, SHIFT, e.KEY_O); wait(lambda: window().get_name() == "Documents"); click(*icon("Try me.sampledoc"), 2); check("so does Files, without asking again", wait(lambda: subprocess.run(["pgrep", "-f", "Sample.app/Contents/.*sampledoc"], capture_output=True).returncode == 0 and "Sample" in apps(), 10), apps())
check("a signal can end what the desktop started", all("SigBlk:\t0000000000000000" in open(f"/proc/{p}/status").read() for p in os.listdir("/proc") if p.isdigit() and os.access(f"/proc/{p}/exe", os.R_OK) and os.path.basename(os.readlink(f"/proc/{p}/exe")) in ("Sample", "Files", "larkspur-shell")))
check("the Dock has its name", wait(lambda: "Sample" in names()), names()); subprocess.run(["pkill", "-f", r"/Sample\.app/Contents/"]); wait(lambda: "Sample" not in names())
check("and Files is in front again", wait(lambda: "front=Files" in mdbg.send("shell")), (mdbg.send("shell"), names(), apps(), subprocess.run("ps ax | grep Sample", shell=True, capture_output=True, text=True).stdout)); time.sleep(0.3)
key(CMD, SHIFT, e.KEY_A); check("it is in Applications", all_shown("Sample"), shown()); click(*icon("Sample")); wait(lambda: selected() == ["Sample"]); key(CMD, e.KEY_I)
wait(lambda: window().get_name() == "Sample Info"); check("Get Info tells its version", asks("Version:") and any(n.get_name() == "1.2" for n in everything(window())) and asks("Nobody & Co.")); settle(); time.sleep(0.5); shot("07-info"); key(CMD, e.KEY_W); time.sleep(0.4)
x, y, w, h = frame("Files"); carry(icon("Sample"), (x + w + 4, y + h / 2), hold=0.6); check("the Dock can keep it", saved(lambda s: "com.example.sample" in s["apps"]), settings()["apps"]); check("and shows it", wait(lambda: "Sample" in names()), names()); settle(); shot("08-dock")

# --- Away with it
check("it did not leave its folder for that", on_disk(ALL + "/Sample.app")); wait(lambda: "Sample" in shown()); click(*icon("Sample")); wait(lambda: selected() == ["Sample"]); key(CMD, e.KEY_BACKSPACE); check("into the Trash", wait(lambda: not on_disk(ALL + "/Sample.app"))); check("the one at home", on_disk("/tmp/shell/data/Trash/files/Sample.app") or on_disk(HOME + "/.local/share/Trash/files/Sample.app")); settle(); shot("08-trash")
check("and it is forgotten", wait(lambda: not on_disk(KNOWN + "/com.example.sample.desktop"), 8)); check("by the Dock, too", wait(lambda: "Sample" not in names()), names())
key(CMD, e.KEY_Z); check("undo brings it back", wait(lambda: on_disk(ALL + "/Sample.app") and on_disk(KNOWN + "/com.example.sample.desktop"), 8)); check("to its place in the Dock", wait(lambda: "Sample" in names()), names())
wait(lambda: "Sample" in shown()); click(*icon("Sample")); wait(lambda: selected() == ["Sample"]); key(CMD, e.KEY_O); check("and it opens without asking again", wait(lambda: running("Sample") and "Sample" in apps(), 10), apps()); subprocess.run(["pkill", "-f", r"/Sample\.app/Contents/"]); wait(lambda: "front=Files" in mdbg.send("shell")); time.sleep(0.5)

# --- The folder of one's own
make("Sample Mine", OWN); check("an app in one's own folder is shown, too", all_shown("Sample Mine"), shown())
key(CMD, e.KEY_SPACE); time.sleep(0.6); type_text("sample m"); check("and found", asks("Sample Mine")); settle(); shot("09-search"); key(e.KEY_ESC); key(e.KEY_ESC); time.sleep(0.4)
open(LOADS + "/Invoice.pdf.desktop", "w").write("[Desktop Entry]\nType=Application\nName=Invoice.pdf\nIcon=application-pdf\nExec=touch /tmp/files-home/was-run\n")
key(CMD, ALT, e.KEY_L); wait(lambda: window().get_name() == "Downloads"); time.sleep(0.5); type_text("invoice"); check("a launcher cannot pretend to be a document", wait(lambda: selected() == ["Invoice.pdf.desktop"]), selected()); key(CMD, e.KEY_O); check("and asks first", asks("Are you sure you want to open “Invoice.pdf”")); answer("Cancel"); time.sleep(0.6); check("and does not run", not on_disk(HOME + "/was-run"))
check("nothing crashed", not [l for l in open("/tmp/hello.log").read().splitlines() if "crashed" in l or "Fatal" in l])
finish()
