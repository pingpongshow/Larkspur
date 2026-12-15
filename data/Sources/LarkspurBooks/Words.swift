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
    public static let colors: [(name: String, color: String)] = [(tr("Blue"), "#3B82F6"), (tr("Purple"), "#8B5CF6"), (tr("Pink"), "#EC4899"), (tr("Red"), "#EF4444"), (tr("Orange"), "#F97316"), (tr("Yellow"), "#EAB308"), (tr("Green"), "#10B981"), (tr("Teal"), "#14B8A6"), (tr("Brown"), "#A16207"), (tr("Graphite"), "#64748B")]
}

extension Repeat {
    /// "first", "second" … "last", as in "on the first Monday".
    static func place(_ which: Int) -> String {
        switch which {
        case 1: tr("first", context: "repeat")
        case 2: tr("second", context: "repeat")
        case 3: tr("third", context: "repeat")
        case 4: tr("fourth", context: "repeat")
        case 5: tr("fifth", context: "repeat")
        case -1: tr("last", context: "repeat")
        case -2: tr("second to last", context: "repeat")
        default: tr("\(which).", context: "repeat")
        }
    }
    /// "Every 2 weeks on Monday and Friday, until 3 March 2027".
    public func words(from start: Moment) -> String {
        let calendar = RegionSettings.store.settings.calendar, names = calendar.standaloneWeekdaySymbols
        var out = switch often {
        case .daily: every == 1 ? tr("Every day") : tr("Every \(every) days", one: "Every \(every) day", count: every)
        case .weekly: every == 1 ? tr("Every week") : tr("Every \(every) weeks", one: "Every \(every) week", count: every)
        case .monthly: every == 1 ? tr("Every month") : tr("Every \(every) months", one: "Every \(every) month", count: every)
        case .yearly: every == 1 ? tr("Every year") : tr("Every \(every) years", one: "Every \(every) year", count: every)
        }
        let first = weekday(of: start)
        func list(_ all: [String]) -> String {
            guard all.count > 1 else { return all.first ?? "" }
            let most = all.dropLast().joined(separator: ", "), last = all.last!
            return tr("\(most) and \(last)")
        }
        if !weekdays.isEmpty {
            let sorted = weekdays.sorted { ($0.day - calendar.firstWeekday + 7) % 7 < ($1.day - calendar.firstWeekday + 7) % 7 }
            if Set(weekdays.map(\.day)) == [2, 3, 4, 5, 6], weekdays.allSatisfy({ $0.which == 0 }), positions.isEmpty, every == 1, often == .weekly || often == .daily { out = tr("Every weekday") }
            else if let one = positions.first ?? weekdays.first.map(\.which), one != 0 {
                let place = Self.place(one)
                let what = Set(weekdays.map(\.day)) == [2, 3, 4, 5, 6] ? tr("weekday", context: "repeat") : Set(weekdays.map(\.day)).count == 7 ? tr("day", context: "repeat") : list(sorted.map { names[$0.day - 1] })
                out = tr("\(out) on the \(place) \(what)")
            } else if often != .weekly || weekdays.map(\.day) != [first] {
                let days = list(sorted.map { names[$0.day - 1] })
                out = tr("\(out) on \(days)", context: "weekdays")
            }
        } else if !days.isEmpty, days != [start.day] {
            if days == [-1] { out = tr("\(out) on the last day") } else {
                let numbers = list(days.map { $0 < 0 ? tr("\(-$0) from the end") : DateWords.number($0) })
                out = tr("\(out) on day \(numbers)")
            }
        }
        if !months.isEmpty, months != [start.month] {
            let names = list(months.map { calendar.standaloneMonthSymbols[($0 - 1) % calendar.standaloneMonthSymbols.count] })
            out = tr("\(out) in \(names)", context: "months")
        }
        if let until {
            let day = DateWords.text(until.date(), "dMMMMy")
            out = tr("\(out), until \(day)")
        } else if let count { out = tr("\(out), \(count) times", one: "\(out), once", count: count) }
        return out
    }
    func weekday(of start: Moment) -> Int { Calendar(identifier: .gregorian).component(.weekday, from: start.date(here: TimeZone(secondsFromGMT: 0)!)) }
}

extension Component.Alert {
    public func words(isDay: Bool) -> String {
        let end = if case .beforeEnd = self { true } else { false }
        switch self {
        case .at(let date):
            let day = DateWords.day(date), time = DateWords.text(date, "jmm")
            return tr("\(day) at \(time)")
        case .before(let span), .beforeEnd(let span):
            let s = span.days * 86400 + span.seconds
            if isDay, !end {
                // Counted from midnight: the evening before is a day before.
                let days = Int((Double(-s) / 86400).rounded(.up)), at = s + days * 86400
                let time = DateWords.text(Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(at)), "jmm")
                if days == 0 { return tr("On the day at \(time)") }
                if days < 0 { return tr("\(-days) days after at \(time)", one: "\(-days) day after at \(time)", count: -days) }
                if days == 7 { return tr("1 week before at \(time)") }
                return tr("\(days) days before at \(time)", one: "\(days) day before at \(time)", count: days)
            }
            let n = abs(s)
            if n == 0 { return end ? tr("At the end") : tr("At the start") }
            let amount = n % 604800 == 0 ? tr("\(n / 604800) weeks", one: "\(n / 604800) week", count: n / 604800, context: "span")
                : n % 86400 == 0 ? tr("\(n / 86400) days", one: "\(n / 86400) day", count: n / 86400, context: "span")
                : n % 3600 == 0 ? tr("\(n / 3600) hours", one: "\(n / 3600) hour", count: n / 3600, context: "span")
                : tr("\((n + 30) / 60) minutes", one: "\((n + 30) / 60) minute", count: (n + 30) / 60, context: "span")
            if s < 0 { return end ? tr("\(amount) before the end") : tr("\(amount) before") }
            return end ? tr("\(amount) after the end") : tr("\(amount) after the start")
        }
    }
    /// What can be chosen.
    public static func choices(isDay: Bool) -> [Component.Alert] {
        (isDay ? [9, -15, -39, -159].map { $0 * 3600 } : [0, -300, -600, -900, -1800, -3600, -7200, -86400, -172800, -604800]).map { .before(Span(seconds: $0)) }
    }
}
