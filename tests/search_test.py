#!/usr/bin/env python3
"""The search service, without a screen. Run in the VM after building services/search."""
import os, sys, time, shutil, subprocess, atexit, signal, zipfile
HERE = os.path.dirname(os.path.abspath(__file__))
if "INSIDE" not in os.environ: os.execvpe("dbus-run-session", ["dbus-run-session", "--", sys.executable, *sys.argv], {**os.environ, "INSIDE": "1"})
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib
sys.path.insert(0, HERE)
from apps.documents import pdf
WORK = "/tmp/search-test"; HOME = WORK + "/home"; POWER = WORK + "/power"; failed = 0
shutil.rmtree(WORK, ignore_errors=True); os.makedirs(HOME + "/Documents"); os.makedirs(POWER)
def check(what, ok, info=""):
    global failed
    failed += not ok; print("PASS " if ok else "FAIL ", what, "" if ok else info, flush=True)
def wait(f, t=10):
    end = time.time() + t
    while time.time() < end:
        try:
            if f(): return True
        except GLib.Error: pass
        time.sleep(0.05)
    return False
def put(path, text=""):
    path = HOME + "/" + path; os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "w").write(text); return path
def battery(full):
    shutil.rmtree(POWER); os.makedirs(POWER + "/BAT0")
    for k, v in {"type": "Battery", "status": "Discharging", "capacity": str(full), "scope": "System"}.items(): open(f"{POWER}/BAT0/{k}", "w").write(v + "\n")
def plug(): shutil.rmtree(POWER); os.makedirs(POWER)
def start():
    global service
    service = subprocess.Popen([HERE + "/../services/search/target/release/larkspur-search"], stderr=open(WORK + "/log", "a"),
        env={**os.environ, "HOME": HOME, "XDG_CACHE_HOME": "", "XDG_CONFIG_HOME": "", "LARKSPUR_POWER": POWER})
atexit.register(lambda: service.kill())
bus = Gio.bus_get_sync(Gio.BusType.SESSION)
def call(method, args=None): return bus.call_sync("org.larkspur.Search", "/org/larkspur/Search", "org.larkspur.Search", method, args, None, Gio.DBusCallFlags.NO_AUTO_START, 20000, None).unpack()
def status(): return call("Status")
def ready(t=20): return wait(lambda: not status()[2] and status()[1] == 0, t)
def rows(text, **o):
    kinds = {"folder": "s", "tag": "s", "kinds": "as", "contents": "b", "limit": "u", "live": "b"}
    return call("Find", GLib.Variant("(sa{sv})", (text, {k: GLib.Variant(kinds[k], v) for k, v in o.items()})))[0]
def find(text, **o): return [r[0].replace(HOME + "/", "") for r in rows(text, **o)]

