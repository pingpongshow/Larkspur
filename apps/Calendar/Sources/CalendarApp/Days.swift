import Foundation
import LarkspurBooks
import LarkspurSystem

/// Days as numbers, which count on without gaps, so that one can calculate with them.
enum Days {
    private static var zone = TimeZone.current, gregorian = Calendar(identifier: .gregorian), dates: [Int: Date] = [:]
    static func index(_ date: Date) -> Int {
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return Repeat.Day.number(c.year!, c.month!, c.day!)
    }
    /// When a day begins.
    static func date(_ day: Int) -> Date {
        if let known = dates[day] { return known }
        let (y, m, d) = Repeat.Day.date(day)
        let new = gregorian.date(from: DateComponents(year: y, month: m, day: d)) ?? Date(timeIntervalSince1970: Double(day) * 86400)
        dates[day] = new
        return new
    }
    /// The time of a day on the clock. On the day that the clocks change, it is not the time since midnight.
    static func date(_ day: Int, minute: Int) -> Date {
        if minute >= 1440 || minute < 0 { let (more, rest) = split(minute); return date(day + more, minute: rest) }
        return gregorian.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date(day)) ?? date(day).addingTimeInterval(Double(minute) * 60)
    }
    static func split(_ minutes: Int) -> (days: Int, minutes: Int) { let d = floorDiv(minutes, 1440); return (d, minutes - d * 1440) }
    static func minute(_ date: Date) -> Int { let c = gregorian.dateComponents([.hour, .minute], from: date); return c.hour! * 60 + c.minute! }
    static var today: Int { index(Date()) }
    /// The computer is in another time zone now.
    static func zoneChanged() -> Bool {
        guard TimeZone.current != zone else { return false }
        (zone, dates) = (.current, [:])
        gregorian.timeZone = zone
        return true
    }

    static func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : (a - b + 1) / b }
    static var calendar: Calendar { RegionSettings.store.settings.calendar }
    /// Such as 1 for Sunday, and where that stands in a week.
    static func weekday(_ day: Int) -> Int { Repeat.Day.weekday(day) }
    static func column(_ day: Int, first: Int = calendar.firstWeekday) -> Int { (weekday(day) - first + 7) % 7 }
    static func weekStart(_ day: Int) -> Int { day - column(day) }
    /// Weeks as numbers, too.
    static func week(_ day: Int) -> Int { let start = weekStart(0); return floorDiv(day - start, 7) }
    static func first(ofWeek week: Int) -> Int { weekStart(0) + week * 7 }
    static func monthStart(_ day: Int) -> Int { calendar.dateInterval(of: .month, for: date(day)).map { index($0.start) } ?? day }
    static func isWeekend(_ day: Int) -> Bool { calendar.isDateInWeekend(date(day).addingTimeInterval(43200)) }
    static func add(_ count: Int, _ unit: Calendar.Component, to day: Int) -> Int { calendar.date(byAdding: unit, value: count, to: date(day)).map(index) ?? day }
}
