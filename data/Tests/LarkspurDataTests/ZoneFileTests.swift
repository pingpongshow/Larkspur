import Foundation
import Testing
@testable import LarkspurData

struct ZoneFileTests {
    private let date = ISO8601DateFormatter().date(from: "2026-12-13T12:00:00Z")!
    @Test func rulesOfEuropeAndAmerica() {
        let berlin = Component.zone(TimeZone(identifier: "Europe/Berlin")!, "Europe/Berlin", near: date)
        #expect(berlin.children.first { $0.name == "DAYLIGHT" }?["RRULE"]?.value == "FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU")
        #expect(berlin.children.first { $0.name == "STANDARD" }?["RRULE"]?.value == "FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU")
        #expect(berlin.children.first { $0.name == "STANDARD" }?["TZOFFSETTO"]?.value == "+0100")
        let york = Component.zone(TimeZone(identifier: "America/New_York")!, "America/New_York", near: date)
        #expect(york.children.first { $0.name == "DAYLIGHT" }?["RRULE"]?.value == "FREQ=YEARLY;BYMONTH=3;BYDAY=2SU")
        #expect(york.children.first { $0.name == "DAYLIGHT" }?["DTSTART"]?.value.hasSuffix("T020000") == true)
        #expect(york.children.first { $0.name == "STANDARD" }?["RRULE"]?.value == "FREQ=YEARLY;BYMONTH=11;BYDAY=1SU")
    }
    @Test func withoutSummerTime() {
        let tokyo = Component.zone(TimeZone(identifier: "Asia/Tokyo")!, "Asia/Tokyo", near: date)
        #expect(tokyo.children.map(\.name) == ["STANDARD"])
        #expect(tokyo.children[0]["TZOFFSETTO"]?.value == "+0900")
    }
    @Test func onlyWhatIsMissing() {
        var entry = Entry(new: .event)
        let start = Moment(date, zone: TimeZone(identifier: "Europe/Berlin")!)
        entry.changeAll { $0.place(start, Span(seconds: 3600)) }
        let file = Component.parse(entry.written)[0]
        #expect(file.children.map(\.name) == ["VTIMEZONE", "VEVENT"])
        #expect(file.withZones() == file)
        #expect(Entry(file)?.occurrences(from: date, to: date.addingTimeInterval(60)).count == 1)
    }
}
