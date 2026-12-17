#!/usr/bin/env python3
"""Logs: what is there, what comes, searching, one program only, errors, crashes and saving. SHELL_BAR=1."""
from app_rig import *
app = App("Logs", "Logs", "/tmp/logs-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home)
MARK = f"lark{int(time.time())}"
def log(text, *extra): subprocess.run(["logger", "-t", "larktest", *extra, text], check=True)
def crash(text):
    entry = f"MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1\nPRIORITY=2\nSYSLOG_IDENTIFIER=systemd-coredump\nCOREDUMP_EXE=/usr/bin/larkcrash\nMESSAGE={text}\n"
    subprocess.run(["logger", "--journald"], input=entry, text=True, check=True)
def text_of(b): return b.decode() if isinstance(b, bytes) else b or ""
def says(part): return any(part in t for t in steady(app.said)())
def sees(name, part, time=8): check(name, wait(lambda: says(part), time), [t[:60] for t in steady(app.said)()][-40:])
for i in range(3): log(f"{MARK} before {i}")
log(f"{MARK} broken (a.b)", "-p", "user.err"); crash(f"{MARK} Process 12 (larkcrash) dumped core.")

app.launch(); sees("the newest are shown", f"{MARK} before 2", 12); settle(); pump(0.4); shot("1-all")
log(f"{MARK} while open"); sees("new ones come by themselves", f"{MARK} while open")
app.press("Pause"); log(f"{MARK} in the pause"); pump(1.2); check("not in the pause", not says(f"{MARK} in the pause")); app.press("Go On"); sees("but after it", f"{MARK} in the pause")
key(CMD, e.KEY_F); type_text(f"{MARK} broken"); check("searching finds one", wait(lambda: says(f"{MARK} broken (a.b)") and not says(f"{MARK} in the pause"), 15), app.said()[-30:]); settle(); shot("2-search")
key(e.KEY_ENTER); key(e.KEY_HOME); sees("all of it below", "user.err" if False else "process "); settle(); pump(0.3); shot("3-detail")
key(CMD, e.KEY_C); check("it is copied", wait(lambda: f"Error\tlarktest\t{MARK} broken (a.b)" in text_of(copied(app))), copied(app))
key(CMD, e.KEY_F); key(CMD, e.KEY_A); type_text(f"process:larktest {MARK} -pause -broken"); check("words of the Mac: one program, and words left out", wait(lambda: says(f"{MARK} while open") and not says(f"{MARK} in the pause") and not says(f"{MARK} broken"), 15), app.said()[-30:]); settle(); shot("2b-terms")
key(CMD, e.KEY_A); type_text(f"type:error {MARK}"); check("and one type", wait(lambda: says(f"{MARK} broken") and not says(f"{MARK} while open"), 15), app.said()[-30:])
key(CMD, e.KEY_F); key(CMD, e.KEY_A); key(e.KEY_BACKSPACE); sees("all again", f"{MARK} while open"); settle()
app.press("Warnings and Errors"); check("errors only", wait(lambda: says(f"{MARK} broken") and not says(f"{MARK} while open")), app.said()[-30:]); settle(); shot("4-errors")
app.press("Crashes"); sees("crashes", "dumped core"); settle(); shot("5-crashes")
app.press("Kernel"); sees("the kernel", "kernel"); settle(); shot("6-kernel"); app.press("All Messages"); settle(); pump(0.5)
app.press("Clear"); check("an empty view", wait(lambda: not says(MARK)), app.said()[-30:]); log(f"{MARK} last"); sees("which fills again", f"{MARK} last")
FILE = app.home + "/messages.txt"; key(CMD, e.KEY_S); app.answer_dialog(FILE); check("they are saved", wait(lambda: os.path.exists(FILE) and f"{MARK} last" in open(FILE).read()), os.path.exists(FILE))
key(CMD, e.KEY_W); pump(0.6); check("nothing reads on", not subprocess.run(["pgrep", "-u", str(os.getuid()), "-f", "journalctl.*--follow"], capture_output=True, text=True).stdout.strip())
check("nothing crashed", not app.crashed(), app.crashed()); finish()
