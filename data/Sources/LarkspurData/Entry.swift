import Foundation

/// A file of a calendar: an event or a reminder, with all its repetitions and
/// the ones among them that differ.
public struct Entry: Equatable, Sendable {
    public enum Kind: String, Sendable { case event = "VEVENT", task = "VTODO" }
    public private(set) var file: Component
    public let kind: Kind
    public let zones: Zones

    public init?(_ file: Component) {
        guard file.name == "VCALENDAR", let kind = file.children.lazy.compactMap({ Kind(rawValue: $0.name) }).first else { return nil }
        (self.file, self.kind, zones) = (file, kind, Zones(file.children))
    }
    public init?(text: String) { guard let file = Component.parse(text).first else { return nil }; self.init(file) }
    public init(new kind: Kind, uid: String = UUID().uuidString) {
        let now = Moment(Date(), zone: TimeZone(secondsFromGMT: 0)!).value
        file = Component("VCALENDAR", [Property("VERSION", "2.0"), Property("PRODID", "-//Larkspur//Larkspur//EN")],
                         [Component(kind.rawValue, [Property("UID", uid), Property("DTSTAMP", now), Property("CREATED", now)])])
        (self.kind, zones) = (kind, .none)
    }

    /// A file may have several events if somebody exported a whole calendar: one for each.
    public static func split(_ file: Component) -> [Entry] {
        var order: [String] = [], groups: [String: [Component]] = [:]
        for child in file.children where Kind(rawValue: child.name) != nil {
            let uid = child.name + child.text("UID")
            if groups[uid] == nil { order.append(uid) }
            groups[uid, default: []].append(child)
        }
        let zones = file.children.filter { $0.name == "VTIMEZONE" }
        return order.compactMap { uid in
            var one = file
            one.properties.removeAll { $0.name == "METHOD" || $0.name.hasPrefix("X-WR-") }
            one.children = zones + groups[uid]!
            // Without a name of its own it could not be found again.
            if one.children.last!.text("UID").isEmpty { let new = UUID().uuidString; for i in one.children.indices where Kind(rawValue: one.children[i].name) != nil { one.children[i]["UID"] = Property("UID", new) } }
            return Entry(one)
        }
    }

    private var mainIndex: Int? { file.children.firstIndex { $0.name == kind.rawValue && $0["RECURRENCE-ID"] == nil } }
    /// What holds for all. Somebody who was invited to one of many has only that one.
    public var main: Component {
        get { file.children[mainIndex ?? file.children.firstIndex { $0.name == kind.rawValue }!] }
        set { file.children[mainIndex ?? file.children.firstIndex { $0.name == kind.rawValue }!] = newValue }
    }
    public var changed: [Component] { mainIndex == nil ? file.children.filter { $0.name == kind.rawValue } : file.children.filter { $0.name == kind.rawValue && $0["RECURRENCE-ID"] != nil } }
    public var uid: String { main.text("UID") }
    public var rule: Repeat? { mainIndex == nil ? nil : main["RRULE"].flatMap { Repeat($0.value) } }
    public var repeats: Bool { mainIndex != nil && (main["RRULE"] != nil || main["RDATE"] != nil) }
    /// With the time zones it uses, as other programs need them.
    public var written: String { file.withZones().written }

    // MARK: When

    /// One time that it takes place.
    public struct Occurrence: Equatable, Sendable {
        public var start: Date, end: Date, isDay: Bool
        /// Which one it is: when it would be if it had not been moved.
        public var id: Moment
        public var content: Component
        public init(start: Date, end: Date, isDay: Bool, id: Moment, content: Component) { (self.start, self.end, self.isDay, self.id, self.content) = (start, end, isDay, id, content) }
    }
    private func start(_ one: Component) -> Moment? { (one["DTSTART"] ?? one["DUE"]).flatMap { Moment($0) } }
    private func length(_ one: Component, _ start: Moment) -> Span {
        if let text = one["DURATION"]?.value, let span = Span(text), span.days >= 0, span.seconds >= 0 { return span }
        guard let end = (one["DTEND"] ?? one["DUE"]).flatMap({ Moment($0) }) else { return start.isDay ? Span(days: 1) : Span() }
        if start.isDay { return Span(days: max(1, Repeat.Day.number(end.year, end.month, end.day) - Repeat.Day.number(start.year, start.month, start.day))) }
        return Span(seconds: max(0, Int(end.date(zones).timeIntervalSince(start.date(zones)))))
    }
    private func occurrence(_ one: Component, _ start: Moment, _ id: Moment, _ length: Span) -> Occurrence {
        let date = start.date(zones)
        return Occurrence(start: date, end: length.after(date), isDay: start.isDay, id: id, content: one)
    }
    private func dates(_ name: String) -> [Moment] {
        main.all(name).flatMap { p in p.value.split(separator: ",").compactMap { Moment(String($0.prefix { $0 != "/" }), zone: p.parameter("TZID")) } }
    }

