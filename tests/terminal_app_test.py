#!/usr/bin/env python3
"""Our Terminal. Expects SHELL_BAR=1 TERMINAL=1."""
import atexit, re
from dock_rig import *
HOME = "/tmp/terminal-home"; TAB = e.KEY_TAB
wheel = UInput({e.EV_KEY: [e.BTN_LEFT], e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL]}, name="larkspur-test-wheel"); time.sleep(0.8)
def app(): return next(a for a in children(Atspi.get_desktop(0)) if a.get_name() == "Terminal")
def role(n): return n.get_role_name()
def tops(): return children(app())
def front(): return next(w for w in tops() if w.get_state_set().contains(Atspi.StateType.ACTIVE))
def title():
    try: return front().get_name()
    except (StopIteration, GLib.Error): return ""
def nodes(kind=None, name=None): return [n for w in tops() for n in everything(w) if (kind is None or role(n) == kind) and (name is None or n.get_name() == name)]
def screen():
    # The text may change between asking how long it is and reading it.
    for _ in range(5):
        try:
            n = next(n for n in everything(front()) if role(n) == "terminal"); n.clear_cache_single()
            t = n.get_text_iface(); return Atspi.Text.get_text(t, 0, Atspi.Text.get_character_count(t))
        except GLib.Error: time.sleep(0.1)
    return ""
def lines(): return [l.rstrip() for l in screen().split("\n")]
def shows(text, timeout=5): return wait(lambda: text in screen(), timeout)
def frames(): return [w for w in windows() if w[5] in ("Terminal", "org.larkspur.Terminal") and w[4] not in ("hidden", "minimized")]
def spot(n, dx=0.5, dy=0.5):
    n.clear_cache_single(); r, at = n.get_extents(Atspi.CoordType.WINDOW), frames()[-1]
    return at[0] + r.x + r.width * dx, at[1] + r.y + r.height * dy
def tabs(): return [n.get_name() for n in nodes("page tab")]
def button(name): return next(iter(nodes("button", name) + nodes("push button", name)))
env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
def copied(): return subprocess.run(["wl-paste", "-n"], env=env, capture_output=True, timeout=5).stdout.decode()
holder = []
def put(text):
    p = subprocess.Popen(["wl-copy", "-f"], env=env, stdin=subprocess.PIPE); p.stdin.write(text.encode()); p.stdin.close(); holder.append(p); atexit.register(p.kill); time.sleep(0.25)
def run(command): put(command); key(CMD, e.KEY_V); time.sleep(0.15); key(e.KEY_ENTER)
def cell(line, column):
    """Where a character is, from the first line that can be seen."""
    n = next(n for n in everything(front()) if role(n) == "terminal"); t = n.get_text_iface(); text = screen().split("\n")
    i = sum(len(l) + 1 for l in text[:line]) + column; r = Atspi.Text.get_character_extents(t, i, Atspi.CoordType.WINDOW); at = frames()[-1]
    return at[0] + r.x + r.width / 2, at[1] + r.y + r.height / 2

check("it opens with a shell", wait(lambda: title() == "~ — bash — 80×24", 8), title()); check("which waits for something to do", wait(lambda: lines()[0] == "$"), screen()[:200])
time.sleep(0.5); shot("01-open")
type_text("echo Hello World"); key(e.KEY_ENTER); check("what one types runs", wait(lambda: lines()[:3] == ["$ echo Hello World", "Hello World", "$"]), lines()[:4])
type_text("xyz"); key(CTRL, e.KEY_U); type_text("echo one two"); key(ALT, e.KEY_LEFT); type_text("and "); key(CMD, e.KEY_LEFT); key(CMD, e.KEY_RIGHT); type_text(" three"); key(e.KEY_ENTER); check("Option and Command keys edit the line", shows("\none and two three"), lines())
run(r'''printf '\e[1mBold\e[0m \e[3mItalic\e[0m \e[4mUnder\e[0m \e[4:3mCurly\e[0m \e[9mStruck\e[0m \e[7mReverse\e[0m\n'; for i in 0 1 2 3 4 5 6 7; do printf "\e[3${i}m████\e[9${i}m████\e[0m "; done; echo; for i in $(seq 0 60); do printf "\e[48;2;$((i*4));80;$((255-i*4))m "; done; printf '\e[0m\n┌──┬──┐\n│é │中文│ 👍🏽 ⣿ ▁▂▃▄▅▆▇█\n└──┴──┘\n' ''')
check("boxes, accents and wide letters", shows("│é │中文│"), lines()); time.sleep(0.4); shot("02-colours")

