import Foundation
import Testing
@testable import LarkspurData

private func event(_ lines: String...) -> Entry {
    Entry(text: "BEGIN:VCALENDAR\nVERSION:2.0\nBEGIN:VEVENT\nUID:one\nSUMMARY:Run\n" + lines.joined(separator: "\n") + "\nEND:VEVENT\nEND:VCALENDAR\n")!
}
private func date(_ text: String) -> Date { Moment(text)!.date() }
private func times(_ entry: Entry?, _ from: String = "20260101T000000Z", _ to: String = "20270101T000000Z") -> [String] {
    (entry?.occurrences(from: date(from), to: date(to)) ?? []).map { Moment($0.start, zone: TimeZone(secondsFromGMT: 0)!).value }
}

struct EntryTests {
    let daily = event("DTSTART:20260301T080000Z", "DTEND:20260301T090000Z", "RRULE:FREQ=DAILY;COUNT=5")
    private func nth(_ entry: Entry, _ n: Int) -> Entry.Occurrence { entry.occurrences(from: date("20260101T000000Z"), to: date("20270101T000000Z"))[n] }

    @Test func single() {
        let one = event("DTSTART:20260301T230000Z", "DURATION:PT2H")
        #expect(times(one, "20260302T000000Z", "20260303T000000Z") == ["20260301T230000Z"])
        #expect(times(one, "20260302T010000Z", "20260303T000000Z").isEmpty && times(one, "20260228T000000Z", "20260301T230000Z").isEmpty)
        let day = event("DTSTART;VALUE=DATE:20260301", "DTEND;VALUE=DATE:20260303")
        let found = day.occurrences(from: date("20260302"), to: date("20260303"))
        #expect(found.count == 1 && found[0].isDay && found[0].end == date("20260303") && day.occurrences(from: date("20260303"), to: date("20260304")).isEmpty)
    }
    @Test func exceptions() {
        let one = event("DTSTART:20260301T080000Z", "DTEND:20260301T090000Z", "RRULE:FREQ=DAILY;COUNT=4", "EXDATE:20260302T080000Z", "RDATE:20260310T100000Z",
                        "END:VEVENT", "BEGIN:VEVENT", "UID:one", "RECURRENCE-ID:20260303T080000Z", "DTSTART:20260303T120000Z", "DTEND:20260303T130000Z", "SUMMARY:Later")
        #expect(times(one) == ["20260301T080000Z", "20260303T120000Z", "20260304T080000Z", "20260310T100000Z"])
        #expect(nth(one, 1).content.text("SUMMARY") == "Later" && one.main.text("SUMMARY") == "Run")
    }
    @Test func longAgo() {
        let one = event("DTSTART:19900101T080000Z", "DTEND:19900101T090000Z", "RRULE:FREQ=DAILY")
        #expect(times(one, "20260301T000000Z", "20260303T000000Z") == ["20260301T080000Z", "20260302T080000Z"])
    }
    @Test func changeOne() {
        var one = daily
        one.change(nth(one, 2)) { $0.setText("SUMMARY", "Walk"); $0.place(Moment("20260303T100000Z")!, Span(seconds: 1800)) }
        #expect(times(one)[2] == "20260303T100000Z" && times(one).count == 5 && nth(one, 2).content.text("SUMMARY") == "Walk" && nth(one, 1).content.text("SUMMARY") == "Run")
        // Again: there is still only one that differs.
        one.change(nth(one, 2)) { $0.setText("SUMMARY", "Swim") }
        #expect(one.changed.count == 1 && times(one).count == 5 && one.changed[0]["RRULE"] == nil)
    }
    @Test func changeAll() {
        var one = daily
        _ = one.remove(nth(one, 1))
        one.change(nth(one, 1)) { $0.setText("SUMMARY", "Walk") }
        one.changeAll { $0.place(Moment("20260302T093000Z")!, Span(seconds: 3600)) }
        #expect(times(one) == ["20260302T093000Z", "20260303T080000Z", "20260305T093000Z", "20260306T093000Z"], "\(times(one))")
        #expect(one.main.text("SEQUENCE") == "2")
    }
    @Test func removing() {
        var one = daily
        let first = one.remove(nth(one, 0))
        #expect(first && times(one).first == "20260302T080000Z")
        let end = one.end(before: nth(one, 2))
        #expect(end && times(one) == ["20260302T080000Z", "20260303T080000Z"])
        let last = [one.remove(nth(one, 0)), one.remove(nth(one, 0))]
        #expect(last == [true, false])
        var single = event("DTSTART:20260301T080000Z")
        let isLeft = single.remove(nth(single, 0))
        #expect(!isLeft)
    }
    @Test func splitting() throws {
        var one = daily
        _ = one.remove(nth(one, 3))
        let second = one.split(at: nth(one, 2)), rest = try #require(second)
        #expect(times(one) == ["20260301T080000Z", "20260302T080000Z"] && times(rest) == ["20260303T080000Z", "20260305T080000Z"] && rest.uid != one.uid, "\(times(one)) \(times(rest))")
        let none = one.split(at: nth(one, 0))
        #expect(none == nil)
    }
    @Test func wholeDaysEnd() {
        var one = event("DTSTART;VALUE=DATE:20260301", "RRULE:FREQ=WEEKLY")
        let third = one.occurrences(from: date("20260101"), to: date("20270101"))[2]
        let isLeft = one.end(before: third)
        #expect(isLeft && one.occurrences(from: date("20260101"), to: date("20270101")).count == 2)
    }
    @Test func importing() {
        let file = Component.parse("BEGIN:VCALENDAR\nMETHOD:PUBLISH\nX-WR-CALNAME:Mine\nBEGIN:VEVENT\nUID:a\nDTSTART:20260301\nEND:VEVENT\nBEGIN:VTODO\nSUMMARY:b\nEND:VTODO\nBEGIN:VEVENT\nUID:a\nRECURRENCE-ID:20260302\nDTSTART:20260303\nEND:VEVENT\nEND:VCALENDAR")[0]
        let all = Entry.split(file)
        #expect(all.map(\.kind) == [.event, .task] && all[0].changed.count == 1 && !all[1].uid.isEmpty && all[0].file["METHOD"] == nil)
    }
    @Test func alerts() {
        var one = daily.main
        one.alerts = [.before(Span(seconds: -900)), .at(date("20260301T070000Z"))]
        #expect(one.alerts == [.before(Span(seconds: -900)), .at(date("20260301T070000Z"))] && one.children.count == 2)
    }
    @Test func tasks() {
        var task = Entry(new: .task)
        task.changeAll { $0.setText("SUMMARY", "Water"); $0["DUE"] = Moment("20260301T080000Z")!.property("DUE"); $0["RRULE"] = Property("RRULE", "FREQ=DAILY;COUNT=3"); $0.importance = 3 }
        #expect(task.main.importance == 3 && task.main.text("PRIORITY") == "1")
        task.finish(now: date("20260301T090000Z"))
        #expect(task.main.due?.value == "20260302T080000Z" && !task.main.isDone)
        task.finish(now: date("20260301T090000Z"))
        #expect(task.main.due?.value == "20260303T080000Z" && !task.main.isDone)
        task.finish(now: date("20260301T090000Z"))
        #expect(task.main.isDone)
        task.changeAll { $0.isDone = false }
        #expect(!task.main.isDone && Entry(text: task.written) == task)
    }
}

