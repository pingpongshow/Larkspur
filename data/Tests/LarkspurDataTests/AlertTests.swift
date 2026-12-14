import Foundation
import Testing
@testable import LarkspurData

struct AlertTests {
    private func date(_ text: String) -> Date { Moment(text)!.date() }
    private func due(_ text: String, _ from: String, _ to: String) -> [String] {
        let entry = Entry(text: "BEGIN:VCALENDAR\n" + text + "\nEND:VCALENDAR")!
        return Due.find(entry, after: date(from), to: date(to), morning: 9).map { Moment($0.at, zone: TimeZone(secondsFromGMT: 0)!).value }
    }
    private func alarm(_ trigger: String) -> String { "\nBEGIN:VALARM\nACTION:DISPLAY\nTRIGGER\(trigger)\nEND:VALARM" }

    @Test func events() {
        let one = "BEGIN:VEVENT\nUID:a\nDTSTART:20260301T080000Z\nDTEND:20260301T090000Z\nRRULE:FREQ=DAILY\(alarm(":-PT15M"))\(alarm(";RELATED=END:PT0S"))\nEND:VEVENT"
        #expect(due(one, "20260305T000000Z", "20260306T000000Z") == ["20260305T074500Z", "20260305T090000Z"])
        // The end of the time belongs to it, the beginning does not, so none is told twice.
        #expect(due(one, "20260305T070000Z", "20260305T074500Z") == ["20260305T074500Z"] && due(one, "20260305T074500Z", "20260305T080000Z").isEmpty)
        let far = "BEGIN:VEVENT\nUID:a\nDTSTART:20260501T080000Z\(alarm(":-P14D"))\nEND:VEVENT"
        #expect(due(far, "20260416T000000Z", "20260418T000000Z") == ["20260417T080000Z"])
        #expect(due("BEGIN:VEVENT\nUID:a\nDTSTART:20260501T080000Z\nEND:VEVENT", "20260501T000000Z", "20260502T000000Z").isEmpty)
        #expect(due("BEGIN:VEVENT\nUID:a\nDTSTART:20260501T080000Z\(alarm(";VALUE=DATE-TIME:20260101T000000Z"))\nEND:VEVENT", "20251231T000000Z", "20260102T000000Z") == ["20260101T000000Z"])
    }
    @Test func tasks() {
        #expect(due("BEGIN:VTODO\nUID:a\nDUE:20260301T080000Z\nEND:VTODO", "20260301T000000Z", "20260302T000000Z") == ["20260301T080000Z"])
        #expect(due("BEGIN:VTODO\nUID:a\nDUE:20260301T080000Z\nSTATUS:COMPLETED\nEND:VTODO", "20260301T000000Z", "20260302T000000Z").isEmpty)
        #expect(due("BEGIN:VTODO\nUID:a\nSUMMARY:x\nEND:VTODO", "20260301T000000Z", "20260302T000000Z").isEmpty)
        let day = Due.find(Entry(text: "BEGIN:VCALENDAR\nBEGIN:VTODO\nUID:a\nDUE;VALUE=DATE:20260301\nEND:VTODO\nEND:VCALENDAR")!, after: date("20260301"), to: date("20260302"), morning: 9)
        #expect(day.map(\.at) == [Moment("20260301T090000")!.date()] && day[0].isDay)
    }
}
