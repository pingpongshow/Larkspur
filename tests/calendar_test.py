#!/usr/bin/env python3
"""The Calendar: its views, making, moving, repeating and deleting events, files, and searching. SHELL_BAR=1 FILES=1."""
import json, datetime as dt
from app_rig import *
app = App("Calendar", "Calendar", "/tmp/calendar-home"); shutil.rmtree(app.home, ignore_errors=True)
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=app.home + "/.local/share"); BOOKS = app.home + "/.local/share/larkspur/books"
wheel = UInput({e.EV_KEY: [e.BTN_LEFT], e.EV_REL: [e.REL_X, e.REL_Y, e.REL_WHEEL]}, name="larkspur-test-wheel"); time.sleep(0.8)
today = dt.date.today(); first = today.replace(day=1); D = lambda n: today + dt.timedelta(n)
def book(id, name, color, kinds=("events",), **more): os.makedirs(f"{BOOKS}/{id}"); json.dump(dict(id=id, name=name, color=color, kinds=list(kinds), **more), open(f"{BOOKS}/{id}/about.json", "w"))
def put_event(b, uid, title, start, end, *more, kind="VEVENT"):
    f = lambda k, v: f"{k};VALUE=DATE:{v:%Y%m%d}" if not isinstance(v, dt.datetime) else f"{k}:{v:%Y%m%dT%H%M%S}"
    open(f"{BOOKS}/{b}/{uid}.ics", "w").write("\r\n".join(["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:test", f"BEGIN:{kind}", f"UID:{uid}", "DTSTAMP:20260101T000000Z", f("DTSTART", start), f("DTEND", end), f"SUMMARY:{title}", *more, f"END:{kind}", "END:VCALENDAR", ""]))
def T(day, h, m=0): return dt.datetime.combine(day, dt.time(h, m))
book("home", "Home", "#3B82F6"); book("work", "Work", "#EF4444", order=1); book("family", "Family", "#22C55E", order=2); book("people", "Contacts", "#8B5CF6", ("people",)); book("holidays", "Holidays", "#F59E0B", isReadOnly=True, subscription="https://localhost/none.ics", order=5)
put_event("work", "standup", "Standup", T(D(-20), 9), T(D(-20), 9, 15), "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR")
put_event("work", "review", "Design Review", T(today, 10), T(today, 11, 30), "LOCATION:Room 4"); put_event("work", "lunch", "Lunch with Maya", T(today, 12, 30), T(today, 13, 30), "LOCATION:Café Sol\\, Main Street 12")
put_event("home", "dentist", "Dentist", T(D(1), 15), T(D(1), 16)); put_event("family", "trip", "Trip to the Coast", D(2), D(6)); put_event("home", "overlap", "Call the Bank", T(today, 10, 30), T(today, 11)); put_event("family", "concert", "School Concert", T(D(3), 18), T(D(3), 20))
put_event("holidays", "holiday", "A Holiday", D(4), D(5))
open(f"{BOOKS}/people/ada.vcf", "w").write(f"BEGIN:VCARD\r\nVERSION:3.0\r\nUID:ada\r\nFN:Ada Park\r\nN:Park;Ada;;;\r\nBDAY:1990-{D(1):%m-%d}\r\nEND:VCARD\r\n")
def files(b): return sorted(f for f in os.listdir(f"{BOOKS}/{b}") if f.endswith(".ics"))
def read(b, name): return open(f"{BOOKS}/{b}/{name}").read().replace("\r\n ", "").replace("\r\n", "\n")
def holding(text): return [(b, f) for b in os.listdir(BOOKS) for f in files(b) if f"SUMMARY:{text}\n" in read(b, f)]
def chips(part): return [n for n in steady(app.nodes)(None, BUTTON) if n.get_name().startswith(part)]
def there(name, part, time=5): check(name, wait(lambda: chips(part), time), steady(app.said)())
def gone(name, part): check(name, wait(lambda: not chips(part)), steady(app.said)())
def where(n): x, y, w, h = app.place(n); return x + w / 2, y + h / 2
def named(d): return app.has(f"{d:%B} {d.day}") or app.has(f"{d.day} {d:%B}")
def press_chip(part, n=0): chips(part)[n].do_action(0); pump(0.5); settle()
def type_over(s): key(CMD, e.KEY_A); type_text(s)

