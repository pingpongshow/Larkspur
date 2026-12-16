import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The panel beside an event in which it is changed. What was typed holds once
/// it closes, unless Escape closes it.
final class EventEditor {
    private let shown: Shown, old: Details, isNew: Bool
    private unowned let controller: CalendarWindow
    private var now: Details
    private(set) var popover: Popover!
    private let title: TextField, place: TextField, page: TextField, notes: (view: ScrollView, text: TextView), card = Card([])
    private let allDay: Switch, from: DateField, fromTime: TimeField, to: DateField, toTime: TimeField, calendar: PopUpButton
    private let repeats: RepeatEditor, alerts: AlertEditor
    private var wasDeleted = false
    private var fixedRows: (all: Row, from: Row, to: Row, calendar: Row, page: Row)!
    private static let width = 372.0

    init(_ shown: Shown, isNew: Bool, beside view: View, _ controller: CalendarWindow) {
        let entry = Books.shared[shown.book]?.items[shown.item]?.entry, start = Details(shown, entry)
        (self.shown, self.isNew, self.controller, old, now) = (shown, isNew, controller, start, start)
        title = TextField(start.title, placeholder: tr("New Event"), font: Font(size: 17, weight: 600), isPlain: true)
        place = TextField(start.place, placeholder: tr("Add a place"), isPlain: true)
        page = TextField(start.page, placeholder: tr("Address of a page"))
        notes = TextView.scrolling(start.notes)
        allDay = Switch(isOn: start.isDay)
        let last = start.isDay ? Days.date(Days.index(start.end) - 1) : start.end
        (from, to) = (DateField(start.start), DateField(last))
        (fromTime, toTime) = (TimeField(start.isDay ? 540 : Days.minute(start.start)), TimeField(start.isDay ? 600 : Days.minute(start.end)))
        let books = Books.shared.books(.events).filter { !Agenda.shared.isFixed($0.id) }
        calendar = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == start.book } ?? 0)
        repeats = RepeatEditor(start.rule, start: start.moment(shown.occurrence.content, entry?.zones ?? .none))
        alerts = AlertEditor(start.alerts, isDay: start.isDay)

        (title.accessibilityLabel, place.accessibilityLabel, notes.text.accessibilityLabel) = (tr("Title"), tr("Place"), tr("Notes"))
        (from.accessibilityLabel, fromTime.accessibilityLabel, to.accessibilityLabel, toTime.accessibilityLabel) = (tr("Start day"), tr("Start time"), tr("End day"), tr("End time"))
        (notes.text.tabMovesOn, notes.text.placeholder, notes.text.textInset) = (true, tr("Notes"), Size(6, 6))
        var tint: () -> Color = { Agenda.shared.tint(start.book) }
        fixedRows = (Row(tr("All day"), allDay), Row(tr("Starts"), from, fromTime), Row(tr("Ends"), to, toTime), Row(tr("Calendar"), ColorDot { tint() }, calendar), Row(tr("Page"), share: 0.7, page))
        tint = { [unowned self] in Agenda.shared.tint(now.book) }
        title.onChange = { [unowned self] in self.now.title = $0.trimmingCharacters(in: .whitespacesAndNewlines); self.changed() }
        place.onChange = { [unowned self] in self.now.place = $0.trimmingCharacters(in: .whitespacesAndNewlines); self.changed() }
        page.onChange = { [unowned self] in self.now.page = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        notes.text.onChange = { [unowned self] in self.now.notes = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        allDay.onChange = { [unowned self] on in
            self.now.isDay = on
            self.alerts.isDay = on
            self.timesChanged(byStart: false)
            self.showRows()
        }
        from.onChange = { [unowned self] _ in self.timesChanged(byStart: true) }
        fromTime.onChange = { [unowned self] _ in self.timesChanged(byStart: true) }
        to.onChange = { [unowned self] _ in self.timesChanged(byStart: false) }
        toTime.onChange = { [unowned self] _ in self.timesChanged(byStart: false) }
        calendar.onChange = { [unowned self] i in self.now.book = books[i].id; self.fixedRows.calendar.controls.first?.setNeedsDisplay(); self.changed() }
        repeats.onChange = { [unowned self] in self.now.rule = self.repeats.rule }
        repeats.onRows = { [unowned self] in self.showRows() }
        alerts.onChange = { [unowned self] in self.now.alerts = self.alerts.alerts }
        alerts.onRows = { [unowned self] in self.now.alerts = self.alerts.alerts; self.showRows() }
        for field in [title, place, page] { field.onSubmit = { [unowned self] _ in self.popover.close(); return true } }

        let head = Stack(.vertical, spacing: 2, insets: Insets(top: 2, left: 4, bottom: 0, right: 4), alignment: .fill, [title, place])
        let done = Button(tr("Done"), style: .prominent) { [unowned self] in popover.close() }
        done.isDefault = true
        let delete = Button(isNew ? tr("Discard") : tr("Delete")) { [unowned self] in self.wasDeleted = true; popover.close() }
        let box = Boxed(notes.view)
        let parts: [View] = [head, card, box] + Self.guests(shown.occurrence.content) + [Stack(.horizontal, [delete, Spacer(), done])]
        let stack = Stack(.vertical, spacing: 10, insets: Insets(top: 12, left: 14, bottom: 14, right: 14), alignment: .fill, parts)
        card.show(rows)
        popover = Popover(stack, width: Self.width, beside: view.start, of: view)
        popover.onClose = { [unowned self] in let me = self; me.finish() }
        popover.start(in: title)
    }
    private var rows: [View] {
        for view in [fromTime, toTime] as [View] { view.isHidden = now.isDay }
        return [fixedRows.all, fixedRows.from, fixedRows.to] + repeats.rows + [fixedRows.calendar] + alerts.rows + [fixedRows.page]
    }
    private func showRows() {
        card.show(rows)
        popover?.fit()
    }
    /// Those who are invited, and what they say.
    private static func guests(_ c: Component) -> [View] {
        let all = c.all("ATTENDEE")
        guard !all.isEmpty else { return [] }
        let names = all.prefix(8).map { p -> String in
            let name = p.parameter("CN") ?? p.value.replacingOccurrences(of: "mailto:", with: "", options: .caseInsensitive)
            return switch p.parameter("PARTSTAT")?.uppercased() { case "ACCEPTED": tr("\(name) (accepted)"); case "DECLINED": tr("\(name) (declined)"); case "TENTATIVE": tr("\(name) (maybe)"); default: tr("\(name) (no answer yet)") }
        }
        let list = names.joined(separator: ", ")
        return [Note(all.count > 8 ? tr("Invited: \(list) and \(all.count - 8) more") : tr("Invited: \(list)"))]
    }

    // MARK: Times

    private func timesChanged(byStart: Bool) {
        let length = now.end.timeIntervalSince(now.start), days = Days.index(now.end) - Days.index(now.start)
        let (first, last) = (Days.index(from.date), Days.index(to.date))
        if now.isDay {
            now.start = Days.date(first)
            // Moved at its beginning, it stays as long as it is.
            let wasDay = old.isDay || self.days != nil
            now.end = Days.date(byStart && wasDay ? first + max(1, days) : max(first, last) + 1)
            self.days = true
            to.set(Days.date(Days.index(now.end) - 1))
        } else {
            now.start = Days.date(first, minute: fromTime.minutes)
            if byStart { now.end = now.start.addingTimeInterval(max(0, length)) } else {
                now.end = Days.date(last, minute: toTime.minutes)
                // "Ends at 1 AM" after a start in the evening is on the next day.
                if now.end < now.start { now.end = last == first && toTime.minutes < fromTime.minutes && fromTime.minutes >= 720 && toTime.minutes < 720 ? Days.date(last + 1, minute: toTime.minutes) : now.start }
            }
            self.days = nil
            // While somebody types there, what is typed stays.
            if byStart || Days.index(now.end) != last { to.set(now.end) }
            if byStart { toTime.set(Days.minute(now.end)) }
        }
        repeats.start = now.moment(shown.occurrence.content)
        now.rule = repeats.rule
        changed()
    }
    private var days: Bool?

    /// A new event shows at once how it will be.
    private func changed() {
        guard isNew else { return }
        var content = shown.occurrence.content
        now.apply(to: &content, since: nil, .none)
        Agenda.shared.draft = Shown(now.book, shown.item, Entry.Occurrence(start: now.start, end: now.end, isDay: now.isDay, id: shown.occurrence.id, content: content), repeats: shown.repeats)
    }
    private func finish() {
        controller.editorClosed()
        let (wasDeleted, wasCancelled) = (wasDeleted, popover.wasCancelled)
        defer { popover = nil }
        if isNew {
            let isEmpty = now.title.isEmpty && now.place.isEmpty && now.notes.isEmpty
            Agenda.shared.draft = nil
            guard !wasDeleted, !wasCancelled, !isEmpty else { return controller.refresh() }
            if let new = Edits.add(now) { controller.select(new.key) }
            return
        }
        if wasDeleted { return Edits.delete(shown, on: controller.window) }
        if !wasCancelled { let controller = controller; Edits.change(shown, from: old, to: now, on: controller.window) { _ in controller.refresh() } }
    }
}

