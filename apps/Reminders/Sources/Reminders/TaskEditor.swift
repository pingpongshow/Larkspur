import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The panel beside a reminder with all that can be said about it. What was
/// changed holds once it closes, unless Escape closes it.
final class TaskEditor {
    /// What can be changed here.
    private struct Details: Equatable {
        var title: String, notes: String, page: String, due: Date?, isDay: Bool, rule: Repeat?, early: [Component.Alert], importance: Int, isFlagged: Bool, book: String
        var tags: [String], section: String?
        init(_ t: Task) {
            (tags, section) = (t.tags, t.section)
            (title, notes, page) = (t.title, t.notes, t.entry.main["URL"]?.value ?? "")
            (due, isDay, rule, importance, isFlagged, book) = (t.due, t.isDay, t.entry.rule, t.importance, t.isFlagged, t.book)
            // At its own time it is always told.
            let own = Component.Alert.choices(isDay: t.isDay)[0]
            early = t.entry.main.alerts.filter { $0 != own }
        }
    }
    private let task: Task, old: Details
    private unowned let controller: RemindersWindow
    private var now: Details, wasDeleted = false
    private(set) var popover: Popover!
    private let title: TextField, page: TextField, notes: (view: ScrollView, text: TextView), card = Card([]), more = Card([])
    private let hasDay: Switch, hasTime: Switch, flag: Switch, day: DateField, time: TimeField, importance: PopUpButton, list: PopUpButton
    private let tags: TextField, section: PopUpButton
    private let repeats: RepeatEditor, early: AlertEditor
    private var fixed: (day: Row, time: Row)!

