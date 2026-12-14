#!/usr/bin/env python3
"""Reminders: lists, writing, ticking off, parts, details, moving, searching, and what others write. SHELL_BAR=1 FILES=1."""
import json, datetime as dt
from app_rig import *
app = App("Reminders", "Reminders", "/tmp/reminders-home"); shutil.rmtree(app.home, ignore_errors=True)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=app.home + "/.local/share"); BOOKS = app.home + "/.local/share/larkspur/books"
today = dt.date.today(); D = lambda n: today + dt.timedelta(n)
def book(id, name, color, kinds=("tasks",), **more): os.makedirs(f"{BOOKS}/{id}"); json.dump(dict(id=id, name=name, color=color, kinds=list(kinds), **more), open(f"{BOOKS}/{id}/about.json", "w"))
def put(b, uid, title, *more): open(f"{BOOKS}/{b}/{uid}.ics", "w").write("\r\n".join(["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:test", "BEGIN:VTODO", f"UID:{uid}", "DTSTAMP:20260101T000000Z", f"SUMMARY:{title}", *more, "END:VTODO", "END:VCALENDAR", ""]))
def due(d): return f"DUE;VALUE=DATE:{d:%Y%m%d}" if not isinstance(d, dt.datetime) else f"DUE:{d:%Y%m%dT%H%M%S}"
def sort(n): return f"X-APPLE-SORT-ORDER:{n}"
book("home", "Home", "#3B82F6"); book("shop", "Shopping", "#10B981", order=1); book("work", "Work", "#EF4444", order=2); book("shared", "Shared", "#8B5CF6", isReadOnly=True, order=3)
put("home", "plants", "Water the plants", due(today), "RRULE:FREQ=WEEKLY", sort(1)); put("home", "bill", "Pay the electricity bill", due(D(-2)), "PRIORITY:1", sort(2)); put("home", "call", "Call Grandma", due(dt.datetime.combine(D(1), dt.time(18))), sort(3))
for i, name in enumerate(("Bread", "Olive oil", "Tomatoes", "Coffee")): put("shop", name.split()[0].lower(), name, sort(1000 * (i + 1)))
put("work", "report", "Finish the report", due(D(5)), "DESCRIPTION:With the numbers of the last quarter\\nand the new charts", "X-LARKSPUR-FLAGGED:1", sort(1)); put("work", "charts", "Draw the charts", "RELATED-TO;RELTYPE=PARENT:report", sort(1)); put("work", "old", "Book the room", "STATUS:COMPLETED", "COMPLETED:20261201T100000Z", sort(2))
put("shared", "fixed", "Not ours", sort(1))
def files(b): return sorted(f for f in os.listdir(f"{BOOKS}/{b}") if f.endswith(".ics"))
def read(b, name): return open(f"{BOOKS}/{b}/{name}").read().replace("\r\n ", "").replace("\r\n", "\n")
def holding(text): return [(b, f) for b in sorted(os.listdir(BOOKS)) for f in files(b) if f"SUMMARY:{text}\n" in read(b, f)]
def file(text): h = holding(text); return read(*h[0]) if h else ""
def rows(part=""): return [n for n in steady(app.nodes)(None, ("list item",)) if n.get_name().startswith(part)]
def names(): return [n.get_name().split(", ")[0] for n in rows()]
def there(name, part, time=5): check(name, wait(lambda: rows(part), time), steady(app.said)())
def gone(name, part): check(name, wait(lambda: not rows(part), 6), names())
def go(part): [n for n in steady(app.nodes)(None, ("radio button",)) if n.get_name().startswith(part)][0].do_action(0); pump(0.4); settle()
def words(part): x, y, w, h = app.place(rows(part)[0]); return x + 80, y + 15
def circle(part): return [n for n in steady(app.nodes)(None, ("check box",)) if n.get_name().startswith(part)][0]
SWITCH = ("toggle button", "switch")
def picture(name): settle(); pump(0.4); shot(name)
def type_over(s): key(CMD, e.KEY_A); type_text(s)

# --- What is there
run = app.launch(); there("it starts with today", "Water the plants, ", 12); picture("1-today"); check("late ones first", names() == ["Pay the electricity bill", "Water the plants"], names()); check("with their words", any("Yesterday" not in n.get_name() and "high priority" in n.get_name() and "Home" in n.get_name() for n in rows("Pay")), [n.get_name() for n in rows()])
check("the lists with how many", all(app.nodes(n, ("radio button",)) for n in ("Home, 3", "Shopping, 4", "Work, 2", "Today, 2", "Scheduled, 4", "All, 10", "Flagged, 1", "Completed, 1")), app.said())
go("Scheduled"); check("by their days", app.has("Overdue") and app.has("Today") and app.has("Tomorrow"), app.said()); picture("2-scheduled"); go("All"); check("all lists", wait(lambda: len(names()) == 10), names()); picture("3-all")

