import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// All that is to be done, and what can be done with it.
final class Todo {
    static let shared = Todo()
    private(set) var all: [Task] = []
    private var known: [String: (item: Item, task: Task)] = [:]
    /// Ticked off a moment ago: they stay in sight for a little while.
    private(set) var staying: Set<String> = []
    var onStay: () -> Void = {}

    var lists: [Book] { Books.shared.books(.tasks) }
    func isFixed(_ book: String) -> Bool { Books.shared[book].map { $0.info.isReadOnly || $0.info.subscription != nil } ?? true }
    /// Where new ones go that are in no list yet.
    var listForNew: String? {
        let open = lists.filter { !isFixed($0.id) }
        return (open.first { $0.id == RemindersSettings.now.list } ?? open.first)?.id
    }
    func tint(_ book: String) -> Color { Books.shared[book]?.info.tint ?? Color(hex: 0xF59E0B) }
    subscript(_ key: String) -> Task? { known[key]?.task }

    func reload() {
        var new: [String: (item: Item, task: Task)] = [:]
        new.reserveCapacity(known.count)
        for book in lists {
            for (name, item) in book.items {
                let key = book.id + "/" + name
                if let old = known[key], old.item == item { new[key] = old; continue }
                guard let entry = item.entry, entry.kind == .task, entry.main.text("STATUS").uppercased() != "CANCELLED" else { continue }
                new[key] = (item, Task(book.id, name, entry))
            }
        }
        known = new
        all = new.values.map(\.task)
        staying.formIntersection(new.keys)
    }
    func count(_ place: Place) -> Int {
        let tomorrow = Task.calendar.date(byAdding: .day, value: 1, to: Task.calendar.startOfDay(for: Date()))!
        return all.lazy.filter { t in
            switch place {
            case .today: !t.isDone && t.due.map { $0 < tomorrow } ?? false
            case .scheduled: !t.isDone && t.due != nil
            case .all: !t.isDone
            case .flagged: !t.isDone && t.isFlagged
            case .done: t.isDone
            case .list(let id): !t.isDone && t.book == id
            }
        }.count
    }
    func search(_ words: String) -> [Task] {
        func simple(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
        let words = simple(words).split(separator: " ")
        return all.filter { t in let text = simple(t.title + " " + t.notes); return words.allSatisfy { text.contains($0) } }
    }
    /// With all their parts.
    func whole(_ tasks: [Task]) -> [Task] {
        var out = tasks, i = 0
        while i < out.count {
            let one = out[i]
            for part in all where part.parent == one.uid && part.book == one.book && !out.contains(where: { $0.key == part.key }) { out.append(part) }
            i += 1
        }
        return out
    }

    // MARK: Changing

    func change(_ tasks: [Task], _ title: String, _ body: (Task, inout Component) -> Void) {
        let tasks = tasks.filter { !isFixed($0.book) }
        guard !tasks.isEmpty else { return }
        Books.shared.step(title) {
            Books.shared.together {
                for one in tasks {
                    var entry = entry(one)
                    entry.changeAll { body(one, &$0) }
                    if entry.main != one.entry.main { Books.shared.save(entry, as: one.item, in: one.book) }
                }
            }
        }
    }
    /// As it is now, which may be newer than what was shown.
    private func entry(_ task: Task) -> Entry { Books.shared[task.book]?.items[task.item]?.entry ?? task.entry }

    func add(_ entry: Entry, to book: String) -> String {
        var name = ""
        Books.shared.step(tr("Add Reminder", context: "undo")) { name = Books.shared.save(entry, in: book) }
        return book + "/" + name
    }
    func toggle(_ tasks: [Task]) {
        let isDone = !tasks.allSatisfy(\.isDone), some = (isDone ? whole(tasks) : tasks).filter { !isFixed($0.book) && $0.isDone != isDone }
        guard !some.isEmpty else { return }
        for one in some {
            if isDone { stay(one.key) } else { staying.remove(one.key) }
        }
        Books.shared.step(isDone ? tr("Complete", context: "undo") : tr("Not Completed", context: "undo")) {
            Books.shared.together {
                for one in some {
                    var entry = entry(one)
                    if isDone { entry.finish() } else { entry.changeAll { $0.isDone = false } }
                    Books.shared.save(entry, as: one.item, in: one.book)
                }
            }
        }
    }
    private var leave: EventLoop.Timer?
    private func stay(_ key: String) {
        staying.insert(key)
        // All go together once nothing more is ticked off for a moment, so that the list does not move below the mouse.
        leave?.cancel()
        leave = Application.shared.loop.schedule(after: 1.6) { [unowned self] in staying = []; onStay() }
    }
    func delete(_ tasks: [Task]) {
        let tasks = whole(tasks).filter { !isFixed($0.book) }
        guard !tasks.isEmpty else { return }
        Books.shared.step(tasks.count == 1 ? tr("Delete Reminder", context: "undo") : tr("Delete \(tasks.count) Reminders", one: "Delete \(tasks.count) Reminder", count: tasks.count, context: "undo")) { Books.shared.together { for one in tasks { Books.shared.remove(one.item, in: one.book) } } }
    }
    func move(_ tasks: [Task], to book: String) {
        let tasks = whole(tasks).filter { !isFixed($0.book) && $0.book != book }
        guard !tasks.isEmpty, !isFixed(book) else { return }
        let moved = Set(tasks.map(\.uid))
        Books.shared.step(tr("Move to List", context: "undo")) {
            Books.shared.together {
                for one in tasks {
                    var entry = entry(one)
                    // What it was a part of stays behind.
                    if let parent = one.parent, !moved.contains(parent) { entry.changeAll { $0.belongs(to: nil) }; Books.shared.save(entry, as: one.item, in: one.book) }
                    Books.shared.move(one.item, from: one.book, to: book)
                }
            }
        }
    }
    /// Puts some behind another one of the list, or first. `list` is the list as it stands, without those that move.
    func place(_ tasks: [Task], after: Task?, in list: [Task], parent: String?) {
        let tasks = tasks.filter { !isFixed($0.book) }
        guard !tasks.isEmpty else { return }
        // Only those on the same step matter for the order.
        let known = Set(list.map(\.uid)), level = list.filter { $0.parent == parent || parent == nil && !known.contains($0.parent ?? "") }
        let i = after.flatMap { a in level.firstIndex { $0.key == a.key } ?? level.lastIndex { $0.uid == a.parent } }.map { $0 + 1 } ?? 0
        if let orders = Arranging.between(i > 0 ? level[i - 1].order : nil, i < level.count ? level[i].order : nil, tasks.count) {
            let new = Dictionary(uniqueKeysWithValues: zip(tasks.map(\.key), orders))
            return change(tasks, tr("Move Reminder", context: "undo")) { one, c in c["X-APPLE-SORT-ORDER"] = Property("X-APPLE-SORT-ORDER", String(Int(new[one.key]!))); c.belongs(to: parent) }
        }
        // No number is left between them, so all are counted anew.
        var all = level
        all.insert(contentsOf: tasks, at: i)
        let places = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.key, $0 + 1) }), moved = Set(tasks.map(\.key))
        change(all, tr("Move Reminder", context: "undo")) { one, c in
            c["X-APPLE-SORT-ORDER"] = Property("X-APPLE-SORT-ORDER", String(places[one.key]! * 1000))
            if moved.contains(one.key) { c.belongs(to: parent) }
        }
    }
    func set(parent: String?, of tasks: [Task]) { change(tasks, parent == nil ? tr("Outdent", context: "undo") : tr("Indent", context: "undo")) { $1.belongs(to: parent) } }
    func set(day: Date?, of tasks: [Task]) {
        change(tasks, tr("Change Date", context: "undo")) { one, c in
            guard let day else { c.clearDue(); return }
            // The time of day stays.
            if let old = one.due, !one.isDay { let t = Task.calendar.dateComponents([.hour, .minute], from: old); c.setDue(Moment(Task.calendar.date(bySettingHour: t.hour!, minute: t.minute!, second: 0, of: day) ?? day)) }
            else { c.setDue(Moment(day: day)) }
        }
    }
    func clearDone(in book: String, on window: Window) {
        let done = all.filter { $0.book == book && $0.isDone }
        guard !done.isEmpty else { return }
        Alert(done.count == 1 ? tr("Delete the completed reminder?") : tr("Delete \(done.count) completed reminders?", one: "Delete \(done.count) completed reminder?", count: done.count), message: tr("They are in “\(Books.shared[book]?.info.name ?? "")”."), style: .warning)
            .button(tr("Delete"), role: .destructive) { [unowned self] in delete(done) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
}

extension Component {
    mutating func belongs(to parent: String?) {
        properties.removeAll { $0.name == "RELATED-TO" && ($0.parameter("RELTYPE") ?? "PARENT").uppercased() == "PARENT" }
        if let parent { properties.append(Property("RELATED-TO", parent, [("RELTYPE", ["PARENT"])])) }
    }
    mutating func setDue(_ moment: Moment) {
        self["DUE"] = moment.property("DUE")
        // Some programs need a beginning for what repeats.
        if self["DTSTART"] != nil || self["RRULE"] != nil { self["DTSTART"] = moment.property("DTSTART") }
        self["DURATION"] = nil
    }
    mutating func clearDue() { for name in ["DUE", "DTSTART", "DURATION", "RRULE"] { self[name] = nil }; alerts = alerts.filter { if case .at = $0 { true } else { false } } }
    var isFlagged: Bool {
        get { text("X-LARKSPUR-FLAGGED") == "1" }
        set { self["X-LARKSPUR-FLAGGED"] = newValue ? Property("X-LARKSPUR-FLAGGED", "1") : nil }
    }
}

struct RemindersSettings: Codable, Equatable {
    var place = Place.today, list: String?, showsDone: Set<String> = [], showsSidebar = true
    static let store = SettingsStore<RemindersSettings>("reminders", initial: .init())
    static var now: RemindersSettings { store.settings }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        place = (try? c.decode(Place.self, forKey: .place)) ?? .today
        list = try? c.decode(String.self, forKey: .list)
        showsDone = (try? c.decode(Set<String>.self, forKey: .showsDone)) ?? []
        showsSidebar = (try? c.decode(Bool.self, forKey: .showsSidebar)) ?? true
    }
}
extension Place {
    /// Under which name it is kept whether it shows what is done.
    var id: String { if case .list(let id) = self { id } else { title } }
    var symbol: Symbol { switch self { case .today: .sun; case .scheduled: .calendar; case .all: .tray; case .flagged: .flag; case .done: .check; case .list: .list } }
    var tint: Color {
        switch self { case .today: Color(hex: 0x3B82F6); case .scheduled: Color(hex: 0xEF4444); case .all: Color(hex: 0x64748B); case .flagged: Color(hex: 0xF97316); case .done: Color(hex: 0x10B981); case .list(let id): Todo.shared.tint(id) }
    }
}
