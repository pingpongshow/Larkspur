#!/usr/bin/env python3
"""Activity Monitor. Expects SHELL_BAR=1 and APP starting it."""
import json, signal
from dock_rig import *
def app(): return next(a for a in children(Atspi.get_desktop(0)) if a.get_name() in ("Activity Monitor", "ActivityMonitor"))
def windows_of(): return list(children(app()))
def title(n): return n.get_name()
def steady(f):
    def out(*a, **k):
        end = time.time() + 5
        while True:
            try: return f(*a, **k)
            except (GLib.Error, StopIteration, IndexError, AttributeError):
                if time.time() > end: raise
                pump(0.05)
    return out
@steady
def titles(): return [title(w) for w in windows_of()]
def main(): return next(w for w in windows_of() if title(w) == "Activity Monitor")
def table(): return next(n for n in everything(main()) if n.get_name() == "Processes")
@steady
def rows(): return [n.get_name() for n in children(table())]
@steady
def names(): return [n.split(", ")[0] for n in rows()]
@steady
def row(name): return next(n for n in children(table()) if n.get_name().split(", ")[0] == name)
@steady
def node(name, kind=None, inside=None): return next(n for n in everything(inside or app()) if n.get_name() == name and (kind is None or kind in n.get_role_name()))
def has(name, kind=None):
    try: next(n for n in everything(app()) if n.get_name() == name and (kind is None or kind in n.get_role_name())); return True
    except (StopIteration, GLib.Error): return False
def press_node(name, kind="button"): node(name, kind).do_action(0); pump(0.3)
def value(name, field):
    text = next(n for n in rows() if n.split(", ")[0] == name); part = next(p for p in text.split(", ") if p.startswith(field + ": ")); return part.split(": ")[1]
def number(text): return float(text.rstrip("%").replace(",", "").split()[0])
def settle_list(): pump(1.4)

check("the window opens", wait(lambda: "Activity Monitor" in titles(), 10), titles()); check("with processes", wait(lambda: len(rows()) > 8, 8), len(rows())); settle_list(); settle_list(); shot("01-cpu")
loads = [number(value(n, "% CPU")) for n in names()[:8]]; check("the busiest first", loads == sorted(loads, reverse=True), loads)

# --- Finding and a busy process
busy = subprocess.Popen(["python3", "-c", "while True: pass"], cwd="/tmp"); os.symlink("/usr/bin/sleep", "/tmp/larkspur-nap") if not os.path.islink("/tmp/larkspur-nap") else None
nap = subprocess.Popen(["/tmp/larkspur-nap", "600"]); atexit.register(lambda: [p.kill() for p in (busy, nap)]); check("a busy one comes to the top", wait(lambda: any(n.startswith("python3") for n in names()[:3]), 14), names()[:4])
top = next(n for n in names() if n.startswith("python3")); check("with about all of one processor", wait(lambda: 70 < number(value(top, "% CPU")) < 130, 12), value(top, "% CPU")); shot("02-busy")
arch = {"x86_64": "x86-64", "aarch64": "ARM64"}[os.uname().machine]; check("what it was made for", value(top, "Kind") == arch, value(top, "Kind")); check("the subtitle", has("All Processes"))
time.sleep(1.5); before = value(top, "CPU Time"); key(CMD, e.KEY_J); check("deltas from now on", wait(lambda: number(value(top, "CPU Time").replace(":", "")) < number(before.replace(":", "")), 4), (before, value(top, "CPU Time")))
key(CMD, e.KEY_J); check("and all of it again", wait(lambda: number(value(top, "CPU Time").replace(":", "")) >= number(before.replace(":", "")), 4), (before, value(top, "CPU Time")))
key(CMD, e.KEY_F); type_text("larkspur-nap"); check("searching", wait(lambda: names() in (["sleep"], ["larkspur-nap"])), names()); one = names()[0]; shot("03-search")
check("its number is right", value(one, "PID") == str(nap.pid), (value(one, "PID"), nap.pid)); key(e.KEY_ENTER); pump(0.3)