# --- Writing
go("Shopping"); check("a list in its order", names() == ["Bread", "Olive oil", "Tomatoes", "Coffee"], names()); key(CMD, e.KEY_N); type_text("Lemons"); key(e.KEY_ENTER); type_text("Rice"); picture("4-writing"); key(e.KEY_ENTER); key(e.KEY_ENTER)
check("two new ones", wait(lambda: holding("Lemons") and holding("Rice")), files("shop")); check("behind the others", wait(lambda: names()[-2:] == ["Lemons", "Rice"]) and len(names()) == 6, names()); check("in this list", holding("Lemons")[0][0] == "shop" and "X-APPLE-SORT-ORDER" in file("Lemons"), file("Lemons"))
click(*words("Bread")); type_over("Rye bread"); key(e.KEY_ENTER); check("Return behind one begins the next", wait(lambda: holding("Rye bread"))); type_text("Butter"); key(e.KEY_ESC); check("Escape ends it and keeps it", wait(lambda: holding("Butter")), files("shop")); check("between them", wait(lambda: names()[:3] == ["Rye bread", "Butter", "Olive oil"]), names())
key(CMD, e.KEY_Z); check("undone", wait(lambda: not holding("Butter"))); gone("and gone", "Butter"); key(CMD, SHIFT, e.KEY_Z); check("done again", wait(lambda: holding("Butter")))
click(*words("Rice")); key(CMD, e.KEY_A); key(e.KEY_BACKSPACE); key(e.KEY_ESC); check("without words it goes", wait(lambda: not holding("Rice"))); key(CMD, e.KEY_Z); check("and comes back", wait(lambda: holding("Rice")))

# --- Ticking off
settle(); circle("Coffee").do_action(0); check("ticked off", wait(lambda: "STATUS:COMPLETED" in file("Coffee") and "COMPLETED:2" in file("Coffee")), file("Coffee")); check("it stays for a moment", bool(rows("Coffee"))); pump(0.4); shot("5-ticked"); gone("and then goes", "Coffee")
key(CMD, SHIFT, e.KEY_H); there("shown with the completed ones", "Coffee"); picture("6-completed"); circle("Coffee").do_action(0); check("not done after all", wait(lambda: "NEEDS-ACTION" in file("Coffee") and "COMPLETED:2" not in file("Coffee")), file("Coffee")); key(CMD, SHIFT, e.KEY_H)
go("Today"); circle("Water the plants").do_action(0); check("one that repeats goes on in a week", wait(lambda: f"DUE;VALUE=DATE:{D(7):%Y%m%d}" in read("home", "plants.ics") and "COMPLETED" not in read("home", "plants.ics")), read("home", "plants.ics")); gone("not today any more", "Water")
key(CMD, e.KEY_N); type_text("Post the letter"); key(e.KEY_ESC); check("new today is due today", wait(lambda: f"DUE;VALUE=DATE:{today:%Y%m%d}" in file("Post the letter")), file("Post the letter")); check("in the first list", holding("Post the letter")[0][0] == "home", holding("Post the letter"))

# --- Parts
go("Work"); check("a part below its whole", names() == ["Finish the report", "Draw the charts"], names()); picture("7-parts"); check("further in", app.place(circle("Draw"))[0] > app.place(circle("Finish"))[0] + 20, (app.place(circle("Draw")), app.place(circle("Finish"))))
key(CMD, e.KEY_N); type_text("Send it"); key(e.KEY_TAB); key(e.KEY_ESC); check("Tab makes it a part", wait(lambda: "RELATED-TO" in file("Send it") and "report" in file("Send it")), file("Send it")); key(CMD, e.KEY_LEFTBRACE); check("and out again", wait(lambda: "RELATED-TO" not in file("Send it")), file("Send it"))
circle("Finish").do_action(0); check("the whole takes its parts along", wait(lambda: "COMPLETED" in read("work", "report.ics") and "COMPLETED" in read("work", "charts.ics"))); check("but not others", "COMPLETED" not in file("Send it")); key(CMD, e.KEY_Z); check("all undone at once", wait(lambda: "COMPLETED" not in read("work", "report.ics") and "COMPLETED" not in read("work", "charts.ics")))

