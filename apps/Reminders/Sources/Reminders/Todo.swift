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
            case .tag(let tag): !t.isDone && t.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
            case .tags: !t.isDone && !t.tags.isEmpty
            case .smart(let id): !t.isDone && (ListsData.now.smart.first { $0.id == id }?.matches(t) ?? false)
            }
        }.count
    }
    /// The tags of all that are not done, in order.
    var tags: [String] { all.filter { !$0.isDone }.flatMap(\.tags).uniqued.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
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
        var entry = entry
        sort(&entry, in: book)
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
                    var changed = false
                    if let parent = one.parent, !moved.contains(parent) { entry.changeAll { $0.belongs(to: nil) }; changed = true }
                    // Sections are those of a list; in a list of groceries it goes to the section of its kind.
                    if one.section != nil { entry.changeAll { $0.setSection(nil) }; changed = true }
                    if ListsData.look(book).isGroceries { let before = entry.main.section; sort(&entry, in: book); changed = changed || entry.main.section != before }
                    if changed { Books.shared.save(entry, as: one.item, in: one.book) }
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
    /// In a list of groceries, what is added goes to the section of its kind, which is made if there is none.
    func sort(_ entry: inout Entry, in book: String) {
        // What is known goes to its aisle, wherever it was written; what is not stays where it was written.
        guard ListsData.look(book).isGroceries, let aisle = Groceries.aisle(of: entry.main.text("SUMMARY")) else { return }
        let id = section(named: aisle.title, in: book)
        entry.changeAll { $0.setSection(id) }
    }
    func section(named name: String, in book: String) -> String {
        if let s = ListsData.look(book).sections.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return s.id }
        let s = Section(name: name)
        ListsData.change(book) { $0.sections.append(s) }
        return s.id
    }
    /// Puts what a list has into the sections of their kinds, as when it becomes a list of groceries.
    func sortGroceries(_ book: String) {
        let some = all.filter { $0.book == book && !$0.isDone && $0.section == nil && $0.parent == nil }
        let found = some.compactMap { t in Groceries.aisle(of: t.title).map { (t, $0) } }
        guard !found.isEmpty else { return }
        let ids = Dictionary(Set(found.map(\.1)).map { ($0, section(named: $0.title, in: book)) }, uniquingKeysWith: { a, _ in a })
        Books.shared.step(tr("Sort Groceries", context: "undo")) {
            for aisle in Set(found.map(\.1)) { change(found.filter { $0.1 == aisle }.map(\.0), "") { _, c in c.setSection(ids[aisle]) } }
        }
    }
    func set(section: String?, of tasks: [Task]) {
        // Parts go along with their whole.
        change(whole(tasks), tr("Move to Section", context: "undo")) { _, c in c.setSection(section) }
    }
    func set(tags: [String], of tasks: [Task]) { change(tasks, tr("Change Tags", context: "undo")) { _, c in c.setTags(tags) } }
    func addTag(_ tag: String, to tasks: [Task]) { change(tasks, tr("Add Tag", context: "undo")) { one, c in c.setTags(one.tags + [tag]) } }
    func renameTag(_ old: String, to new: String?) {
        let some = all.filter { $0.tags.contains { $0.caseInsensitiveCompare(old) == .orderedSame } }
        change(some, new == nil ? tr("Delete Tag", context: "undo") : tr("Rename Tag", context: "undo")) { one, c in
            c.setTags(one.tags.compactMap { $0.caseInsensitiveCompare(old) == .orderedSame ? new : $0 })
        }
    }

    // MARK: Templates

    /// What a list holds, to make others like it.
    func template(of book: String, name: String) -> Template {
        let info = Books.shared[book]?.info, look = ListsData.look(book)
        var t = Template(name: name)
        (t.color, t.symbol, t.isGroceries, t.sections) = (info?.color ?? "#3B82F6", look.symbol, look.isGroceries, look.sections.map(\.name))
        let mine = all.filter { $0.book == book && !$0.isDone }, names = Dictionary(look.sections.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        func item(_ task: Task) -> Template.Item {
            var i = Template.Item(title: task.title)
            (i.notes, i.importance, i.isFlagged, i.page, i.tags) = (task.notes, task.importance, task.isFlagged, task.entry.main["URL"]?.value ?? "", task.tags)
            i.section = task.section.flatMap { names[$0] }
            i.parts = mine.filter { $0.parent == task.uid }.sorted(by: Task.inOrder).map(item)
            return i
        }
        let uids = Set(mine.map(\.uid))
        t.items = mine.filter { $0.parent == nil || !uids.contains($0.parent!) }.sorted(by: Task.inOrder).map(item)
        return t
    }
    /// Fills a new list from a template.
    func fill(_ book: String, from t: Template) {
        let ids = Dictionary(t.sections.map { name in (name, Section(name: name)) }, uniquingKeysWith: { a, _ in a })
        ListsData.change(book) { look in
            (look.symbol, look.isGroceries) = (t.symbol, t.isGroceries)
            look.sections = t.sections.compactMap { ids[$0] }
        }
        var order = 0
        Books.shared.step(tr("New List from Template", context: "undo")) {
            Books.shared.together {
                func add(_ item: Template.Item, parent: String?) {
                    var entry = Entry(new: .task)
                    order += 1000
                    entry.changeAll { c in
                        c["STATUS"] = Property("STATUS", "NEEDS-ACTION")
                        c.setText("SUMMARY", item.title)
                        if !item.notes.isEmpty { c.setText("DESCRIPTION", item.notes) }
                        if !item.page.isEmpty { c["URL"] = Property("URL", item.page) }
                        (c.importance, c.isFlagged) = (item.importance, item.isFlagged)
                        c.setTags(item.tags)
                        c.setSection(item.section.flatMap { ids[$0]?.id })
                        c["X-APPLE-SORT-ORDER"] = Property("X-APPLE-SORT-ORDER", String(order))
                        c.belongs(to: parent)
                    }
                    _ = Books.shared.save(entry, in: book)
                    for part in item.parts { add(part, parent: entry.uid) }
                }
                for item in t.items { add(item, parent: nil) }
            }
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
    var id: String {
        switch self { case .list(let id): id; case .tag(let t): "#" + t; case .smart(let id): "smart:" + id; default: title }
    }
    var symbol: Symbol {
        switch self {
        case .today: .sun; case .scheduled: .calendar; case .all: .tray; case .flagged: .flag; case .done: .check
        case .list(let id): ListSymbols.symbol(ListsData.look(id).symbol)
        case .tag, .tags: .hashtag
        case .smart(let id): (ListsData.now.smart.first { $0.id == id }?.symbol).map { ListSymbols.symbol($0) } ?? .smartList
        }
    }
    var tint: Color {
        switch self {
        case .today: Color(hex: 0x3B82F6); case .scheduled: Color(hex: 0xEF4444); case .all: Color(hex: 0x64748B); case .flagged: Color(hex: 0xF97316); case .done: Color(hex: 0x10B981)
        case .list(let id): Todo.shared.tint(id)
        case .tag, .tags: Color(hex: 0x64748B)
        case .smart(let id): Color(ListsData.now.smart.first { $0.id == id }?.color ?? "#3B82F6") ?? Color(hex: 0x3B82F6)
        }
    }
}
