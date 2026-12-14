import Foundation

/// How something comes again (RRULE).
public struct Repeat: Equatable, Sendable {
    public enum Often: String, Sendable, CaseIterable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }
    /// A day of the week, 1 for Sunday, and which of them: 2 for the second, -1 for the last, 0 for all.
    public struct Weekday: Equatable, Hashable, Sendable { public var which: Int, day: Int; public init(_ day: Int, which: Int = 0) { (self.day, self.which) = (day, which) } }
    public var often: Often, every = 1, count: Int?, until: Moment?
    public var weekdays: [Weekday] = [], days: [Int] = [], months: [Int] = [], positions: [Int] = [], yearDays: [Int] = [], weeks: [Int] = []
    public var firstWeekday = 2
    /// What is not known here, so that it is not lost.
    private var rest: [String] = []
    private static let names = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    public init(_ often: Often, every: Int = 1) { (self.often, self.every) = (often, every) }
    public init?(_ text: String) {
        var often: Often?
        self.often = .daily
        for part in text.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            let value = pair[1].uppercased(), numbers = value.split(separator: ",").compactMap { Int($0) }
            switch pair[0].uppercased() {
            case "FREQ": often = Often(rawValue: value)
            case "INTERVAL": every = max(1, Int(value) ?? 1)
            case "COUNT": count = Int(value).map { max(1, $0) }
            case "UNTIL": until = Moment(value)
            case "BYDAY": weekdays = value.split(separator: ",").compactMap { text in Self.names.firstIndex(of: String(text.suffix(2))).map { Weekday($0 + 1, which: Int(text.dropLast(2)) ?? 0) } }
            case "BYMONTHDAY": days = numbers.filter { (1...31).contains(abs($0)) }
            case "BYMONTH": months = numbers.filter { (1...12).contains($0) }
            case "BYSETPOS": positions = numbers.filter { $0 != 0 }
            case "BYYEARDAY": yearDays = numbers.filter { (1...366).contains(abs($0)) }
            case "BYWEEKNO": weeks = numbers.filter { (1...53).contains(abs($0)) }
            case "WKST": firstWeekday = (Self.names.firstIndex(of: value) ?? 1) + 1
            default: rest.append(String(part))
            }
        }
        guard let often else { return nil }
        self.often = often
    }
    public var text: String {
        var out = ["FREQ=" + often.rawValue]
        func list(_ name: String, _ numbers: [Int]) { if !numbers.isEmpty { out.append(name + "=" + numbers.map(String.init).joined(separator: ",")) } }
        if every > 1 { out.append("INTERVAL=\(every)") }
        if let count { out.append("COUNT=\(count)") } else if let until { out.append("UNTIL=" + until.value) }
        if !weekdays.isEmpty { out.append("BYDAY=" + weekdays.map { ($0.which == 0 ? "" : "\($0.which)") + Self.names[$0.day - 1] }.joined(separator: ",")) }
        list("BYMONTHDAY", days); list("BYMONTH", months); list("BYSETPOS", positions); list("BYYEARDAY", yearDays); list("BYWEEKNO", weeks)
        if firstWeekday != 2 { out.append("WKST=" + Self.names[firstWeekday - 1]) }
        return (out + rest).joined(separator: ";")
    }

    // MARK: Finding the days

    /// A day as a number, so that nothing depends on clocks: 0 is 1 January 1970.
    /// Days counted from the first of 1970, in the calendar that files use.
    public struct Day: Equatable {
        public static func number(_ y: Int, _ m: Int, _ d: Int) -> Int {
            let y = m <= 2 ? y - 1 : y, era = (y >= 0 ? y : y - 399) / 400, of = y - era * 400
            return era * 146097 + of * 365 + of / 4 - of / 100 + (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1 - 719468
        }
        public static func date(_ n: Int) -> (y: Int, m: Int, d: Int) {
            let z = n + 719468, era = (z >= 0 ? z : z - 146096) / 146097, doe = z - era * 146097, yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
            let doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153, m = mp < 10 ? mp + 3 : mp - 9
            return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
        }
        /// 1 for Sunday.
        public static func weekday(_ n: Int) -> Int { ((n + 4) % 7 + 7) % 7 + 1 }
        public static func length(_ y: Int, _ m: Int) -> Int { number(m == 12 ? y + 1 : y, m == 12 ? 1 : m + 1, 1) - number(y, m, 1) }
    }

    /// The moments after each other, the first one included, until `body` says
    /// false. Each has the time of day and the zone of the first.
    public func each(from start: Moment, _ body: (Moment) -> Bool) {
        let first = Day.number(start.year, start.month, start.day)
        var found = 0, empty = 0, step = 0
        /// Returns false at the end.
        func give(_ n: Int) -> Bool {
            let (y, m, d) = Day.date(n)
            var one = start
            (one.year, one.month, one.day) = (y, m, d)
            if let until {
                if until.isDay || start.isDay { if Day.number(until.year, until.month, until.day) < n { return false } } else if one.date() > until.date() { return false }
            }
            found += 1
            return body(one) && (count == nil || found < count!)
        }
        // The first counts even if the rule does not have it.
        let isFirstIn = { self.period(0, start, first).contains(first) }()
        if !isFirstIn, !give(first) { return }
        while empty < 1500 {
            let all = period(step, start, first).filter { $0 >= first }
            step += 1
            empty = all.isEmpty ? empty + 1 : 0
            for n in all where !give(n) { return }
            if let last = all.last, Day.date(last).y > start.year + 400 { return }
        }
    }

    /// The days of one turn: a day, week, month or year.
    private func period(_ step: Int, _ start: Moment, _ first: Int) -> [Int] {
        var out: [Int]
        func fits(_ n: Int) -> Bool {
            let (y, m, d) = Day.date(n)
            if !months.isEmpty, !months.contains(m) { return false }
            if !days.isEmpty, !days.contains(d), !days.contains(d - Day.length(y, m) - 1) { return false }
            return true
        }
        func choose(_ from: Int, _ to: Int) -> [Int] {
            var out: [Int] = []
            for one in weekdays {
                let all = (from...to).filter { Day.weekday($0) == one.day }
                if one.which == 0 { out += all } else { let i = one.which > 0 ? one.which - 1 : all.count + one.which; if all.indices.contains(i) { out.append(all[i]) } }
            }
            return out
        }
        switch often {
        case .daily:
            let n = first + step * every
            out = fits(n) && (weekdays.isEmpty || weekdays.contains { $0.day == Day.weekday(n) }) ? [n] : []
        case .weekly:
            let monday = first - (Day.weekday(first) - firstWeekday + 7) % 7 + step * every * 7
            let wanted = weekdays.isEmpty ? [Day.weekday(first)] : weekdays.map(\.day)
            out = (0..<7).map { monday + $0 }.filter { wanted.contains(Day.weekday($0)) && fits($0) }
        case .monthly:
            let m0 = start.month - 1 + step * every, y = start.year + m0 / 12, m = m0 % 12 + 1, from = Day.number(y, m, 1), to = from + Day.length(y, m) - 1
            if !months.isEmpty, !months.contains(m) { return [] }
            if weekdays.isEmpty { out = days.isEmpty ? (start.day <= to - from + 1 ? [from + start.day - 1] : []) : (from...to).filter(fits) } else { out = choose(from, to).filter(fits) }
        case .yearly:
            let y = start.year + step * every, from = Day.number(y, 1, 1), to = Day.number(y, 12, 31)
            if !yearDays.isEmpty {
                out = yearDays.map { $0 > 0 ? from + $0 - 1 : to + $0 + 1 }.filter { n in (from...to).contains(n) && fits(n) && (weekdays.isEmpty || weekdays.contains { $0.day == Day.weekday(n) }) }
            } else if !weeks.isEmpty {
                // Week 1 is the first with at least four days of the year.
                func begin(_ year: Int) -> Int { let n = Day.number(year, 1, 1), back = (Day.weekday(n) - firstWeekday + 7) % 7; return n - back + (back > 3 ? 7 : 0) }
                let one = begin(y), count = (begin(y + 1) - one) / 7, wanted = weekdays.isEmpty ? [Day.weekday(first)] : weekdays.map(\.day)
                out = weeks.map { $0 > 0 ? $0 : count + $0 + 1 }.filter { (1...count).contains($0) }.flatMap { week in (0..<7).map { one + (week - 1) * 7 + $0 } }.filter { wanted.contains(Day.weekday($0)) && (months.isEmpty || months.contains(Day.date($0).m)) }
            } else if !weekdays.isEmpty {
                out = months.isEmpty && days.isEmpty ? choose(from, to) : (months.isEmpty ? Array(1...12) : months).flatMap { m -> [Int] in let a = Day.number(y, m, 1); return choose(a, a + Day.length(y, m) - 1) }.filter(fits)
            } else {
                out = (months.isEmpty ? days.isEmpty ? [start.month] : Array(1...12) : months).flatMap { m -> [Int] in
                    let a = Day.number(y, m, 1), length = Day.length(y, m)
                    return days.isEmpty ? start.day <= length ? [a + start.day - 1] : [] : (a..<(a + length)).filter(fits)
                }
            }
        }
        out = Array(Set(out)).sorted()
        if !positions.isEmpty { out = Set(positions.map { $0 > 0 ? $0 - 1 : out.count + $0 }).filter(out.indices.contains).sorted().map { out[$0] } }
        return out
    }
}