# --- Facts about one
key(CMD, e.KEY_I); info = f"{one} ({nap.pid})"; check("the info window", wait(lambda: info in titles()), titles()); pump(0.8); shot("04-info"); press_node("Program", "tab"); pump(0.4); shot("05-program"); check("says what was started", any("/tmp/larkspur-nap 600" in (n.get_name() or "") for n in everything(app())), [n.get_name() for n in everything(app()) if n.get_role_name() == "label"])
press_node("Memory", "tab"); pump(0.4); check("its memory", has("Real Memory Size") and has("Virtual Memory Size")); shot("05b-memory")
press_node("Open Files", "tab"); pump(0.5); shot("06-files"); press_node("Sample"); check("a sample", wait(lambda: f"Sample of {one}" in titles(), 4), titles())
sample = lambda: next((Atspi.Text.get_text(n.get_text_iface(), 0, -1) for n in everything(next(w for w in windows_of() if title(w) == f"Sample of {one}")) if n.get_name() == "Sample" and n.get_text_iface()), "")
check("says what each thread did", wait(lambda: "TID" in sample() and "Mostly waits in" in sample(), 8), sample()[:300]); check("the nap waits", "nanosleep" in sample() or "hrtimer" in sample(), sample()); check("and its memory is told", "Memory: 0 bytes" not in sample(), sample()[:200]); pump(0.5); shot("06b-sample"); key(CMD, e.KEY_W)
wait(lambda: f"Sample of {one}" not in titles()); key(CMD, e.KEY_W); check("and closes", wait(lambda: info not in titles()), titles())
# --- A signal
hup = subprocess.Popen(["/tmp/larkspur-nap", "601"]); atexit.register(hup.kill); key(CMD, e.KEY_F); key(CMD, e.KEY_A); type_text(str(hup.pid)); wait(lambda: len(names()) == 1); key(e.KEY_ENTER); pump(0.3)
node("More", "button").do_action(0); check("the toolbar's menu", wait(lambda: has("Send Signal to Process…", "menu item"))); pump(0.3); shot("06c-more"); press_node("Send Signal to Process…", "menu item")
check("asks which", wait(lambda: has("Send", "button"))); pump(0.4); shot("06d-signal"); press_node("Send"); check("hangs up", wait(lambda: hup.poll() is not None, 5) and hup.returncode == -signal.SIGHUP, hup.returncode)
key(CMD, e.KEY_F); key(CMD, e.KEY_A); type_text("larkspur-nap"); wait(lambda: names() in (["sleep"], ["larkspur-nap"])); key(e.KEY_ENTER); pump(0.3)

# --- Ending
key(CMD, ALT, e.KEY_Q); check("quitting asks first", wait(lambda: has("Force Quit", "button"))); pump(0.3); shot("07-quit"); check("it still runs", nap.poll() is None); press_node("Cancel"); pump(0.4); check("Cancel leaves it", nap.poll() is None)
key(CMD, ALT, e.KEY_Q); wait(lambda: has("Force Quit", "button")); press_node("Quit"); check("Quit ends it", wait(lambda: nap.poll() is not None, 5), nap.poll()); check("with the gentle signal", nap.returncode == -signal.SIGTERM, nap.returncode); check("and it goes from the list", wait(lambda: not names(), 12), names())
key(CMD, e.KEY_F); key(CMD, e.KEY_A); type_text(str(busy.pid)); wait(lambda: len(names()) == 1); key(e.KEY_ENTER); pump(0.3); key(CMD, ALT, e.KEY_Q); wait(lambda: has("Force Quit", "button")); press_node("Force Quit"); check("Force Quit ends it at once", wait(lambda: busy.poll() is not None, 5) and busy.returncode == -signal.SIGKILL, busy.returncode)
key(CMD, e.KEY_F); key(CMD, e.KEY_A); key(e.KEY_BACKSPACE); check("all again", wait(lambda: len(rows()) > 8))