    /// All that touch the time from `from` to before `to`, the first one first. With
    /// `most` it stops looking after so many.
    public func occurrences(from: Date, to: Date, most: Int = .max) -> [Occurrence] {
        var out: [Occurrence] = []
        func add(_ one: Occurrence) {
            // Something without a length counts where it begins.
            if one.start < to, one.end > from || one.start == one.end && one.start >= from { out.append(one) }
        }
        var moved = Set<Date>()
        for one in changed {
            guard let id = one["RECURRENCE-ID"].flatMap({ Moment($0) }) else { continue }
            moved.insert(id.date(zones))
            if let start = start(one) { add(occurrence(one, start, id, length(one, start))) }
        }
        guard mainIndex != nil, let start = start(main) else { return out }
        let one = main, length = length(one, start)
        guard repeats else { add(occurrence(one, start, start, length)); return out }
        let without = Set(dates("EXDATE").map { $0.date(zones) }), days = Set(dates("EXDATE").filter(\.isDay).map { [$0.year, $0.month, $0.day] })
        func take(_ m: Moment) {
            let o = occurrence(one, m, m, length)
            if !without.contains(o.start), !moved.contains(o.start), !days.contains([m.year, m.month, m.day]) { add(o) }
        }
        // Far before what is wanted, there is no need to know the exact time.
        let early = Moment(day: from.addingTimeInterval(-Double(length.days * 86400 + length.seconds) - 2 * 86400)), limit = Repeat.Day.number(early.year, early.month, early.day)
        let late = to == .distantFuture ? to : to.addingTimeInterval(86400)
        if let rule {
            rule.each(from: start) { m in
                if Repeat.Day.number(m.year, m.month, m.day) < limit { return true }
                take(m)
                return out.count < most && m.date(zones) < late
            }
        } else { take(start) }
        let known = Set(out.map(\.start))
        for m in dates("RDATE") where !known.contains(m.date(zones)) { take(m) }
        out.sort { $0.start < $1.start }
        return most < out.count ? Array(out.prefix(most)) : out
    }

    // MARK: Changing