# --- The month
run = app.launch(); there("it starts with the month", "Design Review, ", 12); settle(); pump(0.5); shot("1-month")
check("its name", app.has(f"{today:%B}") and app.has(f"{today.year}"), app.said()); check("calendars by their accounts", all(app.nodes(n, ("check box",)) for n in ("Home", "Work", "Family", "Holidays", "Birthdays")), app.said())
there("a birthday from the contacts", "Ada Park’s Birthday"); there("one that repeats", "Standup, ")
app.nodes("Work", ("check box",))[0].do_action(0); gone("a calendar can be hidden", "Design Review"); check("and stays so", wait(lambda: json.load(open(app.home + "/.config/larkspur/calendar.json"))["hidden"] == ["work"])); app.nodes("Work", ("check box",))[0].do_action(0); there("and shown", "Design Review")

# --- Making one, with the keyboard only
key(CMD, e.KEY_N); check("a panel for a new one", wait(lambda: app.nodes("Title", TEXT)), app.said()); type_text("Team dinner"); key(e.KEY_TAB); type_text("Luigi"); settle(); pump(0.4); shot("2-new"); there("it shows at once how it will be", "Team dinner, ")
key(e.KEY_ENTER); check("Return keeps it", wait(lambda: holding("Team dinner")), files("home")); b, f = (holding("Team dinner") or [("home", "")])[0]; check("in the first calendar", b == "home", b); check("with its place", f and "LOCATION:Luigi\n" in read(b, f), f and read(b, f)); check("and its time zone or UTC", "DTSTART" in read(b, f), read(b, f)); gone_panel = wait(lambda: not app.nodes("Title", TEXT)); check("the panel is gone", gone_panel)
key(CMD, e.KEY_Z); check("undone", wait(lambda: not holding("Team dinner")), files("home")); gone("and not shown", "Team dinner"); key(CMD, SHIFT, e.KEY_Z); check("done again", wait(lambda: holding("Team dinner")))
# Escape leaves everything as it was.
press_chip("Team dinner"); check("it opens", wait(lambda: app.nodes("Title", TEXT)), app.said()); type_over("Something else"); key(e.KEY_ESC); wait(lambda: not app.nodes("Title", TEXT)); pump(0.3); check("Escape leaves it as it was", holding("Team dinner") and not holding("Something else"))
press_chip("Dentist"); type_over("Dentist, upstairs"); settle(); pump(0.3); shot("3-edit"); key(e.KEY_ENTER); check("changed", wait(lambda: "SUMMARY:Dentist\\, upstairs" in read("home", "dentist.ics")), read("home", "dentist.ics"))
# One that cannot be changed.
press_chip("A Holiday"); settle(); pump(0.3); check("one of a subscription is only shown", wait(lambda: any("can’t be changed" in t for t in app.said())) and not app.nodes("Title", TEXT), app.said()); shot("4-fixed"); key(e.KEY_ESC); pump(0.3)

# --- The mouse in the month
x, y = where(chips("Dentist")[0]); day_w = app.place(chips("Dentist")[0])[2] + 8
way = -1 if D(1).weekday() == 5 else 1  # Not over the edge of a week, which begins on Sunday.
drag((x, y), (x + way * day_w, y)); check("dragged to another day", wait(lambda: f"{D(1 + way):%Y%m%d}T150000" in read("home", "dentist.ics")), read("home", "dentist.ics")); settle(); key(CMD, e.KEY_Z); check("and back", wait(lambda: f"{D(1):%Y%m%d}T150000" in read("home", "dentist.ics")))

# --- Day, week, year
key(CMD, e.KEY_T); key(CMD, e.KEY_2); there("the week", "Design Review"); settle(); pump(0.6); shot("5-week")
key(CMD, e.KEY_1); there("the day", "Design Review"); settle(); pump(0.6); shot("6-day"); a, c = app.place(chips("Design Review")[0]), app.place(chips("Call the Bank")[0]); check("two at once are side by side", a[0] + a[2] <= c[0] + 2 or c[0] + c[2] <= a[0] + 2, (a, c)); check("and as long as they take", abs(a[3] / c[3] - 3) < 0.2, (a[3], c[3]))
move(800, 500)
for _ in range(40): wheel.write(e.EV_REL, e.REL_WHEEL, -1); wheel.syn(); time.sleep(0.02)
for _ in range(2): wheel.write(e.EV_REL, e.REL_WHEEL, 1); wheel.syn(); time.sleep(0.02)
settle(); pump(0.5); x, y, w, h = app.place(chips("Lunch with Maya")[0]); check("it scrolls", 200 < y < 600, y); drag((x + w / 2, y + 20), (x + w / 2, y + 20 + h)); check("dragged an hour later", wait(lambda: f"DTSTART:{today:%Y%m%d}T133000" in read("work", "lunch.ics") and f"DTEND:{today:%Y%m%d}T143000" in read("work", "lunch.ics")), read("work", "lunch.ics")); settle(); pump(0.4)
x, y, w, h = app.place(chips("Lunch with Maya")[0]); drag((x + w / 2, y + h - 2), (x + w / 2, y + h - 2 + h / 2)); check("and made longer", wait(lambda: f"DTEND:{today:%Y%m%d}T150000" in read("work", "lunch.ics")), read("work", "lunch.ics")); check("with the same start", f"DTSTART:{today:%Y%m%d}T133000" in read("work", "lunch.ics")); settle(); pump(0.3)
x, y, w, h = app.place(chips("Lunch with Maya")[0]); one = h / 1.5; drag((x + w / 2, y + h + one + 5), (x + w / 2, y + h + 2 * one - 4)); check("drawn with the mouse", wait(lambda: app.nodes("Title", TEXT)), app.said()); type_text("Walk"); settle(); pump(0.3); shot("7-drawn"); key(e.KEY_ENTER); check("from four to five", wait(lambda: holding("Walk")) and "T160000" in read(*holding("Walk")[0]) and "T170000" in read(*holding("Walk")[0]), holding("Walk") and read(*holding("Walk")[0]))
press_chip("Walk"); app.press("Delete"); check("deleted", wait(lambda: not holding("Walk")))
key(CMD, e.KEY_4); check("the year", wait(lambda: app.has("January") or app.has(f"January {today.year}")), app.said()[:60]); settle(); pump(0.4); shot("8-year")