# --- The tabs
for i, (tab, column) in enumerate((("Memory", "Memory"), ("Energy", "Energy Impact"), ("Disk", "Bytes Written"), ("Network", "Rcvd Bytes"))):
    key(CTRL, CMD, getattr(e, f"KEY_{i + 2}")); check(f"the tab {tab}", wait(lambda: len(rows()) > 3 and f"{column}: " in rows()[0]), rows()[:2]); settle_list(); shot(f"1{i}-{tab.lower()}")
def column(name): return node(name, "column header")
key(CTRL, CMD, e.KEY_2); wait(lambda: "Memory: " in rows()[0]); unit = {"bytes": 1, "byte": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9}; size = lambda t: float(t.split()[0].replace(",", "")) * unit[t.split()[1]]
sizes = [size(value(n, "Memory")) for n in names()[:6]]; check("the largest first", sizes == sorted(sizes, reverse=True), sizes)
column("Process Name").do_action(0); check("by name", wait(lambda: names()[:10] == sorted(names()[:10], key=str.lower)), names()[:10]); column("Memory").do_action(0); pump(0.4)
check("swapped memory", has("Swapped Memory", "column header") and has("Open Files", "column header"))

# --- The tree, the graphs, what is left
key(CTRL, CMD, e.KEY_1); pump(0.5); settings = "/tmp/shell/config/larkspur/activity-monitor.json"
def change(**new):
    now = json.load(open(settings)); now.update(new); open(settings + ".new", "w").write(json.dumps(now)); os.rename(settings + ".new", settings)
change(columns={"cpu": ["load", "time", "ppid", "state", "pid", "user"]}); check("columns as chosen", wait(lambda: has("PPID", "column header") and has("State", "column header") and not has("Threads", "column header")), [n.get_name() for n in everything(app()) if n.get_role_name() == "column header"])
check("the parent's number", value(names()[0], "PPID").isdigit(), rows()[0]); shot("14b-columns"); change(columns={})
change(filter="tree"); check("as a tree", wait(lambda: names()[:1] in (["Kernel"], ["systemd"]), 6), names()[:5]); settle(); shot("15-tree")
click_row = steady(lambda name: (lambda r: r.do_action(0))(row(name))); n = len(rows()); key(CMD, e.KEY_F); key(e.KEY_ENTER); click_row("systemd"); key(e.KEY_LEFT); check("which folds", wait(lambda: len(rows()) < n), (n, len(rows()))); key(e.KEY_RIGHT); check("and unfolds", wait(lambda: len(rows()) >= n - 3), (n, len(rows()))); change(filter="all")
key(CMD, e.KEY_2); check("CPU usage", wait(lambda: "CPU Usage" in titles()), titles()); key(CMD, e.KEY_3); check("CPU history", wait(lambda: "CPU History" in titles()), titles()); pump(1.5); shot("16-graphs")
change(keepsOnTop=True); key(CMD, e.KEY_1); pump(1); check("the CPU windows stay", "CPU Usage" in titles() and "CPU History" in titles(), titles()); shot("16b-on-top"); change(keepsOnTop=False)
for icon in ("cpuHistory", "memory", "network", "cpu"): change(dockIcon=icon); pump(2.5); shot(f"17-dock-{icon}")
change(dockIcon="app"); pump(1)

# --- What it needs itself
pid = int(subprocess.run(["pgrep", "-x", "ActivityMonitor"], capture_output=True, text=True).stdout.split()[0])
def used(): f = open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split(); return (int(f[11]) + int(f[12])) / 100
change(interval=5); time.sleep(2); a = used(); time.sleep(20); b = used(); check("it needs little itself", b - a < 1.2, f"{(b - a) / 20 * 100:.1f} % of a processor"); print(f"it uses {(b - a) / 20 * 100:.1f} % of a processor")
check("nothing went wrong", "crashed" not in open(LOG).read() and "Fatal" not in open(LOG).read(), open(LOG).read()[-600:]); os.remove("/tmp/larkspur-nap")
finish()