# --- History
run("clear; seq 1 500"); wait(lambda: "\n500\n" in screen()); check("the end shows", "499" in lines(), lines()[:3]); key(e.KEY_PAGEUP); settle(); time.sleep(0.4); up = lines(); check("Page Up goes back", "499" not in up and "470" in up, up[:3])
key(CMD, e.KEY_HOME); check("to the start", wait(lambda: "1" in lines() and "2" in lines()), lines()[:3]); settle(); type_text("x"); check("typing goes to the end", wait(lambda: any(l == "$ x" for l in lines())), lines()[-3:]); key(e.KEY_BACKSPACE)
run("sleep 1; seq 501 900"); time.sleep(0.2); x, y, w, h = frames()[-1][:4]; move(x + w / 2, y + h / 2)
key(e.KEY_PAGEUP); time.sleep(0.5); settle(); before = lines(); time.sleep(1.3); check("what one reads stays where it is", lines()[2:8] == before[2:8], (before[2:5], lines()[2:5])); shot("03-history")
key(CMD, e.KEY_END); check("and the end is further down", wait(lambda: "900" in lines()), lines()[-3:])
key(CMD, e.KEY_K); check("cleared", wait(lambda: lines()[0] == "$" and "900" not in screen()), lines()[:3])

# --- Selecting, copying, links
run("clear; echo alpha beta-gamma delta; echo see https://example.org/a_b?c=1, or not"); wait(lambda: "alpha beta-gamma delta" == lines()[0]); time.sleep(0.2)
click(*cell(0, 8), times=2); time.sleep(0.2); key(CMD, e.KEY_C); time.sleep(0.2); check("a double click takes a word", copied() == "beta-gamma", copied()); shot("04-selected")
click(*cell(0, 8), times=3); time.sleep(0.2); key(CMD, e.KEY_C); time.sleep(0.2); check("a triple click the line", copied().strip() == "alpha beta-gamma delta", copied())
drag(cell(0, 6), cell(1, 6)); key(CMD, e.KEY_C); time.sleep(0.2); check("dragging takes what is between", copied().startswith("beta-gamma delta\nsee ht"), copied())
move(*cell(1, 12)); keyboard.write(e.EV_KEY, CMD, 1); keyboard.syn(); time.sleep(0.4); shot("05-link"); check("a link is for pointing at", wait(lambda: "ointer" in cursor() or "and" in cursor()), cursor()); keyboard.write(e.EV_KEY, CMD, 0); keyboard.syn()
move(*cell(1, 12)); mouse.write(e.EV_KEY, e.BTN_RIGHT, 1); mouse.syn(); time.sleep(0.05); mouse.write(e.EV_KEY, e.BTN_RIGHT, 0); mouse.syn(); wait(lambda: nodes("menu item", "Copy Link")); time.sleep(0.3); shot("06-menu")
nodes("menu item", "Copy Link")[-1].do_action(0); time.sleep(0.4); check("its address", copied() == "https://example.org/a_b?c=1", copied())
put("echo first\necho second"); key(CMD, e.KEY_V); time.sleep(0.5); check("pasted lines wait for Return", "\nfirst" not in screen() and "echo second" in screen(), lines()[-6:]); key(e.KEY_ENTER); check("and then run", shows("\nsecond"), lines())