struct PersonTests {
    private let labelled = "BEGIN:VCARD\nVERSION:3.0\nN:Doe;Jane;;Dr.;\nFN:Dr. Jane Doe\nORG:Acme\\, Inc.;Lab\nitem1.TEL;type=pref:+1 (555) 010-99\nitem1.X-ABLabel:Boat\nTEL;type=CELL;type=VOICE:0170 12\nADR;type=HOME:;;1 Main St;Springfield;IL;62701;USA\nBDAY;X-APPLE-OMIT-YEAR=1604:1604-04-12\nX-KEEP:me\nUID:u1\nEND:VCARD"
    @Test func reading() throws {
        let jane = try #require(Person.all(in: labelled).first)
        #expect(jane.name == "Dr. Jane Doe" && jane.company == "Acme, Inc." && jane.initials == "JD" && jane.key() == "Doe Jane" && jane.birthday == Person.Day(month: 4, day: 12))
        #expect(jane.phones.map(\.label) == ["Boat", "mobile"] && jane.addresses[0].value.lines == ["1 Main St", "Springfield, IL 62701", "USA"])
        #expect(jane.matches("jan 55501") && jane.matches("SPRINGF") && !jane.matches("jane x"))
    }
    @Test func changing() throws {
        var jane = try #require(Person.all(in: labelled).first)
        jane.given = "Zoë"
        jane.phones[0].value = "1"
        jane.phones.append(.init("Cabin", "2; 3"))
        jane.emails = [.init("work", "a@b.c")]
        jane.birthday = .init(year: 1990, month: 1, day: 2)
        #expect(jane.name == "Dr. Zoë Doe" && jane.card.text("FN") == "Dr. Zoë Doe" && jane.phones.map(\.label) == ["Boat", "mobile", "Cabin"] && jane.card["X-KEEP"] != nil)
        let again = try #require(Person.all(in: jane.written).first)
        #expect(again == jane && again.phones[2].value == "2; 3" && again.birthday?.year == 1990)
        jane.phones = [jane.phones[1]]
        #expect(jane.card.all("X-ABLABEL").isEmpty && jane.phones.count == 1)
        jane.addresses.append(("work", .init(street: "Weg 2\nHaus B", city: "Ulm", code: "89073", country: "Germany")))
        #expect(jane.addresses[1].value.lines == ["Weg 2", "Haus B", "89073 Ulm", "Germany"] && jane.addresses[0].value.city == "Springfield")
    }
    @Test func others() throws {
        var firm = Person()
        firm.company = "Acme"
        #expect(firm.isCompany && firm.name == "Acme" && firm.card.text("FN") == "Acme" && Person().name == "No Name")
        var group = Person.group("Friends")
        group.members = ["a", "b"]
        #expect(group.isGroup && group.members == ["a", "b"] && group.name == "Friends")
        firm.photo = Data([0x89, 1, 2, 3, 4, 5, 6, 7, 8, 9])
        #expect(Person.all(in: firm.written).first?.photo == firm.photo)
    }
    /// Relations, days, profiles and chats as the Mac writes them, and back.
    @Test func moreFields() throws {
        let mac = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Doe;Jane;;;\r\nFN:Jane Doe\r\nitem1.X-ABRELATEDNAMES:Ann Doe\r\nitem1.X-ABLABEL:_$!<Mother>!$_\r\nitem2.X-ABDATE;type=pref:2015-06-20\r\nitem2.X-ABLABEL:_$!<Anniversary>!$_\r\nX-SOCIALPROFILE;type=mastodon:https://social.example/@jane\r\nIMPP;X-SERVICE-TYPE=Signal:x-signal:+15550100\r\nPRONOUNS:she/her\r\nEND:VCARD\r\n"
        var jane = try #require(Person.all(in: mac).first)
        #expect(jane.related == [Person.Way("mother", "Ann Doe")] && jane.pronouns == "she/her")
        #expect(jane.dates.map(\.label) == ["anniversary"] && jane.dates.first?.day == Person.Day(year: 2015, month: 6, day: 20))
        #expect(jane.profiles.first?.label == "mastodon" && jane.chats.first?.label == "signal")
        #expect(jane.matches("Ann"))
        #expect(jane.matches("she/her"))
        jane.related.append(Person.Way("friend", "Sam Lee"))
        jane.dates = [("other", Person.Day(month: 1, day: 2))]
        let again = try #require(Person.all(in: jane.written).first)
        #expect(again.related.map(\.label) == ["mother", "friend"] && again.related[1].value == "Sam Lee")
        #expect(again.dates.count == 1 && again.dates[0].day == Person.Day(month: 1, day: 2) && again.profiles == jane.profiles && again.chats == jane.chats)
        #expect(Person.Day("--0102") == Person.Day(month: 1, day: 2) && Person.Day(year: 2015, month: 6, day: 20).text == "2015-06-20")
    }
}
