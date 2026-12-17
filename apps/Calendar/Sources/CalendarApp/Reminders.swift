import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Reminders with a day, which Calendar shows among the events: ticked off,
/// moved, made and taken away here, and opened in Reminders.
enum ReminderEdits {
    static func entry(_ shown: Shown) -> Entry? { Books.shared[shown.book]?.items[shown.item]?.entry }

    static func toggle(_ shown: Shown) {
        guard var entry = entry(shown), !Agenda.shared.isFixed(shown.book) else { return }
        let isDone = !entry.main.isDone
        if isDone { entry.finish() } else { entry.changeAll { $0.isDone = false } }
        Books.shared.step(isDone ? tr("Complete", context: "undo") : tr("Not Completed", context: "undo")) { Books.shared.save(entry, as: shown.item, in: shown.book) }
    }
    /// To another day or time; one for a whole day stays so.
    static func move(_ shown: Shown, to start: Date) {
        guard var entry = entry(shown), let due = entry.main.due, !Agenda.shared.isFixed(shown.book) else { return }
        var moment = due.isDay ? Moment(day: start) : Moment(start, zone: .current)
        moment.isDay = due.isDay
        guard moment != due else { return }
        entry.changeAll { one in
            if one["DTSTART"] != nil, one["DUE"] != nil, let old = one.due, let begin = one["DTSTART"].flatMap({ Moment($0) }) {
                // What it begins with keeps its distance from when it is due.
                let gap = old.date().timeIntervalSince(begin.date())
                var first = due.isDay ? Moment(day: start.addingTimeInterval(-gap)) : Moment(start.addingTimeInterval(-gap), zone: .current)
                first.isDay = due.isDay
                one["DTSTART"] = first.property("DTSTART")
            } else if one["DUE"] == nil { one["DTSTART"] = moment.property("DTSTART") }
            if one["DUE"] != nil { one["DUE"] = moment.property("DUE") }
        }
        Books.shared.step(tr("Move Reminder", context: "undo")) { Books.shared.save(entry, as: shown.item, in: shown.book) }
    }
    static func delete(_ shown: Shown) {
        guard entry(shown) != nil, !Agenda.shared.isFixed(shown.book) else { return }
        Books.shared.step(tr("Delete Reminder", context: "undo")) { Books.shared.remove(shown.item, in: shown.book) }
    }
    static func rename(_ shown: Shown, _ title: String) {
        guard var entry = entry(shown), !Agenda.shared.isFixed(shown.book), title != entry.main.text("SUMMARY") else { return }
        entry.changeAll { $0.setText("SUMMARY", title) }
        Books.shared.step(tr("Rename Reminder", context: "undo")) { Books.shared.save(entry, as: shown.item, in: shown.book) }
    }
    /// Reminders opens with it chosen and its details open.
    static func reveal(_ shown: Shown) {
        let id = "org.larkspur.Reminders"
        Bus.session.call(id, "/" + id.replacingOccurrences(of: ".", with: "/"), FilesApp.standard, "ActivateAction",
                         [.string("show"), .array("v", [shown.book, shown.item].map { .variant(.string($0)) }), FilesApp.platform(nil)], timeout: 15)
    }
    /// The lists that can be written to, the one used last first.
    static var lists: [Book] {
        let all = Books.shared.books(.tasks).filter { !Agenda.shared.isFixed($0.id) }.sorted { ($0.info.order, $0.info.name) < ($1.info.order, $1.info.name) }
        guard let last = CalendarSettings.now.reminderList, let i = all.firstIndex(where: { $0.id == last }) else { return all }
        return [all[i]] + all.enumerated().filter { $0.offset != i }.map(\.element)
    }

