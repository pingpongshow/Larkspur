#!/usr/bin/env python3
"""The Calculator: keys on the screen and on the keyboard, every mode, history, clipboard. SHELL_BAR=1."""
import http.server, threading
from app_rig import *
class Bank(http.server.BaseHTTPRequestHandler):
    """In place of the European Central Bank."""
    def do_GET(self):
        self.send_response(200); self.end_headers()
        self.wfile.write(b"<Cube><Cube time='2026-12-11'>" + b"".join(b"<Cube currency='%s' rate='%s'/>" % p for p in ((b"USD", b"1.25"), (b"JPY", b"160"), (b"GBP", b"0.8"), (b"CHF", b"0.95"), (b"SEK", b"11"), (b"CAD", b"1.5"))) + b"</Cube></Cube>")
    def log_message(self, *a): pass
bank = http.server.HTTPServer(("127.0.0.1", 0), Bank); threading.Thread(target=bank.serve_forever, daemon=True).start()
app = App("Calculator", "Calculator", "/tmp/calculator-home"); shutil.rmtree(app.home, ignore_errors=True); os.makedirs(app.home)
app.env.update(LANG="en_US.UTF-8", XDG_CACHE_HOME=app.home + "/.cache", LARKSPUR_RATES=f"http://127.0.0.1:{bank.server_port}")
def results(): return [n.get_name().replace("-", "−") for n in app.nodes() if n.get_description() == "Result"]
def shows(text, i=0): return wait(lambda: steady(results)()[i:i + 1] == [text], 4)
def expect(name, text, i=0): check(name, shows(text, i), steady(results)())
def typed(text):
    for c in text: key(*{"+": (SHIFT, e.KEY_EQUAL), "*": (SHIFT, e.KEY_8), "(": (SHIFT, e.KEY_9), ")": (SHIFT, e.KEY_0), "%": (SHIFT, e.KEY_5), "^": (SHIFT, e.KEY_6), "!": (SHIFT, e.KEY_1), "-": (e.KEY_MINUS,)}.get(c) or (PLAIN.get(c) or getattr(e, "KEY_" + c.upper()),))
    pump(0.15)
def stored(): return json.load(open(app.home + "/.config/larkspur/calculator.json"))
def size(): return tuple(round(v) for v in app.frames()[-1][2:4])
import json

app.launch(); check("it starts", wait(lambda: app.nodes("Equals", BUTTON), 12), app.said()); settle(); pump(0.4); shot("1-basic"); basic = size()
for name in ("7", "Multiply", "8"): app.press(name)
expect("the keys write", "7 × 8"); app.press("Equals"); expect("and work it out", "56"); shot("2-result")
typed("12.5*4="); expect("so does the keyboard", "50"); typed("200+10%="); expect("percent of what is before it", "220"); key(e.KEY_ESC); expect("Escape clears", "0")
typed("0.1+0.2"); key(e.KEY_ENTER); expect("Return is =", "0.3"); key(e.KEY_BACKSPACE); expect("Delete brings the sum back", "0.1 + 0.2"); key(CMD, e.KEY_Z); expect("as undo does", "0.3"); typed("8/0="); expect("nothing is divided by zero", "Cannot divide by zero"); shot("3-zero"); key(e.KEY_ESC)
typed("123456789012345"); settle(); shot("4-long"); typed("*987654321987654321*12345678"); settle(); shot("5-longer"); key(e.KEY_ESC)

# --- Clipboard
typed("1234.5*2="); key(CMD, e.KEY_C); check("copied without separators", wait(lambda: copied(app) == b"2469"), copied(app)); put(app, " 1,250.75 "); key(CMD, e.KEY_V); expect("pasted with them", "1,250.75"); put(app, "nothing"); key(CMD, e.KEY_V); pump(0.3); expect("only numbers are", "1,250.75"); key(e.KEY_ESC)

# --- History
key(CMD, e.KEY_Y); check("the history opens beside it", wait(lambda: size()[0] == basic[0] + 220), size()); settle(); pump(0.3); shot("6-history")
check("with what was done", app.has("200 + 10% = 220", BUTTON) and app.has("Today"), app.said()); app.press("7 × 8 = 56"); expect("one comes back with a click", "56"); typed("+4="); expect("and goes on", "60")
app.press("Clear"); check("it can be cleared", wait(lambda: app.has("No History") and stored()["history"] == []), app.said()); key(CMD, e.KEY_Y); check("and closed", wait(lambda: size() == basic), size())

