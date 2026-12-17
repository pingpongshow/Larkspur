import Foundation
import Testing
@testable import Clock

struct ClockTests {
    private var berlin: Calendar { var c = Calendar(identifier: .gregorian); (c.timeZone, c.locale, c.firstWeekday) = (TimeZone(identifier: "Europe/Berlin")!, Locale(identifier: "en_US"), 2); return c }
    private func date(_ text: String) -> Date { let f = DateFormatter(); (f.locale, f.timeZone, f.dateFormat) = (Locale(identifier: "en_US_POSIX"), TimeZone(identifier: "Europe/Berlin"), "yyyy-MM-dd HH:mm:ss"); return f.date(from: text)! }

    @Test func once() {
        let alarm = Alarm(hour: 7, minute: 30)
        #expect(alarm.next(after: date("2026-12-14 06:00:00"), berlin) == date("2026-12-14 07:30:00"))
        #expect(alarm.next(after: date("2026-12-14 07:30:00"), berlin) == date("2026-12-15 07:30:00"))
        #expect(Alarm(isOn: false).next(after: Date(), berlin) == nil)
    }
    @Test func days() {
        // The 14th of December 2026 is a Monday.
        let alarm = Alarm(hour: 7, minute: 30, days: [2, 4])
        #expect(alarm.next(after: date("2026-12-14 08:00:00"), berlin) == date("2026-12-16 07:30:00"))
        #expect(alarm.next(after: date("2026-12-17 08:00:00"), berlin) == date("2026-12-21 07:30:00"))
        #expect(alarm.summary(berlin) == "Mon, Wed")
        #expect(Alarm(days: [1, 2]).summary(berlin) == "Mon, Sun")
        #expect(Alarm(days: Set(2...6)).summary(berlin) == "Weekdays")
        #expect(Alarm(days: [1, 7]).summary(berlin) == "Weekends")
        #expect(Alarm(days: [6]).summary(berlin) == "Every Friday")
        #expect(Alarm().summary(berlin) == "Never")
    }
    @Test func changeOfClocks() {
        // At two it is three.
        #expect(Alarm(hour: 2, minute: 30).next(after: date("2027-03-28 00:00:00"), berlin) == date("2027-03-28 03:00:00"))
        #expect(Alarm(hour: 7, minute: 0).next(after: date("2027-03-27 08:00:00"), berlin) == date("2027-03-28 07:00:00"))
    }
    @Test func snooze() {
        var alarm = Alarm(hour: 7, minute: 0, days: [2])
        alarm.snoozed = date("2026-12-14 07:09:00")
        #expect(alarm.next(after: date("2026-12-14 07:00:05"), berlin) == date("2026-12-14 07:09:00"))
        #expect(alarm.next(after: date("2026-12-14 07:09:00"), berlin) == date("2026-12-21 07:00:00"))
    }
    @Test func ringing() {
        let now = date("2026-12-16 07:00:03")
        var alarm = Alarm(hour: 7, minute: 0, since: date("2026-12-14 06:00:00"))
        // Only the last of those that were missed.
        #expect(alarm.due(now, berlin) == date("2026-12-16 07:00:00"))
        alarm.rang(now)
        #expect(alarm.due(now, berlin) == nil && !alarm.isOn)
        alarm.snoozed = date("2026-12-16 07:09:03")
        #expect(alarm.isWaiting && alarm.due(date("2026-12-16 07:09:03"), berlin) == date("2026-12-16 07:09:03"))
        var daily = Alarm(hour: 7, minute: 0, days: Set(1...7), since: date("2026-12-15 08:00:00"))
        #expect(daily.due(now, berlin) != nil)
        daily.rang(now)
        #expect(daily.isOn && daily.due(now, berlin) == nil && daily.next(after: now, berlin) == date("2026-12-17 07:00:00"))
    }
    @Test func stopwatch() {
        let now = Date()
        let watch = Stopwatch(started: now.addingTimeInterval(-5), before: 10, laps: [4, 9])
        #expect(watch.lengths(now).map { $0.rounded() } == [4, 5, 6])
        #expect(Span.exact(65.378, point: ".") == "01:05.37")
        #expect(Span.exact(3725.5, point: ",") == "1:02:05,50")
    }
    @Test func spans() {
        #expect(Span.text(59.2) == "1:00")
        #expect(Span.text(3661) == "1:01:01")
        #expect(Span.words(5400) == "1 hr 30 min")
        #expect(Span.ahead(19800) == "+5:30 HRS")
        #expect(Span.ahead(-3600) == "−1 HRS")
        #expect(Span.ahead(0) == "+0 HRS")
        #expect(Span.aheadWords(19800) == "5:30 hours ahead")
        #expect(Span.aheadWords(-3600) == "1 hour behind")
        #expect(Span.aheadWords(0) == "Same time")
    }
    @Test func cities() {
        #expect(Cities.all.contains { $0.city.name == "San Francisco" })
        #expect(Cities.all.contains { $0.city.name == "Oslo" })
        #expect(Cities.all.allSatisfy { TimeZone(identifier: $0.city.zone) != nil })
        // Each knows where it lies, those kept before that too.
        #expect(Cities.all.allSatisfy { $0.city.latitude != nil && abs($0.city.latitude!) <= 90 && abs($0.city.longitude!) <= 180 })
        let oslo = Cities.locate(City(name: "Oslo", zone: "Europe/Oslo"))!
        #expect(abs(oslo.latitude - 59.9) < 0.2 && abs(oslo.longitude - 10.75) < 0.2)
        let x = Cities.place("+404251-0740023")!
        #expect(abs(x.0 - 40.714) < 0.001 && abs(x.1 + 74.0064) < 0.001)
        #expect(Cities.place("-3352+15113")!.0 < -33.8)
        #expect(Cities.place("nonsense") == nil)
    }
    @Test func timers() {
        let now = Date()
        #expect(Countdown(seconds: 60, ends: now.addingTimeInterval(20), left: 60).rest(now) == 20)
        #expect(Countdown(seconds: 60, left: 45).rest(now) == 45)
        var settings = ClockSettings()
        #expect(!settings.isArmed)
        settings.timers = [Countdown(seconds: 60, ends: now, left: 60)]
        #expect(settings.isArmed)
    }
    @Test func olderSettings() throws {
        // Before timers had sounds and recents names, and cities places.
        let old = #"{"tab":"timers","cities":[{"name":"Oslo","zone":"Europe/Oslo"}],"alarms":[],"timers":[{"id":"a","seconds":60,"label":"","left":60}],"stopwatch":{"before":0,"laps":[]},"recent":[300,60],"timerSound":""}"#
        let s = try JSONDecoder().decode(ClockSettings.self, from: Data(old.utf8))
        #expect(s.timers.count == 1 && s.timers[0].sound == "")
        #expect(s.recents == [ClockSettings.Recent(seconds: 300), ClockSettings.Recent(seconds: 60)])
        #expect(s.cities == [City(name: "Oslo", zone: "Europe/Oslo")] && s.cities[0].latitude == nil)
        let again = try JSONDecoder().decode(ClockSettings.self, from: JSONEncoder().encode(s))
        #expect(again.recents == s.recents && again.timers == s.timers)
    }
}