    /// Marks it as changed, so that others know which is newer.
    static func stamp(_ one: inout Component) {
        let now = Moment(Date(), zone: TimeZone(secondsFromGMT: 0)!).value
        one["DTSTAMP"] = Property("DTSTAMP", now)
        one["LAST-MODIFIED"] = Property("LAST-MODIFIED", now)
        one["SEQUENCE"] = Property("SEQUENCE", String((Int(one.text("SEQUENCE")) ?? 0) + 1))
    }
    /// Changes all. If they begin at another time now, the ones that differ or are
    /// left out go with them.
    public mutating func changeAll(_ body: (inout Component) -> Void) {
        let old = start(main)
        var new = main
        body(&new)
        Self.stamp(&new)
        main = new
        guard let old, let start = start(new), start != old, mainIndex != nil else { return }
        let days = Repeat.Day.number(start.year, start.month, start.day) - Repeat.Day.number(old.year, old.month, old.day), zones = zones
        func shift(_ m: Moment) -> Moment {
            var out = m
            let d = Repeat.Day.date(Repeat.Day.number(m.year, m.month, m.day) + days)
            (out.year, out.month, out.day, out.isDay, out.zone) = (d.y, d.m, d.d, start.isDay, start.zone)
            out.seconds = start.isDay ? 0 : old.isDay || m.zone != old.zone ? start.seconds : m.seconds + start.seconds - old.seconds
            return (0..<86400).contains(out.seconds) ? out : start.zone == .floating ? out : Moment(m.date(zones).addingTimeInterval(start.date(zones).timeIntervalSince(old.date(zones))))
        }
        let left = dates("EXDATE").map { shift($0).property("EXDATE") }, more = dates("RDATE").map { shift($0).property("RDATE") }
        new.properties.removeAll { $0.name == "EXDATE" || $0.name == "RDATE" }
        new.properties += left + more
        main = new
        for i in file.children.indices where file.children[i].name == kind.rawValue {
            if let id = file.children[i]["RECURRENCE-ID"].flatMap({ Moment($0) }) { file.children[i]["RECURRENCE-ID"] = shift(id).property("RECURRENCE-ID") }
        }
    }
    /// Changes only one of them.
    public mutating func change(_ one: Occurrence, _ body: (inout Component) -> Void) {
        let at = one.id.date(zones)
        if let i = file.children.firstIndex(where: { $0.name == kind.rawValue && $0["RECURRENCE-ID"].flatMap { Moment($0) }?.date(zones) == at }) {
            body(&file.children[i])
            Self.stamp(&file.children[i])
            return
        }
        guard repeats else { return changeAll(body) }
        var new = main, start = one.id
        let length = length(main, one.id.isDay ? start : self.start(main) ?? start)
        new.properties.removeAll { ["RRULE", "RDATE", "EXDATE"].contains($0.name) }
        start.isDay = one.isDay
        new["RECURRENCE-ID"] = one.id.property("RECURRENCE-ID")
        new.place(start, length, zones)
        body(&new)
        Self.stamp(&new)
        file.children.append(new)
    }
    /// Takes one of them away. Returns false if nothing is left.
    public mutating func remove(_ one: Occurrence) -> Bool {
        let at = one.id.date(zones)
        file.children.removeAll { $0.name == kind.rawValue && $0["RECURRENCE-ID"].flatMap { Moment($0) }?.date(zones) == at }
        guard mainIndex != nil else { return file.children.contains { $0.name == kind.rawValue } }
        guard repeats else { return false }
        var new = main
        new.properties.append(one.id.property("EXDATE"))
        Self.stamp(&new)
        main = new
        return hasAny
    }
    private var hasAny: Bool { !changed.isEmpty || !occurrences(from: .distantPast, to: start(main).map { $0.date(zones).addingTimeInterval(3 * 366 * 86400) } ?? .distantFuture).isEmpty }
    /// Ends it before one of them. Returns false if nothing is left.
    public mutating func end(before one: Occurrence) -> Bool {
        let at = one.id.date(zones)
        guard mainIndex != nil, var rule, let first = start(main), first.date(zones) < at else { return false }
        rule.count = nil
        if one.id.isDay { rule.until = Moment(day: at.addingTimeInterval(-43200)) } else { rule.until = Moment(at.addingTimeInterval(-1), zone: TimeZone(secondsFromGMT: 0)!) }
        var new = main
        new["RRULE"] = Property("RRULE", rule.text)
        Self.stamp(&new)
        main = new
        file.children.removeAll { $0.name == kind.rawValue && ($0["RECURRENCE-ID"].flatMap { Moment($0) }?.date(zones)).map { $0 >= at } ?? false }
        return true
    }
    /// Parts it in two, so that one of them and all after it can be changed. Returns
    /// the second part, or nil if that is all there is.
    public mutating func split(at one: Occurrence) -> Entry? {
        let at = one.id.date(zones)
        guard mainIndex != nil, var rule, let first = start(main), first.date(zones) < at else { return nil }
        var rest = self
        if let count = rule.count {
            var before = 0
            rule.each(from: first) { m in if m.date(zones) < at { before += 1; return true }; return false }
            rule.count = max(1, count - before)
        }
        let uid = UUID().uuidString
        var new = main
        new["RRULE"] = Property("RRULE", rule.text)
        new.place(one.id, length(main, first), zones)
        let left = dates("EXDATE").filter { $0.date(zones) > at }.map { $0.property("EXDATE") }
        new.properties.removeAll { $0.name == "EXDATE" || $0.name == "RDATE" }
        new.properties += left
        rest.main = new
        rest.file.children.removeAll { $0.name == kind.rawValue && ($0["RECURRENCE-ID"].flatMap { Moment($0) }?.date(zones)).map { $0 < at } ?? false }
        for i in rest.file.children.indices where rest.file.children[i].name == kind.rawValue { rest.file.children[i]["UID"] = Property("UID", uid) }
        _ = end(before: one)
        return rest
    }
}

