import Foundation

/// Something to tell the user at a moment.
public struct Due: Equatable, Sendable {
    public var at: Date, book: String, item: String, kind: Entry.Kind
    /// Which of its repetitions, and when that begins.
    public var id: Moment, start: Date, end: Date, isDay: Bool, title: String, place: String
    public init(at: Date, book: String = "", item: String = "", kind: Entry.Kind, _ o: Entry.Occurrence) {
        (self.at, self.book, self.item, self.kind, id, start, end, isDay) = (at, book, item, kind, o.id, o.start, o.end, o.isDay)
        (title, place) = (o.content.text("SUMMARY"), o.content.text("LOCATION"))
    }
    /// The same as long as it is about the same.
    public var key: String { "\(book)/\(item)/\(id.value)/\(Int(at.timeIntervalSince1970))" }

    /// All in the time from after `from` to `to`, the first one first. Reminders
    /// without a time are told at `morning`, an hour of their day.
    public static func find(_ books: [Book], after from: Date, to: Date, morning: Int = 9) -> [Due] {
        var out: [Due] = []
        for book in books where !book.info.isDeleted {
            for item in book.items.values {
                guard let entry = item.entry else { continue }
                out += find(entry, after: from, to: to, morning: morning).map { one in var one = one; (one.book, one.item) = (book.id, item.name); return one }
            }
        }
        return out.sorted { ($0.at, $0.key) < ($1.at, $1.key) }
    }
    static func find(_ entry: Entry, after from: Date, to: Date, morning: Int) -> [Due] {
        let all = [entry.main] + entry.changed
        if entry.kind == .task, entry.main.isDone { return [] }
        // Alerts may come long before what they are for, or after it.
        var early = 0.0, late = 0.0, hasAny = entry.kind == .task
        for alert in all.flatMap(\.alerts) {
            hasAny = true
            if case .before(let span) = alert { let s = Double(span.days * 86400 + span.seconds); early = max(early, -s); late = max(late, s) }
            if case .beforeEnd(let span) = alert { let s = Double(span.days * 86400 + span.seconds); early = max(early, -s); late = max(late, s) }
        }
        guard hasAny else { return [] }
        let calendar = Calendar.current
        var out: [Due] = []
        func add(_ date: Date, _ o: Entry.Occurrence) {
            guard date > from, date <= to else { return }
            out.append(Due(at: date, kind: entry.kind, o))
        }
        // An alert at a time of its own does not depend on when the rest is.
        for one in all {
            for case .at(let date) in one.alerts where date > from && date <= to {
                if let o = entry.occurrences(from: date.addingTimeInterval(-86400), to: .distantFuture, most: 1).first { add(date, o) }
                else { out.append(Due(at: date, kind: entry.kind, Entry.Occurrence(start: date, end: date, isDay: false, id: Moment(date), content: one))) }
            }
        }
        for o in entry.occurrences(from: from.addingTimeInterval(-late - 2 * 86400), to: to.addingTimeInterval(early + 86400)) where o.content.text("STATUS").uppercased() != "CANCELLED" {
            let alerts = o.content.alerts
            for alert in alerts {
                switch alert {
                case .before(let span): add(span.after(o.start), o)
                case .beforeEnd(let span): add(span.after(o.end), o)
                case .at: break
                }
            }
            if entry.kind == .task, alerts.isEmpty { add(o.isDay ? calendar.date(bySettingHour: morning, minute: 0, second: 0, of: o.start) ?? o.start : o.start, o) }
        }
        // Two alerts of one thing at the same time are one.
        return out.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