# --- Details
go("Home"); click(*words("Call")); key(CMD, e.KEY_I); check("its details", wait(lambda: app.nodes("Title", TEXT)), app.said()); picture("8-details"); type_over("Call Grandpa"); app.nodes("Flag", SWITCH)[0].do_action(0); key(e.KEY_ENTER)
check("changed", wait(lambda: "SUMMARY:Call Grandpa" in read("home", "call.ics") and "FLAGGED:1" in read("home", "call.ics")), read("home", "call.ics")); check("the time stays", f"{D(1):%Y%m%d}T180000" in read("home", "call.ics"), read("home", "call.ics")); gone_panel = wait(lambda: not app.nodes("Title", TEXT)); check("the panel is gone", gone_panel)
key(CMD, e.KEY_I); wait(lambda: app.nodes("Title", TEXT)); type_over("Nobody"); key(e.KEY_ESC); wait(lambda: not app.nodes("Title", TEXT)); pump(0.3); check("Escape leaves it as it was", not holding("Nobody") and holding("Call Grandpa"))
key(CMD, e.KEY_I); wait(lambda: app.nodes("Title", TEXT)); app.nodes("On a day", SWITCH)[0].do_action(0); settle(); picture("9-no-day"); key(e.KEY_ENTER); check("without a day", wait(lambda: "DUE" not in read("home", "call.ics")), read("home", "call.ics"))
key(CMD, e.KEY_I); wait(lambda: app.nodes("Title", TEXT)); app.nodes("At a time", SWITCH)[0].do_action(0); settle(); key(e.KEY_ENTER); check("a time is today at first", wait(lambda: "DUE" in read("home", "call.ics") and f"{today:%Y%m%d}T" in read("home", "call.ics")), read("home", "call.ics"))

# --- The mouse
go("Shopping"); settle(); x, y = words("Tomatoes"); _, y0 = words("Rye bread"); drag((x + 150, y), (x + 150, y0 - 14)); check("dragged to the top", wait(lambda: names()[0] == "Tomatoes"), names()); key(CMD, e.KEY_Z); check("and back", wait(lambda: names()[0] == "Rye bread"), names())
settle(); x, y = words("Olive"); a, b, w, h = app.place([n for n in app.nodes(None, ("radio button",)) if n.get_name().startswith("Work")][0]); drag((x + 150, y), (a + w / 2, b + h / 2)); check("dragged into another list", wait(lambda: "olive.ics" in files("work") and "olive.ics" not in files("shop")), (files("work"), files("shop"))); key(CMD, e.KEY_Z); check("and back again", wait(lambda: "olive.ics" in files("shop")))
settle(); x, y = words("Rye"); click(x + 250, y); key(SHIFT, e.KEY_DOWN); key(e.KEY_DELETE); check("two deleted at once", wait(lambda: not holding("Rye bread") and not holding("Butter")), files("shop")); key(CMD, e.KEY_Z); check("both come back", wait(lambda: holding("Rye bread") and holding("Butter")))
go("Shared"); check("a list that is only to be read", names() == ["Not ours"], names()); before = read("shared", "fixed.ics"); click(*words("Not ours")); key(e.KEY_SPACE); pump(0.4); check("stays as it is", read("shared", "fixed.ics") == before)

# --- Lists, searching, news
key(CMD, SHIFT, e.KEY_N); check("a new list", wait(lambda: app.has("New List")), app.said()); type_text("Garden"); picture("10-new-list"); key(e.KEY_ENTER); check("is made", wait(lambda: any(json.load(open(f"{BOOKS}/{b}/about.json"))["name"] == "Garden" for b in os.listdir(BOOKS)))); check("and shown", wait(lambda: app.has("No reminders")), app.said())
key(CMD, e.KEY_F); type_text("quarter"); check("found by its notes", wait(lambda: names() == ["Finish the report"]), names()); picture("11-search"); key(e.KEY_ESC); settle()
go("Today"); put("work", "late", "From the Server", due(today)); there("news from elsewhere come in", "From the Server"); os.remove(f"{BOOKS}/work/late.ics"); gone("and go", "From the Server")
key(CMD, e.KEY_COMMA); check("the settings", wait(lambda: "Reminders Settings" in app.titles()), app.titles()); picture("12-settings"); key(CMD, e.KEY_W); pump(0.4)
key(CMD, e.KEY_Q); check("it ends", wait(lambda: run.poll() is not None, 8), run.poll()); check("well", run.poll() == 0, run.poll()); check("nothing crashed", not app.crashed(), app.crashed()); finish()
