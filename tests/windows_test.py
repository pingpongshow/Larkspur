#!/usr/bin/env python3
"""Sheets, panels, modal windows and moving a busy app's window.

Expects the server with LARKSPUR_DEBUG=1 and the Gallery app on its first page,
logging to /tmp/hello.log.
"""
import os
from rig import *

def focus():
    out = {}
    for line in mdbg.send("focus").splitlines():
        k, _, v = line.partition("=")
        out[k] = v if k in ("key", "main") else [x for x in v.split("|") if x]
    return out
def frame(size):
    """The frontmost window of this size, in the state shown."""
    found = [w for w in windows() if near(w[2:4], size)]
    return found[-1] if found else None
def wait(condition, timeout=4):
    end = time.time() + timeout
    while time.time() < end:
        if condition(): return True
        time.sleep(0.03)
    return bool(condition())
def row(w, n, bar=38):
    """The middle of a row in a Column; rows before it have these heights."""
    heights = [20, 28, 30, 30, 30, 30, 30]
    return w[0] + w[2] / 2, w[1] + bar + 20 + sum(h + 10 for h in heights[:n]) + heights[n] / 2
def same_order(want): got = focus()["order"]; return got == want, got

DOC, SECOND, SHEET, PANEL, MODAL = (420, 368), (300, 198), (320, 136), (200, 136), (300, 138)
check("two documents open", wait(lambda: frame(DOC) and frame(SECOND)), windows())
settle()
doc = frame(DOC); second = frame(SECOND)
check("the newest has the keyboard", focus()["key"] == "Second", focus())
# Out of the way, by its title bar.
drag((second[0] + 150, second[1] + 19), (second[0] + 150 + 620, second[1] + 19 + 300)); settle()
second2 = frame(SECOND)
check("dragging the title bar moves a window", near(second2[:2], (second[0] + 620, second[1] + 300), 3), (second, second2))

# --- A sheet
click(*row(doc, 2)); wait(lambda: frame(SHEET)); time.sleep(0.08); shot("01-sheet-appearing"); settle(); shot("02-sheet")
sheet = frame(SHEET); f = focus()
check("the sheet sits below the title bar, centred", sheet and near(sheet[:2], (doc[0] + 50, doc[1] + 38)), (doc, sheet))
check("it has the keyboard, its document stays the main window", (f["key"], f["main"]) == ("Sheet 1", "Document"), f)
check("only its document has to wait", f["blocked"] == ["Document"], f)
type_text("abc"); check("typing goes into the sheet", value("sheet text: ") == "abc", log()[-3:])
click(doc[0] + 210, doc[1] + 340)
check("the document below does not react", focus()["key"] == "Sheet 1" and value("document text: ") is None, focus())
drag((doc[0] + 300, doc[1] + 19), (doc[0] + 380, doc[1] + 59)); settle()
moved, sheet2 = frame(DOC), frame(SHEET)
check("the document can still be moved", near(moved[:2], (doc[0] + 80, doc[1] + 40), 3), moved)
check("and the sheet goes with it", near(sheet2[:2], (sheet[0] + 80, sheet[1] + 40), 3), sheet2)
click(second2[0] + 150, second2[1] + 100)
check("another document is still usable", focus()["key"] == "Second", focus())
click(moved[0] + 30, moved[1] + 350); ok, got = same_order(["Second", "Document", "Sheet 1"])
check("clicking the document brings both to the front", ok and focus()["key"] == "Sheet 1", got)
key(CMD, e.KEY_M); settle(); shot("03-minimized")
states = {w[2:4]: w[4] for w in windows()}
check("minimizing takes the sheet along", sorted(w[4] for w in windows()) == ["hidden", "minimized", "normal"], windows())
check("and the other document takes over", focus()["key"] == "Second", focus())
thumb = next(w for w in windows() if w[4] == "minimized")
click(thumb[0] + thumb[2] / 2, thumb[1] + thumb[3] / 2); settle()
check("restoring brings it back", frame(SHEET) and focus()["key"] == "Sheet 1", focus())
key(e.KEY_ENTER)
check("Return closes it", wait(lambda: not frame(SHEET)) and wait(lambda: focus()["key"] == "Document"), focus())
check("nothing waits any more", focus()["blocked"] == [], focus())