    init(_ task: Task, beside view: View, at rect: Rect, _ controller: RemindersWindow) {
        let start = Details(task)
        (self.task, self.controller, old, now) = (task, controller, start, start)
        title = TextField(start.title, placeholder: tr("Reminder"), font: Font(size: 17, weight: 600), isPlain: true)
        notes = TextView.scrolling(start.notes)
        page = TextField(start.page, placeholder: tr("Address of a page"))
        let calendar = Task.calendar, parts = start.due.map { calendar.dateComponents([.hour, .minute], from: $0) }
        (hasDay, hasTime, flag) = (Switch(isOn: start.due != nil), Switch(isOn: start.due != nil && !start.isDay), Switch(isOn: start.isFlagged))
        day = DateField(start.due ?? Date())
        time = TimeField(start.due == nil || start.isDay ? min(23, calendar.component(.hour, from: Date()) + 1) * 60 : parts!.hour! * 60 + parts!.minute!)
        importance = PopUpButton([tr("None", context: "priority"), tr("Low", context: "priority"), tr("Medium", context: "priority"), tr("High", context: "priority")], selected: start.importance)
        let books = Todo.shared.lists.filter { !Todo.shared.isFixed($0.id) }
        list = PopUpButton(books.map(\.info.name), selected: books.firstIndex { $0.id == start.book } ?? 0)
        repeats = RepeatEditor(start.rule, start: task.entry.main.due ?? Moment(day: Date()))
        tags = TextField(start.tags.map { "#" + $0 }.joined(separator: " "), placeholder: tr("Add Tags"))
        let sections = ListsData.look(start.book).sections
        section = PopUpButton([tr("None", context: "section")] + sections.map(\.name), selected: start.section.flatMap { s in sections.firstIndex { $0.id == s } }.map { $0 + 1 } ?? 0)
        (tags.accessibilityLabel, section.accessibilityLabel) = (tr("Tags"), tr("Section", context: "of a list"))
        early = AlertEditor(start.early, isDay: start.isDay, titles: [tr("Early reminder"), tr("Another")], isEarly: true)

        (title.accessibilityLabel, notes.text.accessibilityLabel) = (tr("Title"), tr("Notes"))
        (hasDay.accessibilityLabel, hasTime.accessibilityLabel, day.accessibilityLabel, time.accessibilityLabel) = (tr("On a day"), tr("At a time"), tr("Day"), tr("Time", context: "of day"))
        (notes.text.tabMovesOn, notes.text.placeholder, notes.text.textInset) = (true, tr("Notes"), Size(6, 6))
        fixed = (Row(tr("Day"), day, hasDay), Row(tr("Time", context: "of day"), time, hasTime))
        var tint: () -> Color = { Todo.shared.tint(start.book) }
        let dot = ColorDot { tint() }
        tint = { [unowned self] in Todo.shared.tint(now.book) }

        title.onChange = { [unowned self] in self.now.title = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        notes.text.onChange = { [unowned self] in self.now.notes = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        page.onChange = { [unowned self] in self.now.page = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        hasDay.onChange = { [unowned self] on in
            if !on { self.hasTime.isOn = false }
            self.dueChanged()
        }
        // A time needs a day, which is today at first.
        hasTime.onChange = { [unowned self] on in if on { self.hasDay.isOn = true }; self.dueChanged() }
        day.onChange = { [unowned self] _ in self.dueChanged() }
        time.onChange = { [unowned self] _ in self.dueChanged() }
        flag.onChange = { [unowned self] in self.now.isFlagged = $0 }
        importance.onChange = { [unowned self] in self.now.importance = $0 }
        list.onChange = { [unowned self] i in
            self.now.book = books[i].id; dot.setNeedsDisplay()
            // Sections are those of a list: in another, it has none at first.
            self.section.isEnabled = self.now.book == start.book
            self.now.section = self.now.book == start.book ? self.section.selected > 0 ? sections[self.section.selected - 1].id : nil : nil
        }
        tags.onChange = { [unowned self] text in self.now.tags = text.split(whereSeparator: { $0 == " " || $0 == "," }).map { Hashtags.clean(String($0)) }.filter { !$0.isEmpty }.uniqued }
        section.onChange = { [unowned self] i in self.now.section = i > 0 ? sections[i - 1].id : nil }
        repeats.onChange = { [unowned self] in self.now.rule = self.repeats.rule }
        repeats.onRows = { [unowned self] in self.showRows() }
        early.onChange = { [unowned self] in self.now.early = self.early.alerts }
        early.onRows = { [unowned self] in self.now.early = self.early.alerts; self.showRows() }
        for field in [title, page, tags] { field.onSubmit = { [unowned self] _ in self.popover.close(); return true } }

        let done = Button(tr("Done"), style: .prominent) { [unowned self] in popover.close() }
        done.isDefault = true
        let delete = Button(tr("Delete")) { [unowned self] in self.wasDeleted = true; popover.close() }
        more.show([Row(tr("Tags"), share: 0.7, tags), Row(tr("Flag"), flag), Row(tr("Priority"), importance), Row(tr("List"), dot, list)] + (sections.isEmpty ? [] : [Row(tr("Section", context: "of a list"), section)]) + [Row(tr("Page"), share: 0.7, page)])
        let head = Stack(.vertical, insets: Insets(top: 2, left: 4, bottom: 0, right: 4), alignment: .fill, [title])
        let stack = Stack(.vertical, spacing: 10, insets: Insets(top: 12, left: 14, bottom: 14, right: 14), alignment: .fill, [head, Boxed(notes.view), card, more, Stack(.horizontal, [delete, Spacer(), done])])
        card.show(rows)
        popover = Popover(stack, width: 372, beside: rect, of: view)
        popover.onClose = { [unowned self] in let me = self; me.finish() }
        popover.start(in: title)
    }
    private var rows: [View] {
        (day.isHidden, time.isHidden) = (now.due == nil, now.due == nil || now.isDay)
        return [fixed.day, fixed.time] + (now.due == nil ? [] : repeats.rows + early.rows)
    }
    private func showRows() {
        card.show(rows)
        popover?.fit()
    }
    private func dueChanged() {
        let calendar = Task.calendar, start = calendar.startOfDay(for: day.date)
        if hasDay.isOn {
            now.due = hasTime.isOn ? calendar.date(bySettingHour: time.minutes / 60, minute: time.minutes % 60, second: 0, of: start) ?? start : start
            now.isDay = !hasTime.isOn
            repeats.start = moment
            now.rule = repeats.rule
            if early.isDay != now.isDay { early.isDay = now.isDay }
            now.early = early.alerts
        } else { (now.due, now.isDay) = (nil, false) }
        showRows()
    }
    private var moment: Moment { now.isDay ? Moment(day: now.due!) : Moment(now.due!, zone: task.entry.main.due.flatMap { if case .named(let n) = $0.zone { TimeZone(identifier: n) } else { nil } } ?? .current) }

    private func finish() {
        controller.editorClosed()
        let wasCancelled = popover.wasCancelled
        defer { popover = nil }
        if wasDeleted { return Todo.shared.delete([task]) }
        guard !wasCancelled, now != old else { return }
        let (now, old) = (now, old), moment = now.due != nil ? moment : nil
        Books.shared.step(tr("Change Reminder", context: "undo")) {
            Todo.shared.change([task], "") { _, c in
                let (title, typed) = Hashtags.take(now.title)
                if now.title != old.title, !title.isEmpty { c.setText("SUMMARY", title) }
                if !typed.isEmpty { c.setTags(now.tags + typed) }
                if now.notes != old.notes { c.setText("DESCRIPTION", now.notes) }
                if now.page != old.page { c["URL"] = now.page.isEmpty ? nil : Property("URL", now.page) }
                if now.isFlagged != old.isFlagged { c.isFlagged = now.isFlagged }
                if now.tags != old.tags { c.setTags(now.tags) }
                if now.section != old.section { c.setSection(now.section) }
                c.importance = now.importance
                guard let moment else { if old.due != nil { c.clearDue() }; return }
                if now.due != old.due || now.isDay != old.isDay { c.setDue(moment) }
                if now.rule != old.rule {
                    c["RRULE"] = now.rule.map { Property("RRULE", $0.text) }
                    if now.rule != nil { c["DTSTART"] = moment.property("DTSTART") }
                }
                if now.early != old.early || now.isDay != old.isDay { c.alerts = now.early.isEmpty ? [] : [Component.Alert.choices(isDay: now.isDay)[0]] + now.early }
            }
            if now.book != old.book { Todo.shared.move([task], to: now.book) }
        }
    }
}