    /// A new reminder for a day, at a time if one is given.
    static func create(on day: Int, minute: Int?, _ controller: CalendarWindow) {
        let books = lists
        guard !books.isEmpty else {
            Alert(tr("There is no list for new reminders."), message: tr("Make one in Reminders.")).show(on: controller.window)
            return
        }
        let title = TextField("", placeholder: tr("Title"))
        title.accessibilityLabel = tr("Title")
        let date = DateField(Days.date(day))
        date.accessibilityLabel = tr("Date")
        let start = minute ?? min(23, Days.minute(Date()) / 60 + 1) * 60
        let time = TimeField(start)
        time.accessibilityLabel = tr("Time", context: "of day")
        let hasTime = Switch(isOn: minute != nil) { on in time.isHidden = !on }
        hasTime.accessibilityLabel = tr("Time", context: "of day")
        time.isHidden = minute == nil
        let list = PopUpButton(books.map(\.info.name))
        list.accessibilityLabel = tr("List")
        let notes = TextField("", placeholder: tr("Notes"))
        notes.accessibilityLabel = tr("Notes")

        let size = Size(420, 290)
        let sheet = Window(title: tr("New Reminder"), size: size, minimumSize: size, kind: .sheet(on: controller.window))
        let save = { [unowned sheet] in
            let text = title.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let book = books[list.selected]
            var entry = Entry(new: .task), due: Moment
            if hasTime.isOn { due = Moment(Days.date(Days.index(date.date), minute: time.minutes), zone: .current) } else { due = Moment(day: date.date); due.isDay = true }
            entry.main.setText("SUMMARY", String(text.prefix(1000)))
            entry.main["DUE"] = due.property("DUE")
            let words = notes.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty { entry.main.setText("DESCRIPTION", words) }
            CalendarSettings.store.change { $0.reminderList = book.id }
            Books.shared.step(tr("Add Reminder", context: "undo")) { _ = Books.shared.save(entry, in: book.id) }
            sheet.close()
            controller.go(to: Days.index(due.date()))
        }
        let ok = Button(tr("Add"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (ok.isDefault, cancel.isCancel, ok.isEnabled) = (true, true, false)
        title.onChange = { text in ok.isEnabled = !text.allSatisfy(\.isWhitespace) }
        title.onSubmit = { _ in save(); return true }
        func row(_ label: String, _ views: View...) -> View {
            let name = Label(label, font: Font(size: 13))
            name.alignment = .trailing
            return Stack(.horizontal, spacing: 10, alignment: .center, [Sized(name, Size(80, 22))] + views + [Spacer()])
        }
        let dot = ListDot { books[list.selected].info.tint }
        list.onChange = { _ in dot.setNeedsDisplay() }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill, [
            row(tr("Title"), Sized(title, Size(280, 24))), row(tr("Date"), date), row(tr("Time", context: "of day"), hasTime, time), row(tr("List"), dot, list), row(tr("Notes"), Sized(notes, Size(280, 24))),
            Spacer(), Stack(.horizontal, spacing: 8, [Spacer(), cancel, ok]),
        ])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        Application.shared.loop.schedule(after: 0) { sheet.focus(title) }
    }

    /// Its details beside it, as in Reminders: the title can be changed here, the rest there.
    static func show(_ shown: Shown, beside view: View, _ controller: CalendarWindow) {
        let c = shown.occurrence.content, fixed = Agenda.shared.isFixed(shown.book), width = 300.0
        let title = TextField(c.text("SUMMARY"), placeholder: tr("New Reminder"))
        title.accessibilityLabel = tr("Title")
        title.isEnabled = !fixed
        let done = Checkbox(tr("Completed", context: "state"), state: shown.isDone ? .on : .off) { _ in ReminderEdits.toggle(shown) }
        done.isEnabled = !fixed
        var parts: [View] = [title, Label(shown.when, font: Font(size: 13), maxLines: 2)]
        if let entry = entry(shown), let rule = entry.rule, let due = entry.main.due { parts.append(Label(rule.words(from: due), font: Font(size: 12), isSecondary: true, maxLines: 3)) }
        let notes = c.text("DESCRIPTION")
        if !notes.isEmpty { parts.append(Label(String(notes.prefix(1500)), font: Font(size: 12), isSecondary: true, maxLines: 10)) }
        let list = Books.shared[shown.book]?.info.name ?? ""
        let dot = ListDot { Agenda.shared.tint(shown.book) }
        parts += [Stack(.horizontal, spacing: 6, alignment: .center, [dot, Label(list, font: Font(size: 12), isSecondary: true)]), done, Rule()]
        var popover: Popover?
        let open = Button(tr("Show in Reminders")) { popover?.close(); ReminderEdits.reveal(shown) }
        let delete = Button(tr("Delete")) { popover?.close(); ReminderEdits.delete(shown) }
        delete.isEnabled = !fixed
        parts.append(Stack(.horizontal, spacing: 8, [delete, Spacer(), open]))
        let made = Popover(Stack(.vertical, spacing: 8, insets: Insets(16), alignment: .fill, parts), width: width, beside: Rect(Theme.isRightToLeft ? view.bounds.width - min(view.bounds.width, 240) : 0, 0, min(view.bounds.width, 240), view.bounds.height), of: view)
        popover = made
        made.onClose = {
            let text = title.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !fixed, !text.isEmpty { ReminderEdits.rename(shown, String(text.prefix(1000))) }
            controller.editorClosed()
        }
        made.start()
        controller.card = made
    }
}

/// The colour of a list, as a small round dot.
final class ListDot: View {
    private let tint: () -> Color
    init(_ tint: @escaping () -> Color) { self.tint = tint; super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(12, 12) }
    override func draw(_ canvas: Canvas) { canvas.fill(Rect(1, 1, 10, 10), radius: 5, tint()) }
}

extension Canvas {
    /// The round box of a reminder, filled once it is done.
    func reminderCircle(in r: Rect, _ tint: Color, isDone: Bool, on back: Color? = nil) {
        if isDone {
            fill(r, radius: r.width / 2, tint)
            draw(.check, in: r, size: r.width - 3, weight: 2, back ?? Color(1, 1, 1))
        } else { stroke(r.insetBy(0.6), radius: r.width / 2 - 0.6, width: 1.3, tint) }
    }
}