private extension View {
    /// Where its name is. Beside all of a wide one there would be no room.
    var start: Rect { let w = min(bounds.width, 240); return Rect(Theme.isRightToLeft ? bounds.width - w : 0, 0, w, bounds.height) }
}

/// An event that cannot be changed here, such as one of a subscription.
enum EventCard {
    static func show(_ shown: Shown, beside view: View, _ controller: CalendarWindow) {
        let c = shown.occurrence.content, width = 320.0
        let title = Label(shown.name, font: Font(size: 17, weight: 600), maxLines: 4)
        title.isHeading = true
        var parts: [View] = [title, Label(shown.when, font: Font(size: 13), maxLines: 3)]
        if !shown.place.isEmpty { parts.append(Label(shown.place, font: Font(size: 13), isSecondary: true, maxLines: 4)) }
        if let entry = Books.shared[shown.book]?.items[shown.item]?.entry, let rule = entry.rule { parts.append(Label(rule.words(from: shown.occurrence.id), font: Font(size: 12), isSecondary: true, maxLines: 3)) }
        let notes = c.text("DESCRIPTION")
        if !notes.isEmpty { parts += [Rule(), Label(String(notes.prefix(1500)), font: Font(size: 12), maxLines: 14)] }
        let from = shown.book == Agenda.birthdays ? tr("From your contacts") : Books.shared[shown.book].map { tr("In “\($0.info.name)”, which can’t be changed here") } ?? ""
        parts += [Rule(), Label(from, font: Font(size: 11), isSecondary: true, maxLines: 2)]
        let popover = Popover(Stack(.vertical, spacing: 6, insets: Insets(16), alignment: .fill, parts), width: width, beside: view.start, of: view)
        popover.onClose = { controller.editorClosed() }
        popover.start()
        controller.card = popover
    }
}