# --- Two sheets
doc = frame(DOC); click(*row(doc, 3)); settle()
check("a second sheet waits its turn", sum(w[4] == "hidden" for w in windows()) == 1 and focus()["key"] == "Sheet 2", (windows(), focus()))
key(e.KEY_ENTER); wait(lambda: focus()["key"] == "Sheet 3"); settle()
check("then it appears", focus()["key"] == "Sheet 3" and frame(SHEET), (windows(), focus()))
key(e.KEY_ENTER); wait(lambda: not frame(SHEET)); settle()

# --- A panel
click(*row(doc, 1)); type_text("one")
click(*row(doc, 4)); wait(lambda: frame(PANEL)); settle(); shot("04-panel")
panel = frame(PANEL); f = focus()
check("a panel leaves the keyboard to the document", (f["key"], f["main"]) == ("Document", "Document"), f)
type_text("two"); check("which is still being typed into", value("document text: ") == "onetwo", value("document text: "))
px, py = panel[0] + 100, panel[1] + 26
click(px, py + 20 + 28 + 10 + 15); check("its buttons work", wait(lambda: "panel pressed" in log()), log()[-3:])
check("without taking the keyboard", focus()["key"] == "Document", focus())
click(px, py + 34); check("a text field in it takes the keyboard", wait(lambda: focus()["key"] == "Panel 1"), focus())
check("but not the main window", focus()["main"] == "Document", focus())
type_text("pan"); check("and can be typed into", value("panel text: ") == "pan", value("panel text: "))
click(second2[0] + 150, second2[1] + 100); f = focus()
check("the panel stays above every document", f["order"][-1] == "Panel 1" and f["key"] == "Second", f)

# --- A modal window
click(*row(doc, 5)); wait(lambda: frame(MODAL)); settle(); shot("05-modal")
f = focus()
check("a modal window blocks all the others", f["key"] == "Modal" and sorted(f["blocked"]) == ["Document", "Panel 1", "Second"], f)
click(second2[0] + 150, second2[1] + 100)
check("and cannot be bypassed", focus()["key"] == "Modal", focus())
key(e.KEY_ENTER); wait(lambda: not frame(MODAL))
check("closing it gives the keyboard back", wait(lambda: focus()["key"] in ("Document", "Second")) and focus()["blocked"] == [], focus())

# --- A frozen app
click(doc[0] + 30, doc[1] + 350); click(*row(doc, 6)); wait(lambda: "frozen" in log()); time.sleep(0.2)
start = time.time()
drag((doc[0] + 300, doc[1] + 19), (doc[0] + 220, doc[1] + 60)); now = frame(DOC)
check("a frozen app's window can be moved", near(now[:2], (doc[0] - 80, doc[1] + 41), 3), now)
click(now[0] + 300, now[1] + 19, times=2); time.sleep(0.6)
check("and zoomed", any(w[4] == "zoomed" for w in windows()), windows())
check("while it was still frozen", "thawed" not in log(), time.time() - start)
wait(lambda: "thawed" in log(), 8); settle()
check("it catches up afterwards", wait(lambda: any(w[4] == "zoomed" and w[2] == int(WIDTH) for w in windows())), windows())
shot("06-zoomed")
z = next(w for w in windows() if w[4] == "zoomed"); click(WIDTH / 2, z[1] + 19, times=2); time.sleep(0.2); settle()
check("double-clicking again returns it", near(frame(DOC)[:2], now[:2], 3) if frame(DOC) else False, (now, windows()))

# --- Resizing from inside the edge, and closing
doc = frame(DOC)
drag((doc[0] + doc[2] - 2, doc[1] + 200), (doc[0] + doc[2] + 60, doc[1] + 200)); settle()
check("edges can be dragged", near(windows()[-2][2:4], (482, 368), 3) or any(near(w[2:4], (482, 368), 3) for w in windows()), windows())
key(CMD, e.KEY_W)
check("Command-W closes the document", wait(lambda: "document closed" in log()), log()[-2:])
check("the server is still there", mdbg.send("screen") != "")
finish()