extension Component {
    /// Puts an event or a reminder at another time, with this length.
    public mutating func place(_ start: Moment, _ length: Span, _ zones: Zones = .none) {
        let hasDue = name == "VTODO" && self["DUE"] != nil && self["DTSTART"] == nil
        if hasDue { self["DUE"] = start.property("DUE"); return }
        self["DTSTART"] = start.property("DTSTART")
        self["DURATION"] = nil
        let name = name == "VTODO" ? "DUE" : "DTEND"
        let date = length.after(start.date(zones))
        if start.isDay { self[name] = Moment(day: date).property(name); return }
        // In the zone of the beginning, if it is one that is known.
        let zone: TimeZone = switch start.zone { case .utc: TimeZone(secondsFromGMT: 0)!; case .named(let n): TimeZone(identifier: n) ?? .current; case .floating: .current }
        var end = Moment(date, zone: zone)
        if start.zone == .floating { end.zone = .floating }
        self[name] = end.property(name)
    }

    /// When to tell about it: before its beginning, or at a time of its own.
    public enum Alert: Equatable, Hashable, Sendable { case before(Span), beforeEnd(Span), at(Date) }
    public var alerts: [Alert] {
        get {
            children.filter { $0.name == "VALARM" && $0.text("ACTION").uppercased() != "NONE" }.compactMap { alarm in
                guard let trigger = alarm["TRIGGER"] else { return nil }
                if let span = Span(trigger.value) { return trigger.parameter("RELATED")?.uppercased() == "END" ? .beforeEnd(span) : .before(span) }
                return Moment(trigger).map { .at($0.date()) }
            }
        }
        set {
            guard newValue != alerts else { return }
            children.removeAll { $0.name == "VALARM" }
            for alert in newValue {
                let trigger = switch alert {
                case .before(let span): Property("TRIGGER", span.text)
                case .beforeEnd(let span): Property("TRIGGER", span.text, [("RELATED", ["END"])])
                case .at(let date): Property("TRIGGER", Moment(date, zone: TimeZone(secondsFromGMT: 0)!).value, [("VALUE", ["DATE-TIME"])])
                }
                children.append(Component("VALARM", [Property("ACTION", "DISPLAY"), Property("DESCRIPTION", "Reminder"), trigger]))
            }
        }
    }

    // MARK: Reminders

    public var isDone: Bool {
        get { text("STATUS").uppercased() == "COMPLETED" || self["COMPLETED"] != nil }
        set {
            self["STATUS"] = Property("STATUS", newValue ? "COMPLETED" : "NEEDS-ACTION")
            self["COMPLETED"] = newValue ? Moment(Date(), zone: TimeZone(secondsFromGMT: 0)!).property("COMPLETED") : nil
            self["PERCENT-COMPLETE"] = newValue ? Property("PERCENT-COMPLETE", "100") : nil
        }
    }
    public var due: Moment? { (self["DUE"] ?? self["DTSTART"]).flatMap { Moment($0) } }
    /// 0 for none, 1 for low to 3 for high. Files count from 1, the highest, to 9.
    public var importance: Int {
        get { switch Int(text("PRIORITY")) ?? 0 { case 1...4: 3; case 5: 2; case 6...9: 1; default: 0 } }
        set { if newValue != importance { self["PRIORITY"] = newValue == 0 ? nil : Property("PRIORITY", ["9", "5", "1"][min(newValue, 3) - 1]) } }
    }
}

extension Entry {
    /// Ticks a reminder off. One that repeats goes on to its next time instead,
    /// and only ends after the last.
    public mutating func finish(now: Date = Date()) {
        guard kind == .task, let due = main.due, let rule, !main.isDone else { return changeAll { $0.isDone = true } }
        var next: Moment?, count = 0
        rule.each(from: due) { m in count += 1; if count > 1, m.date(zones) > max(now, due.date(zones)) { next = m; return false }; return count < 20000 }
        guard let next else { return changeAll { $0.isDone = true } }
        var left = rule
        left.count = rule.count.map { max(1, $0 - count + 1) }
        changeAll { one in
            if one["DUE"] != nil { one["DUE"] = next.property("DUE"); if one["DTSTART"] != nil { one["DTSTART"] = next.property("DTSTART") } } else { one["DTSTART"] = next.property("DTSTART") }
            one["RRULE"] = Property("RRULE", left.text)
        }
    }
}
