import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension Color {
    /// "#3B82F6", or with two more digits for how solid it is, which does not matter here.
    public init?(_ text: String) {
        let digits = text.drop { $0 == "#" }
        guard digits.count >= 6, let n = UInt32(digits.prefix(6), radix: 16) else { return nil }
        self.init(hex: n)
    }
    /// For words on a light tint of it.
    public var strong: Color { Theme.appearance == .dark ? mixed(with: Color(1, 1, 1), 0.55) : mixed(with: Color(0, 0, 0), 0.42) }
}
extension BookInfo {
    public var tint: Color { Color(color) ?? Color(hex: 0x3B82F6) }
    public static let colors: [(name: String, color: String)] = [("Blue", "#3B82F6"), ("Purple", "#8B5CF6"), ("Pink", "#EC4899"), ("Red", "#EF4444"), ("Orange", "#F97316"), ("Yellow", "#EAB308"), ("Green", "#10B981"), ("Teal", "#14B8A6"), ("Brown", "#A16207"), ("Graphite", "#64748B")]
}

extension Repeat {
    static let places = [1: "first", 2: "second", 3: "third", 4: "fourth", 5: "fifth", -1: "last", -2: "second to last"]
    /// "Every 2 weeks on Monday and Friday, until 3 March 2027".
    public func words(from start: Moment) -> String {
        let calendar = RegionSettings.store.settings.calendar, names = calendar.standaloneWeekdaySymbols
        let unit = [Often.daily: "day", .weekly: "week", .monthly: "month", .yearly: "year"][often]!
        var out = every == 1 ? "Every \(unit)" : "Every \(every) \(unit)s"
        let first = weekday(of: start)
        func list(_ all: [String]) -> String { all.count < 2 ? all.first ?? "" : all.dropLast().joined(separator: ", ") + " and " + all.last! }
        if !weekdays.isEmpty {
            let sorted = weekdays.sorted { ($0.day - calendar.firstWeekday + 7) % 7 < ($1.day - calendar.firstWeekday + 7) % 7 }
            if Set(weekdays.map(\.day)) == [2, 3, 4, 5, 6], weekdays.allSatisfy({ $0.which == 0 }), positions.isEmpty, every == 1, often == .weekly || often == .daily { out = "Every weekday" }
            else if let one = positions.first ?? weekdays.first.map(\.which), one != 0 {
                let place = Self.places[one] ?? "\(one)."
                out += " on the \(place) " + (Set(weekdays.map(\.day)) == [2, 3, 4, 5, 6] ? "weekday" : Set(weekdays.map(\.day)).count == 7 ? "day" : list(sorted.map { names[$0.day - 1] }))
            } else if often != .weekly || weekdays.map(\.day) != [first] { out += " on " + list(sorted.map { names[$0.day - 1] }) }
        } else if !days.isEmpty, days != [start.day] { out += days == [-1] ? " on the last day" : " on day " + list(days.map { $0 < 0 ? "\(-$0) from the end" : DateWords.number($0) }) }
        if !months.isEmpty, months != [start.month] { out += " in " + list(months.map { calendar.standaloneMonthSymbols[($0 - 1) % calendar.standaloneMonthSymbols.count] }) }
        if let until { out += ", until " + DateWords.text(until.date(), "dMMMMy") } else if let count { out += count == 1 ? ", once" : ", \(count) times" }
        return out
    }
    func weekday(of start: Moment) -> Int { Calendar(identifier: .gregorian).component(.weekday, from: start.date(here: TimeZone(secondsFromGMT: 0)!)) }
}

extension Component.Alert {
    public func words(isDay: Bool) -> String {
        let end = if case .beforeEnd = self { true } else { false }
        switch self {
        case .at(let date): return DateWords.day(date) + " at " + DateWords.text(date, "jmm")
        case .before(let span), .beforeEnd(let span):
            let s = span.days * 86400 + span.seconds
            if isDay, !end {
                // Counted from midnight: the evening before is a day before.
                let days = Int((Double(-s) / 86400).rounded(.up)), at = s + days * 86400
                let time = DateWords.text(Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(at)), "jmm")
                return (days <= 0 ? days == 0 ? "On the day" : "\(-days) days after" : days == 7 ? "1 week before" : days == 1 ? "1 day before" : "\(days) days before") + " at " + time
            }
            let what = end ? "the end" : "the start", n = abs(s)
            if n == 0 { return end ? "At the end" : "At the start" }
            let (count, unit) = n % 604800 == 0 ? (n / 604800, "week") : n % 86400 == 0 ? (n / 86400, "day") : n % 3600 == 0 ? (n / 3600, "hour") : ((n + 30) / 60, "minute")
            return "\(count) \(unit)\(count == 1 ? "" : "s") \(s < 0 ? "before" : "after")" + (end || s > 0 ? " " + what : "")
        }
    }
    /// What can be chosen.
    public static func choices(isDay: Bool) -> [Component.Alert] {
        (isDay ? [9, -15, -39, -159].map { $0 * 3600 } : [0, -300, -600, -900, -1800, -3600, -7200, -86400, -172800, -604800]).map { .before(Span(seconds: $0)) }
    }
}