# --- Programs that fill the screen
run("seq 1 300 | less"); wait(lambda: lines()[0] == "1"); type_text(" "); check("less goes on with Space", wait(lambda: lines()[0] == "24"), lines()[0]); x, y, w, h = frames()[-1][:4]; move(x + w / 2, y + h / 2)
mouse2 = UInput({e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL, e.REL_WHEEL_HI_RES], e.EV_KEY: [e.BTN_LEFT]}, name="larkspur-test-wheel"); time.sleep(0.8)
for _ in range(2): mouse2.write(e.EV_REL, e.REL_WHEEL, -1); mouse2.write(e.EV_REL, e.REL_WHEEL_HI_RES, -120); mouse2.syn(); time.sleep(0.1)
check("the wheel moves it", wait(lambda: lines()[0] not in ("24", "")), lines()[0]); check("the title says so", "less" in title(), title()); type_text("q"); check("and what was there comes back", wait(lambda: "second" in screen()), lines())
run(r"printf '\e[?1000h\e[?1006h'; cat -v"); time.sleep(0.4); click(*cell(2, 1)); check("programs get clicks", shows("^[[<0;"), lines()[-3:]); key(CTRL, e.KEY_C); run(r"printf '\e[?1000l\e[?1006l'; clear"); time.sleep(0.3)

# --- Finding
run("clear; seq 1 400"); wait(lambda: "400" in lines()); key(CMD, e.KEY_F); wait(lambda: button("Done")); time.sleep(0.2); type_text("77"); check("finding goes to the last one", wait(lambda: "377" in lines()), lines()[:3]); time.sleep(0.5); shot("07-found")
key(e.KEY_ENTER); check("Return to the one before", wait(lambda: "277" in lines()), lines()[:3]); type_text("77"); check("and says if there is none", wait(lambda: nodes("label", "Not found") or nodes("static", "Not found")), [n.get_name() for n in nodes("label")]); key(e.KEY_ESC); key(e.KEY_ESC); time.sleep(0.3)
check("Escape puts it away", wait(lambda: not nodes("button", "Done") and not nodes("push button", "Done"))); run("clear"); wait(lambda: lines()[0] == "$")

# --- Marks, as on the Mac: every command is marked, Command-Up and Down go from one to the next
run("echo marked-one"); run("seq 1 60"); run("echo marked-two"); check("commands run", shows("\nmarked-two"), lines()[-4:]); time.sleep(0.3)
key(CMD, e.KEY_UP); time.sleep(0.5); key(CMD, e.KEY_UP); check("Command-Up goes back command by command", wait(lambda: lines()[0].endswith("seq 1 60")), lines()[:2]); time.sleep(0.2); shot("07b-mark")
key(CMD, SHIFT, e.KEY_A); time.sleep(0.2); key(CMD, e.KEY_C); time.sleep(0.3); c = copied()
check("Select Between Marks takes a command and what it wrote", c.splitlines()[0].endswith("seq 1 60") and c.rstrip().endswith("60") and "marked-two" not in c, c[-80:])
key(CMD, e.KEY_DOWN); time.sleep(0.4); key(CMD, e.KEY_DOWN); check("Command-Down comes back to the end", wait(lambda: lines()[-1].startswith("$") or lines()[-2].endswith("marked-two") or "$" in lines()[-1]), lines()[-3:]); run("clear"); wait(lambda: lines()[0] == "$")

# --- Shell › New Command, in a window of its own
count0 = len(frames()); key(CMD, SHIFT, e.KEY_N); check("New Command asks for one", wait(lambda: button("Run"))); time.sleep(0.3); put("echo ran-by-itself | tr a-z A-Z; sleep 30"); key(CMD, e.KEY_V); time.sleep(0.2); key(e.KEY_ENTER)
check("it runs in a new window, in the shell", wait(lambda: len(frames()) == count0 + 1 and shows("RAN-BY-ITSELF"), 8), lines()[:3]); time.sleep(0.3); shot("07c-command"); key(CMD, e.KEY_W); check("closing asks, as it runs", wait(lambda: nodes("button", "Cancel") or nodes("push button", "Cancel"), 4)); time.sleep(0.3); key(e.KEY_ENTER)
check("and closes", wait(lambda: len(frames()) == count0), frames())