# --- One that repeats
key(CMD, e.KEY_1); key(CMD, e.KEY_T); settle(); work = next(D(n) for n in range(7, 14) if D(n).weekday() == 2)
key(CMD, SHIFT, e.KEY_T); check("go to a date", wait(lambda: app.has("Go to Date")), app.said()); type_text(f"{work:%m%d%Y}"); settle(); pump(0.3); shot("9-go-to"); key(e.KEY_ENTER); check("it goes there", wait(lambda: named(work)), app.said()); there("with its event", "Standup")
press_chip("Standup"); type_over("Longer Standup"); key(e.KEY_ENTER); check("it asks which", wait(lambda: app.nodes("Only This Event", BUTTON)), app.said()); settle(); pump(0.3); shot("10-which"); app.press("Only This Event"); check("only that one", wait(lambda: "RECURRENCE-ID" in read("work", "standup.ics") and "SUMMARY:Standup\n" in read("work", "standup.ics")), read("work", "standup.ics")); there("shown so", "Longer Standup")
key(CMD, e.KEY_RIGHT); pump(0.5); settle(); there("the next day is as before", "Standup"); press_chip("Standup"); app.press("Delete"); app.press("Delete All Future Events"); check("it ends before", wait(lambda: "UNTIL=" in read("work", "standup.ics")), read("work", "standup.ics")); gone("and is gone from here", "Standup"); key(CMD, e.KEY_LEFT); settle(); there("but not before", "Longer Standup")