# --- Scientific
key(CMD, e.KEY_2); check("the scientific one is wider", wait(lambda: size()[0] > 2 * basic[0]), size()); settle(); pump(0.3); shot("7-scientific")
typed("30"); app.press("Sine"); expect("a function takes the number", "sin(30)"); typed("="); expect("in degrees", "0.5"); key(e.KEY_ESC); typed("s30"); settle(); shot("8-open"); typed("="); expect("or comes before it", "0.5"); typed("5!="); expect("factorial", "120")
app.press("Use Radians"); key(e.KEY_ESC); app.press("Pi"); app.press("Sine"); typed("="); expect("in radians", "0"); app.press("Use Degrees"); app.press("Second Functions"); check("there are second functions", wait(lambda: app.has("Inverse Sine", BUTTON))); typed("1"); app.press("Inverse Sine"); typed("="); expect("which go back", "90"); settle(); shot("9-second"); app.press("Second Functions", None)
app.press("Memory Add"); typed("2"); check("the memory", wait(lambda: app.nodes("Memory Recall", BUTTON)[0].get_state_set().contains(Atspi.StateType.SENSITIVE))); key(e.KEY_ESC); app.press("Memory Recall"); expect("remembers", "90"); typed("2^10="); key(e.KEY_ESC); typed("2^10="); expect("powers", "1,024")

# --- Programmer
key(CMD, e.KEY_3); expect("the number goes along", "1,024"); settle(); pump(0.3); shot("10-programmer"); app.press("Hex", None); expect("in another base", "400");
key(e.KEY_ESC); typed("ff"); expect("letters are digits", "FF"); app.press("One’s Complement"); expect("all bits turned", "FFFF FFFF FFFF FF00"); settle(); shot("11-hex")
pop = app.nodes(None, ("combo box",)); check("a size to choose", pop, app.said()); pop[0].do_action(0); pump(0.4); app.pick("8 Bits"); expect("cuts it", "0"); key(e.KEY_ESC)
field = app.nodes(None, TEXT)[0]; x, y, w, h = app.place(field); click(x + w - 5, y + 50); expect("a click turns a bit", "1"); settle(); shot("12-bits"); app.press("Dec", None)

# --- Convert
key(CMD, e.KEY_4); check("units", wait(lambda: len(results()) == 2)); key(e.KEY_ESC); typed("10"); expect("what is typed", "10"); expect("in miles", "6.213711922", 1); settle(); pump(0.3); shot("13-convert"); app.press("Swap Units"); expect("and the other way", "16.09344", 1)
def popup(label, choice): next(n for n in app.nodes(label, ("combo box",))).do_action(0); pump(0.4); app.pick(choice)
popup("Measure", "Temperature"); typed("0"); expect("a hundred degrees", "212", 1); popup("Measure", "Currency"); expect("currencies, with the rates of a bank", "80", 1); settle(); pump(0.3); shot("14-currency"); check("and from when", any("December" in t for t in app.said()), app.said())
popup("To", "Japanese Yen (JPY)"); expect("into another one", "12,800", 1); key(CMD, e.KEY_C); check("the result is copied", wait(lambda: copied(app) == b"12800"), copied(app))

# --- It remembers
key(CMD, e.KEY_W); check("the window closes", wait(lambda: not app.frames())); app.launch(); check("the mode stays", wait(lambda: len(results()) == 2, 12), app.said()); key(CMD, e.KEY_1); check("back to the small one", wait(lambda: size() == basic), size())
conf = app.home + "/.config/larkspur/calculator.json"; c = json.load(open(conf)); c["places"] = 2; json.dump(c, open(conf, "w")); pump(0.6); key(e.KEY_ESC); typed("2/3="); expect("Decimal Places shows as many digits", "0.67")
pump(1.5); c = json.load(open(conf)); c["places"] = -1; json.dump(c, open(conf, "w")); pump(0.6); expect("and Automatic all there are", "0.666666666666667"); check("nothing crashed", not app.crashed(), app.crashed()); finish()