# --- Tabs
run("cd Work/My*"); check("the title says where", wait(lambda: title().startswith("My Project — bash")), title()); key(CMD, e.KEY_T); check("a new tab in the same folder", wait(lambda: len(tabs()) == 2 and title().startswith("My Project")), (tabs(), title())); time.sleep(0.5)
run("sleep 60"); check("named after what runs", wait(lambda: tabs()[1] == "sleep"), tabs()); time.sleep(0.4); shot("08-tabs"); key(CTRL, TAB); check("Control-Tab to the next", wait(lambda: "cd Work" in screen() or "My Project" in title() and "sleep" not in title()), title())
key(CMD, e.KEY_2); wait(lambda: "sleep" in title()); key(CMD, e.KEY_W); check("closing asks if something runs", wait(lambda: button("Cancel")), [n.get_name() for n in nodes("button")]); time.sleep(0.4); shot("09-asks"); key(e.KEY_ESC); time.sleep(0.4); check("and can be called off", len(tabs()) == 2, tabs())
sleeping = lambda: subprocess.run(["pgrep", "-x", "sleep"], capture_output=True, text=True).stdout.split(); check("it still runs", len(sleeping()) >= 1); n = len(sleeping()); key(CMD, e.KEY_W); wait(lambda: button("Cancel")); settle(); time.sleep(0.2); key(e.KEY_ENTER); check("closed", wait(lambda: tabs() == [] and len(sleeping()) < n), (tabs(), sleeping()))
key(CMD, e.KEY_T); wait(lambda: len(tabs()) == 2); time.sleep(0.3); key(CTRL, e.KEY_D); check("a tab goes with its shell", wait(lambda: tabs() == []), tabs())

# --- Split panes, as on the Mac: the same terminal twice, the upper part to read further up
run("clear; seq 1 300"); shows("300"); high = lambda: int(re.search(r"×(\d+)", title()).group(1)); h = high(); terms = lambda: nodes("terminal")
def text(n):
    for _ in range(5):
        try: n.clear_cache_single(); t = n.get_text_iface(); return [l.strip() for l in Atspi.Text.get_text(t, 0, Atspi.Text.get_character_count(t)).split("\n")]
        except GLib.Error: time.sleep(0.1)
    return []
key(CMD, e.KEY_D); check("Command-D splits it", wait(lambda: len(terms()) == 2), len(terms())); check("the screen is the lower part", wait(lambda: high() < h * 0.6), (h, title()))
# The views span all they can scroll to, so the window says where the upper part is.
fx, fy, fw, fh = frames()[-1][:4]; move(fx + fw / 2, fy + 60 + (fh - 60) / 4); time.sleep(0.1)
# A turn of the wheel away from oneself is up.
for _ in range(80): wheel.write(e.EV_REL, e.REL_WHEEL, -1); wheel.syn(); time.sleep(0.02)
check("the upper part reads further up", wait(lambda: any("12" in text(n) for n in terms())), [text(n)[:3] for n in terms()])
up = next((n for n in terms() if "12" in text(n)), terms()[0]); down = next(n for n in terms() if n is not up)
check("as the lower part stays at the end", "300" in text(down), text(down)[-4:])
check("and is the lower one", spot(down, dy=1)[1] > fy + fh / 2, (spot(down, dy=1), (fy, fh)))
run("echo below-$((6*7))"); check("while it goes on below", wait(lambda: "below-42" in text(down)) and "below-42" not in text(up), text(down)[-3:]); time.sleep(0.3); shot("08b-split")
key(CMD, SHIFT, e.KEY_D); check("Shift-Command-D closes it", wait(lambda: len(terms()) == 1) and wait(lambda: high() >= h - 1), (len(terms()), title())); run("clear")