# --- Searching and files
key(CMD, e.KEY_F); type_text("cafe"); check("found without its accent", wait(lambda: any("Lunch with Maya" in t for t in app.said()) and not any("Dentist" in t for t in app.said())), app.said()); settle(); pump(0.3); shot("11-search"); key(e.KEY_ENTER); pump(0.3); key(e.KEY_ENTER); check("Return leads there", wait(lambda: named(today) and chips("Lunch")), app.said())
os.makedirs(app.home + "/Files", exist_ok=True); open(app.home + "/Files/invite.ics", "w").write(f"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:x\r\nBEGIN:VEVENT\r\nUID:invite@example.org\r\nDTSTAMP:20260101T000000Z\r\nDTSTART;TZID=Europe/Berlin:{today:%Y%m%d}T180000\r\nDTEND;TZID=Europe/Berlin:{today:%Y%m%d}T190000\r\nSUMMARY:Launch Party\r\nATTENDEE;CN=Sam Lee;PARTSTAT=ACCEPTED:mailto:sam@example.org\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
app.launch(app.home + "/Files/invite.ics"); check("a file from outside is asked about", wait(lambda: any("Launch Party" in t for t in app.said()), 10), app.said()); settle(); pump(0.4); shot("12-add"); app.press("Add"); check("it is added", wait(lambda: holding("Launch Party")), files("home")); check("in its own time zone", "TZID=Europe/Berlin" in read(*holding("Launch Party")[0]) and "BEGIN:VTIMEZONE" in read(*holding("Launch Party")[0]), read(*holding("Launch Party")[0]))
press_chip("Launch Party"); check("with those who are invited", wait(lambda: any("Sam Lee (accepted)" in t for t in app.said())), app.said()); settle(); pump(0.3); shot("13-invited"); key(e.KEY_ESC); pump(0.3)
open(app.home + "/Files/bad.ics", "w").write("nothing"); app.launch(app.home + "/Files/bad.ics"); check("one without events says so", wait(lambda: any("no events in “bad.ics”" in t for t in app.said()), 10), app.said()); key(e.KEY_ENTER); pump(0.4)
key(CMD, e.KEY_COMMA); check("the settings", wait(lambda: "Calendar Settings" in app.titles()), app.titles()); settle(); pump(0.4); shot("14-settings"); key(CMD, e.KEY_W); pump(0.4)
# --- Reminders with a day, from Reminders
def put_todo(uid, title, due, *more):
    when = f"DUE;VALUE=DATE:{due:%Y%m%d}" if not isinstance(due, dt.datetime) else f"DUE:{due:%Y%m%dT%H%M%S}"
    open(f"{BOOKS}/todo/{uid}.ics", "w").write("\r\n".join(["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:test", "BEGIN:VTODO", f"UID:{uid}", "DTSTAMP:20260101T000000Z", when, f"SUMMARY:{title}", "STATUS:NEEDS-ACTION", *more, "END:VTODO", "END:VCALENDAR", ""]))
book("todo", "Errands", "#F97316", ("tasks",)); put_todo("parcel", "Pick up parcel", T(today, 12)); put_todo("rent", "Pay rent", D(2))
key(CMD, e.KEY_T); key(CMD, e.KEY_3); there("reminders with a day are among the events", "Pay rent")
check("the side has Scheduled Reminders", wait(lambda: app.nodes("Scheduled Reminders", ("check box",))), app.said()); settle(); pump(0.4); shot("15-reminders-month")
key(CMD, e.KEY_1); there("in the day, at their time", "Pick up parcel"); settle(); pump(0.4); shot("16-reminders-day")
x, y, w, h = app.place(chips("Pick up parcel")[0]); click(x + 11, y + 8.5)
check("its circle ticks it off", wait(lambda: "STATUS:COMPLETED" in read("todo", "parcel.ics")), read("todo", "parcel.ics")); gone("and what is done is not shown", "Pick up parcel")
key(CMD, e.KEY_Z); check("undone", wait(lambda: "STATUS:NEEDS-ACTION" in read("todo", "parcel.ics")), read("todo", "parcel.ics")); there("and shown again", "Pick up parcel")
key(CMD, e.KEY_3); there("the month", "Pay rent"); x, y = where(chips("Pay rent")[0]); day_w = app.place(chips("Pay rent")[0])[2] + 8; way = -1 if D(2).weekday() == 5 else 1
drag((x + 20, y), (x + 20 + way * day_w, y)); check("dragged to another day", wait(lambda: f"DUE;VALUE=DATE:{D(2 + way):%Y%m%d}" in read("todo", "rent.ics")), read("todo", "rent.ics")); settle(); pump(0.3)
press_chip("Pay rent"); check("it opens as a card", wait(lambda: app.nodes("Show in Reminders", BUTTON)), app.said()); settle(); pump(0.3); shot("17-reminder-card"); key(e.KEY_ESC); pump(0.3)
key(CMD, ALT, e.KEY_N); check("a sheet for a new reminder", wait(lambda: app.nodes("Title", TEXT) and app.has("New Reminder")), app.said()); type_text("Buy stamps"); settle(); pump(0.3); shot("18-new-reminder"); key(e.KEY_ENTER)
check("made in the list", wait(lambda: any("SUMMARY:Buy stamps" in read("todo", f) for f in files("todo"))), files("todo")); there("and shown", "Buy stamps")
check("for the chosen day, without a time", any(f"DUE;VALUE=DATE:{D(2 + way):%Y%m%d}" in read("todo", f) for f in files("todo") if "Buy stamps" in read("todo", f)), [read("todo", f) for f in files("todo")])
key(CMD, e.KEY_T); key(CMD, e.KEY_1); there("today", "Pick up parcel")
app.nodes("Scheduled Reminders", ("check box",))[0].do_action(0); gone("they can be hidden", "Pick up parcel"); app.nodes("Scheduled Reminders", ("check box",))[0].do_action(0); there("and shown", "Pick up parcel")

# Something else writes into the folder, such as the service that syncs.
put_event("family", "late", "From the Server", T(today, 7), T(today, 8)); there("news from elsewhere come in", "From the Server"); os.remove(f"{BOOKS}/family/late.ics"); gone("and go", "From the Server")
key(CMD, e.KEY_Q); check("it ends", wait(lambda: run.poll() is not None, 8), run.poll()); check("well", run.poll() == 0, run.poll()); check("nothing crashed", not app.crashed(), app.crashed()); finish()
