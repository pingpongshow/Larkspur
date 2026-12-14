import Foundation
import Testing
@testable import LarkspurData

struct FormatTests {
    @Test func lines() throws {
        let text = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nSUMMARY;LANGUAGE=en:Dinner\\, then a\r\n  walk\\nhome\r\nATTENDEE;CN=\"Doe, Jane\";ROLE=CHAIR:mailto:jane@example.com\r\nX-ODD:kept;as=it is\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let all = Component.parse(text), event = try #require(all.first?.children.first)
        #expect(all.count == 1 && event.text("SUMMARY") == "Dinner, then a walk\nhome" && event["ATTENDEE"]?.parameter("CN") == "Doe, Jane" && event["ATTENDEE"]?.value == "mailto:jane@example.com")
        #expect(Component.parse(all[0].written) == all && all[0].written.contains("X-ODD:kept;as=it is\r\n"))
    }
    @Test func folding() {
        var one = Component("VEVENT")
        one.setText("DESCRIPTION", String(repeating: "Grüße 🌸, ", count: 60))
        let written = one.written
        #expect(written.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 } && Component.parse(written) == [one])
        one.setText("DESCRIPTION", "")
        #expect(one.properties.isEmpty)
    }
    @Test func broken() {
        #expect(Component.parse("").isEmpty && Component.parse("BEGIN:A\nnonsense\nEND:B\n").isEmpty)
        #expect(Component.parse("BEGIN:A\nBEGIN:B\nX:1\nEND:A\n") == [Component("A", [], [Component("B", [Property("X", "1")])])])
        // A break inside a value cannot add lines.
        #expect(!Component("A", [Property("X", "1\nEND:A")]).written.contains("\nEND:A\r\nEND"))
    }
    @Test func oldCards() throws {
        let card = try #require(Component.parse("BEGIN:VCARD\nVERSION:2.1\nN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:M=C3=BCller;J=\n=C3=BCrgen\nTEL;HOME;CELL:123\nitem1.EMAIL;TYPE=INTERNET,WORK:a@b.c\nEND:VCARD").first)
        #expect(Property.split(card["N"]!.value, at: ";") == ["Müller", "Jürgen"] && card["TEL"]?.kinds() == ["home", "cell"] && card["EMAIL"]?.group == "item1" && card["EMAIL"]?.kinds() == ["internet", "work"])
    }
    @Test func moments() throws {
        let berlin = try #require(Moment(Property("DTSTART", "20260701T090000", [("TZID", ["W. Europe Standard Time"])])))
        #expect(berlin.date() == Moment("20260701T070000Z")!.date() && berlin.value == "20260701T090000")
        #expect(Moment("20260230T") == nil && Moment("2026") == nil && Moment("20261224")!.isDay && Moment("20261224")!.property("DTSTART").value == "20261224")
        let own = Zones([Component("VTIMEZONE", [Property("TZID", "Mine")], [Component("STANDARD", [Property("TZOFFSETTO", "+0130")])])])
        #expect(Moment("20260101T013000", zone: "Mine")!.date(own) == Moment("20260101T000000Z")!.date())
        #expect(Zones.none.zone("/freeassociation.sourceforge.net/Tzfile/Europe/Berlin")?.identifier == "Europe/Berlin")
    }
    @Test func spans() {
        #expect(Span("-PT15M") == Span(seconds: -900) && Span("P1W") == Span(days: 7) && Span("P1DT2H") == Span(days: 1, seconds: 7200) && Span("P") == nil && Span("15") == nil && Span("P1H") == nil)
        for text in ["-PT15M", "P1DT2H30M", "PT0S", "-P2D"] { #expect(Span(text)?.text == text) }
    }
}

struct RepeatTests {
    /// The first days that a rule gives.
    private func days(_ rule: String, from start: String, _ count: Int = 10) -> [String] {
        var out: [String] = []
        Repeat(rule)!.each(from: Moment(start)!) { out.append($0.value); return out.count < count }
        return out
    }
    // Most of these are the examples of RFC 5545.
    @Test func simple() {
        #expect(days("FREQ=DAILY;COUNT=3", from: "19970902") == ["19970902", "19970903", "19970904"])
        #expect(days("FREQ=DAILY;UNTIL=19970904", from: "19970902").count == 3)
        #expect(days("FREQ=WEEKLY;INTERVAL=2;WKST=SU;BYDAY=TU,TH;COUNT=4", from: "19970902") == ["19970902", "19970904", "19970916", "19970918"])
        #expect(days("FREQ=YEARLY;COUNT=3", from: "20240229") == ["20240229", "20280229", "20320229"])
        #expect(days("FREQ=MONTHLY;COUNT=3", from: "20260131") == ["20260131", "20260331", "20260531"])
    }
    @Test func weekStart() {
        #expect(days("FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=MO", from: "19970805") == ["19970805", "19970810", "19970819", "19970824"])
        #expect(days("FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=SU", from: "19970805") == ["19970805", "19970817", "19970819", "19970831"])
    }
    @Test func months() {
        #expect(days("FREQ=MONTHLY;COUNT=3;BYDAY=1FR", from: "19970905") == ["19970905", "19971003", "19971107"])
        #expect(days("FREQ=MONTHLY;COUNT=3;BYDAY=-2MO", from: "19970922") == ["19970922", "19971020", "19971117"])
        #expect(days("FREQ=MONTHLY;BYMONTHDAY=-1", from: "20260131", 3) == ["20260131", "20260228", "20260331"])
        #expect(days("FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13", from: "19980213", 3) == ["19980213", "19980313", "19981113"])
        #expect(days("FREQ=MONTHLY;COUNT=3;BYDAY=TU,WE,TH;BYSETPOS=3", from: "19970904") == ["19970904", "19971007", "19971106"])
        #expect(days("FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1", from: "20260130", 3) == ["20260130", "20260227", "20260331"])
    }
    @Test func years() {
        #expect(days("FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10", from: "19971026", 3) == ["19971026", "19981025", "19991031"])
        #expect(days("FREQ=YEARLY;BYDAY=20MO", from: "19970519", 3) == ["19970519", "19980518", "19990517"])
        #expect(days("FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO", from: "19970512", 3) == ["19970512", "19980511", "19990517"])
        #expect(days("FREQ=YEARLY;INTERVAL=3;COUNT=4;BYYEARDAY=1,100,200", from: "19970101") == ["19970101", "19970410", "19970719", "20000101"])
        #expect(days("FREQ=YEARLY;INTERVAL=4;BYMONTH=11;BYDAY=TU;BYMONTHDAY=2,3,4,5,6,7,8", from: "19961105", 3) == ["19961105", "20001107", "20041102"])
    }
    /// The first one is there although the rule does not have it, and one that never comes ends.
    @Test func odd() {
        #expect(days("FREQ=WEEKLY;BYDAY=MO;COUNT=2", from: "20261216") == ["20261216", "20261221"])
        #expect(days("FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=30", from: "20260101") == ["20260101"])
        #expect(Repeat("INTERVAL=2") == nil && Repeat("FREQ=SECONDLY") == nil)
    }
    @Test func time() {
        // At nine on both sides of the change of the clocks.
        var dates: [Date] = []
        Repeat("FREQ=DAILY;COUNT=2")!.each(from: Moment("20260328T090000", zone: "Europe/Berlin")!) { dates.append($0.date()); return true }
        #expect(dates[1].timeIntervalSince(dates[0]) == 23 * 3600)
        #expect(days("FREQ=DAILY;UNTIL=20260329T070000Z", from: "20260328T090000Z").count == 1)
    }
    @Test func writing() {
        for text in ["FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=SU", "FREQ=MONTHLY;UNTIL=20270101T000000Z;BYDAY=-1FR", "FREQ=YEARLY;BYMONTHDAY=1;BYMONTH=3;X-NEW=7"] { #expect(Repeat(text)?.text == text) }
    }
}