# --- Sizes, settings
wide = lambda: int(re.search(r"(\d+)×", title()).group(1)); n = wide(); key(CMD, e.KEY_EQUAL); key(CMD, e.KEY_EQUAL); check("bigger letters, fewer of them", wait(lambda: wide() < n), title()); run("clear; tput cols"); check("the shell knows", wait(lambda: lines()[0] == str(wide())), (lines()[:3], title())); key(CMD, e.KEY_0); check("back", wait(lambda: wide() == n), title())
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: nodes("radio button", "Ocean"))); time.sleep(0.6); shot("10-settings"); nodes("radio button", "Ocean")[0].do_action(0); time.sleep(0.6); shot("11-ocean"); stored = lambda: json.load(open(HOME + "/.config/larkspur/terminal.json")); check("kept", wait(lambda: stored()["theme"] == "Ocean"))
nodes("radio button", "Basic")[0].do_action(0); time.sleep(0.5); key(CMD, e.KEY_W); check("Command-W closes the settings, not the Terminal", wait(lambda: not nodes("radio button", "Ocean")) and len(frames()) == 1 and wait(lambda: "×" in title()), frames())

# --- Windows and commands from elsewhere
program = os.path.expanduser("~/larkspur/apps/Terminal/.build/release/Terminal"); call = {**env, "HOME": HOME, "CFFIXED_USER_HOME": HOME}
count = lambda: len(frames()); n = count(); key(CMD, e.KEY_N); check("another window", wait(lambda: count() == n + 1), frames()); key(CMD, e.KEY_W); check("closed without asking", wait(lambda: count() == n), frames())
r = subprocess.run([program, "-e", "sh", "-c", "pwd; echo it ran; exit 3"], cwd="/usr/share", env=call, timeout=10); check("a command from elsewhere", r.returncode == 0 and wait(lambda: any("it ran" in (lambda t: Atspi.Text.get_text(t, 0, Atspi.Text.get_character_count(t)))(n.get_text_iface()) for n in nodes("terminal"))), r); wait(lambda: count() == n + 1)
click(frames()[-1][0] + 200, frames()[-1][1] + 100); check("in its folder, and it says how it ended", shows("/usr/share") and shows("[Process ended with code 3]"), lines()[:5]); time.sleep(0.3); shot("12-ended"); key(CMD, e.KEY_W); wait(lambda: count() == n)
subprocess.run([program, "/tmp/terminal-home/Documents"], env=call, timeout=10); check("a folder from elsewhere", wait(lambda: any(w.get_name().startswith("Documents — bash") for w in tops())), [w.get_name() for w in tops()]); wait(lambda: count() == n + 1); click(frames()[-1][0] + 200, frames()[-1][1] + 100); key(CMD, e.KEY_W); wait(lambda: count() == n); click(frames()[-1][0] + 200, frames()[-1][1] + 100)

# --- A flood
run("clear; time (yes 'the quick brown fox jumps over the lazy dog' | head -n 1500000)"); t = time.time(); ok = shows("real", 60); print(f"      66 MB in {time.time() - t:.1f} s"); check("a flood gets through", ok and time.time() - t < 25, lines()[-5:])
run("yes"); time.sleep(1); t = time.time(); key(CTRL, e.KEY_C); check("Control-C stops one at once", wait(lambda: lines()[-1].endswith("$") or any(l.endswith("^C") for l in lines()), 3) and time.time() - t < 1.5, (time.time() - t, lines()[-3:])); stats("a flood")
run("clear"); key(CMD, e.KEY_Q); check("it quits", wait(lambda: count() == 0), frames())
check("without trouble", "rror" not in open(LOG).read() and "rash" not in open(LOG).read(), open(LOG).read()[-600:])
finish()
