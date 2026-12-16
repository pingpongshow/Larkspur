import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be changed about an event.
struct Details: Equatable {
    var title = "", place = "", page = "", notes = ""
    /// An event of whole days ends when the day after its last one begins.
    var isDay = false, start = Date(), end = Date()
    var rule: Repeat?, alerts: [Component.Alert] = [], book = ""

    init(_ shown: Shown, _ entry: Entry?) {
        let c = shown.occurrence.content
        (title, place, page, notes) = (c.text("SUMMARY"), c.text("LOCATION"), c["URL"]?.value ?? "", c.text("DESCRIPTION"))
        (isDay, start, end) = (shown.isDay, shown.occurrence.start, shown.occurrence.end)
        (rule, alerts, book) = (entry?.rule, c.alerts, shown.book)
    }
    /// Puts what differs from `old` into an event, and leaves everything else as it is.
    func apply(to c: inout Component, since old: Details?, _ zones: Zones) {
        if title != old?.title { c.setText("SUMMARY", title) }
        if place != old?.place {
            c.setText("LOCATION", place)
            // It says where the old one was.
            c["GEO"] = nil
            c["X-APPLE-STRUCTURED-LOCATION"] = nil
        }
        if notes != old?.notes { c.setText("DESCRIPTION", notes) }
        if page != old?.page { c["URL"] = page.isEmpty ? nil : Property("URL", page) }
        if alerts != old?.alerts { c.alerts = alerts }
        guard old == nil || isDay != old!.isDay || start != old!.start || end != old!.end else { return }
        let length = isDay ? Span(days: max(1, Days.index(end) - Days.index(start))) : Span(seconds: max(0, Int(end.timeIntervalSince(start))))
        c.place(moment(c, zones), length, zones)
    }
    /// The beginning, in the zone that the event has.
    func moment(_ c: Component? = nil, _ zones: Zones = .none) -> Moment {
        if isDay { return Moment(day: start) }
        guard let now = c?["DTSTART"].flatMap({ Moment($0) }), !now.isDay else { return Moment(start) }
        switch now.zone {
        case .utc: return Moment(start, zone: TimeZone(secondsFromGMT: 0)!)
        case .floating: var out = Moment(start); out.zone = .floating; return out
        case .named(let name):
            guard let zone = zones.zone(name) else { return Moment(start) }
            var out = Moment(start, zone: zone)
            out.zone = .named(name)
            return out
        }
    }
}

enum Edits {
    private static func entry(_ shown: Shown) -> Entry? { Books.shared[shown.book]?.items[shown.item]?.entry }

    static func add(_ details: Details) -> Shown? {
        var entry = Entry(new: .event)
        entry.changeAll { c in
            details.apply(to: &c, since: nil, .none)
            if let rule = details.rule { c["RRULE"] = Property("RRULE", rule.text) }
        }
        var name = ""
        Books.shared.step(tr("Add Event", context: "undo")) { name = Books.shared.save(entry, in: details.book) }
        return entry.occurrences(from: details.start.addingTimeInterval(-86400), to: .distantFuture, most: 1).first.map { Shown(details.book, name, $0, repeats: entry.repeats) }
    }

    /// Writes changes of an event, after asking for which of its times if it
    /// repeats. `done` runs in any case, with false if nothing was changed.
    static func change(_ shown: Shown, from old: Details, to new: Details, _ title: String = tr("Change Event", context: "undo"), on window: Window, _ done: @escaping (Bool) -> Void) {
        guard new != old, let entry = entry(shown) else { return done(false) }
        let isFirst = entry.occurrences(from: .distantPast, to: .distantFuture, most: 1).first?.id == shown.occurrence.id
        func finish(_ changed: Entry, _ rest: Entry? = nil) {
            Books.shared.step(title) {
                Books.shared.save(changed, as: shown.item, in: shown.book)
                if new.book != shown.book { Books.shared.move(shown.item, from: shown.book, to: new.book) }
                if let rest { Books.shared.save(rest, in: new.book) }
            }
            done(true)
        }
        func all() {
            var changed = entry
            func write(_ e: inout Entry) {
                let zones = e.zones
                e.changeAll { c in
                    new.apply(to: &c, since: old, zones)
                    if new.rule != old.rule { c["RRULE"] = new.rule.map { Property("RRULE", $0.text) } }
                }
            }
            guard entry.repeats, !isFirst, var rest = changed.split(at: shown.occurrence) else { write(&changed); return finish(changed) }
            write(&rest)
            finish(changed, rest)
        }
        func one() {
            var changed = entry
            changed.change(shown.occurrence) { new.apply(to: &$0, since: old, entry.zones) }
            finish(changed)
        }
        var other = new
        other.book = old.book
        // Another calendar, or another way to repeat, is for all of them.
        guard entry.repeats, other != old, new.rule == old.rule else { return all() }
        Alert(tr("Change only this event, or all that follow?"), message: tr("“\(shown.name)” repeats."))
            .button(tr("Only This Event")) { one() }
            .button(isFirst ? tr("All Events") : tr("This and All Future Events")) { all() }
            .button(tr("Cancel"), role: .cancel) { done(false) }.show(on: window)
    }

    static func delete(_ shown: Shown, on window: Window, _ title: String = tr("Delete Event", context: "undo")) {
        guard let entry = entry(shown), !Agenda.shared.isFixed(shown.book) else { return }
        func gone() { Books.shared.step(title) { Books.shared.remove(shown.item, in: shown.book) } }
        guard entry.repeats else {
            // Only one of many is here, as somebody was invited to that one.
            var rest = entry
            if entry.changed.count > 1, rest.remove(shown.occurrence) { Books.shared.step(title) { Books.shared.save(rest, as: shown.item, in: shown.book) } } else { gone() }
            return
        }
        let isFirst = entry.occurrences(from: .distantPast, to: .distantFuture, most: 1).first?.id == shown.occurrence.id
        Alert(tr("Delete only this event, or all that follow?"), message: tr("“\(shown.name)” repeats."))
            .button(tr("Delete Only This Event")) {
                var rest = entry
                if rest.remove(shown.occurrence) { Books.shared.step(title) { Books.shared.save(rest, as: shown.item, in: shown.book) } } else { gone() }
            }
            .button(isFirst ? tr("Delete All Events") : tr("Delete All Future Events"), role: .destructive) {
                var rest = entry
                if !isFirst, rest.end(before: shown.occurrence) { Books.shared.step(title) { Books.shared.save(rest, as: shown.item, in: shown.book) } } else { gone() }
            }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }

    /// The same once more as an event of its own, on another day if there is one.
    static func copy(_ shown: Shown, to day: Int? = nil) -> Details {
        var details = Details(shown, nil)
        if let day {
            let length = details.end.timeIntervalSince(details.start), count = shown.days.count
            details.start = shown.isDay ? Days.date(day) : Days.date(day, minute: Days.minute(details.start))
            details.end = shown.isDay ? Days.date(day + count) : details.start.addingTimeInterval(length)
        }
        return details
    }
}