put("Documents/Plan.md", "The zeppelin leaves on Monday."); put("Documents/page.html", "<html><body><script>var hiddenword</script><p>A caf&eacute; in <b>Lis</b>bon</p></body></html>")
put("Documents/letter.rtf", r"{\rtf1\ansi{\fonttbl\f0 Times;}\f0 Dear \b gardener\b0 , the r\'f4ses bloom.}"); put("Documents/odd.pdf", "this is no document")
pdf(HOME + "/Documents/Report.pdf", 4); put("note.txt", "The walrus is wide awake.")
for kind in ["odt", "docx"]: subprocess.run(["soffice", "--headless", "--convert-to", kind, "--outdir", HOME + "/Office", HOME + "/note.txt"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
with zipfile.ZipFile(HOME + "/Documents/bomb.docx", "w", zipfile.ZIP_DEFLATED) as z: z.writestr("word/document.xml", b"<a>" + b"x " * (300 << 20 >> 1))
start(); check("it starts and reads all", ready(60), open(WORK + "/log").read()[-500:])
check("names", find("plan") == ["Documents/Plan.md"], find("plan")); check("words in a text", find("zeppelin", contents=True) == ["Documents/Plan.md"])
check("a web page, without its program", find("cafe lisbon", contents=True) == ["Documents/page.html"] and not find("hiddenword", contents=True), find("cafe", contents=True))
check("a letter in RTF", find("gardener roses", contents=True) == ["Documents/letter.rtf"], find("gardener", contents=True)); check("a PDF", find("page 3 report", contents=True) == ["Documents/Report.pdf"], find("report", contents=True))
check("office documents", set(find("walrus", contents=True)) == {"note.txt", "Office/note.odt", "Office/note.docx"}, find("walrus", contents=True))
check("a malicious one does no harm", service.poll() is None)
check("kinds", find("", kinds=["pdf"]) and all(f.endswith(".pdf") for f in find("", kinds=["pdf"])), find("", kinds=["pdf"]))

p = put("Documents/New one.txt", "A giraffe."); check("a new file is found at once", wait(lambda: find("new one"), 3)); check("and soon its words", wait(lambda: find("giraffe", contents=True), 4))
os.rename(p, HOME + "/Moved.txt"); check("moved", wait(lambda: find("giraffe", contents=True) == ["Moved.txt"], 4), find("giraffe", contents=True))
put("Deep/er/and/deeper.txt", "x"); check("folders in new folders", wait(lambda: find("deeper"), 3)); os.rename(HOME + "/Deep", HOME + "/Shallow"); check("a folder with another name", wait(lambda: find("deeper") == ["Shallow/er/and/deeper.txt"], 4), find("deeper"))
put("Shallow/er/and/later.txt"); check("is still watched", wait(lambda: find("later") == ["Shallow/er/and/later.txt"], 4), find("later"))
os.setxattr(HOME + "/note.txt", "user.xdg.tags", b"Red,Work"); check("tags", wait(lambda: find("", tag="Work") == ["note.txt"], 4)); check("only whole ones", not find("", tag="Wor"))
shutil.rmtree(HOME + "/Shallow"); check("deleted", wait(lambda: not find("deeper"), 4))

second = subprocess.run([HERE + "/../services/search/target/release/larkspur-search"], stderr=subprocess.DEVNULL, timeout=10, env={**os.environ, "HOME": HOME, "XDG_CACHE_HOME": "", "XDG_CONFIG_HOME": "", "LARKSPUR_POWER": POWER})
check("a second one leaves the first alone", second.returncode == 0 and service.poll() is None and find("plan") == ["Documents/Plan.md"], second.returncode)

battery(20); time.sleep(0.1); put("low.txt", "pelican"); check("with little power names go on", wait(lambda: find("low"), 4)); time.sleep(3); check("but reading waits", not find("pelican", contents=True) and status()[3], status())
plug(); check("until there is power", wait(lambda: find("pelican", contents=True), 12))
service.terminate(); service.wait(); put("while away.txt"); os.remove(HOME + "/low.txt"); start(); check("it catches up after a pause", wait(lambda: find("while away") and not find("low"), 10))
check("the index is for this user only", oct(os.stat(HOME + "/.cache/larkspur/search/index.db").st_mode & 0o777) == "0o600"); service.kill(); service.wait()
open(HOME + "/.cache/larkspur/search/index.db", "r+b").write(b"damage" * 1000); start(); check("a damaged index is made anew", ready() and find("zeppelin", contents=True) == ["Documents/Plan.md"])

if "--large" in sys.argv:
    words = "amber birch cedar delta ember fjord grove hazel inlet jetty karst lemon maple nectar olive poppy quartz raven sable tulip umber violet willow yarrow zephyr".split()
    for i in range(2000):
        d = f"{HOME}/large/{words[i % 25]} {i // 25}"; os.makedirs(d)
        for j in range(100): open(f"{d}/{words[(i * 7 + j) % 25]}-{words[(i + j * 3) % 25]}-{i}-{j}.dat", "w").close()
    def facts(): s = open(f"/proc/{service.pid}/status").read(); t = open(f"/proc/{service.pid}/stat").read().split(); return int(s.split("VmRSS:")[1].split()[0]) // 1024, (int(t[13]) + int(t[14])) / 100
    service.terminate(); service.wait(); t = time.time(); start(); check("200,000 files", wait(lambda: status()[0] > 200000 and not status()[2], 120), status()); print(f"      first look {time.time() - t:.1f} s, memory {facts()[0]} MB, database {os.path.getsize(HOME + '/.cache/larkspur/search/index.db') >> 20} MB")
    for q in ["a", "am", "amber", "amber birch", "birch 1999", "x"]:
        t = time.time(); n = len(rows(q, contents=True, limit=50, live=True)); took = time.time() - t; print(f"      “{q}”: {n} in {took * 1000:.0f} ms"); check("quick enough", took < 0.15, took)
    service.terminate(); service.wait(); t = time.time(); start(); time.sleep(0.3); wait(lambda: not status()[2], 60); took = time.time() - t; print(f"      the next start {took:.1f} s"); check("the next start is quick", took < 8)
    before = facts()[1]; time.sleep(10); check("it rests", facts()[1] - before < 0.05, facts()[1] - before)
print("ALL PASSED" if not failed else f"{failed} FAILED"); sys.exit(failed > 0)
