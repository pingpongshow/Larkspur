import Foundation

extension Component {
    /// Describes each time zone that it names and does not describe yet.
    public func withZones() -> Component {
        var out = self, known = Set(children.filter { $0.name == "VTIMEZONE" }.map { $0.text("TZID") }), new: [Component] = []
        func look(_ one: Component) {
            for p in one.properties { if let name = p.parameter("TZID"), known.insert(name).inserted, let zone = TimeZone(identifier: name) { new.append(Self.zone(zone, name, near: Moment(p)?.date() ?? Date())) } }
            one.children.forEach(look)
        }
        children.forEach(look)
        out.children = new + children
        return out
    }

    /// A time zone as calendar files describe it, with the rules of these years.
    static func zone(_ zone: TimeZone, _ name: String, near date: Date) -> Component {
        func offset(_ seconds: Int) -> String {
            let n = abs(seconds), text = String(format: "%@%02d%02d", seconds < 0 ? "-" : "+", n / 3600, n / 60 % 60)
            return n % 60 == 0 ? text : text + String(format: "%02d", n % 60)
        }
        func part(_ kind: String, _ start: String, _ from: Int, _ to: Int, _ rule: String? = nil) -> Component {
            Component(kind, [Property("DTSTART", start), Property("TZOFFSETFROM", offset(from)), Property("TZOFFSETTO", offset(to))] + (rule.map { [Property("RRULE", $0)] } ?? []))
        }
        /// When the clocks change after a moment, as they show it before that.
        func change(_ after: Date) -> (date: Date, wall: Moment, from: Int, to: Int)? {
            guard let next = zone.nextDaylightSavingTimeTransition(after: after) else { return nil }
            let from = zone.secondsFromGMT(for: next.addingTimeInterval(-1)), to = zone.secondsFromGMT(for: next.addingTimeInterval(1))
            return (next, Moment(next.addingTimeInterval(Double(from)), zone: TimeZone(secondsFromGMT: 0)!), from, to)
        }
        let start = date.addingTimeInterval(-366 * 86400)
        // Not if they stopped doing so before this date, or change only once.
        guard let one = change(start), let two = change(one.date.addingTimeInterval(1)), let three = change(two.date.addingTimeInterval(1)), let four = change(three.date.addingTimeInterval(1)),
              one.from == two.to, one.to == two.from, one.to == three.to, two.to == four.to, three.wall.month == one.wall.month, four.wall.month == two.wall.month else {
            let now = zone.secondsFromGMT(for: date)
            return Component("VTIMEZONE", [Property("TZID", name)], [part("STANDARD", "19700101T000000", now, now)])
        }
        func rule(_ a: Moment, _ b: Moment) -> String {
            func isLast(_ m: Moment) -> Bool { m.day + 7 > Repeat.Day.length(m.year, m.month) }
            let day = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"][Repeat.Day.weekday(Repeat.Day.number(a.year, a.month, a.day)) - 1]
            return "FREQ=YEARLY;BYMONTH=\(a.month);BYDAY=\(isLast(a) && isLast(b) ? -1 : (a.day - 1) / 7 + 1)\(day)"
        }
        let parts = [(one, three), (two, four)].map { a, b in
            part(a.to > a.from ? "DAYLIGHT" : "STANDARD", String(a.wall.value.prefix { $0 != "Z" }), a.from, a.to, rule(a.wall, b.wall))
        }
        return Component("VTIMEZONE", [Property("TZID", name)], parts)
    }
}
