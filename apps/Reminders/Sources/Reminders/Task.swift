import Foundation
import LarkspurKit
import LarkspurBooks
import LarkspurSystem

/// Something to do: a file in one of the lists.
struct Task: Equatable {
    var book: String, item: String, entry: Entry
    var title: String, notes: String, isDone: Bool, isFlagged: Bool, importance: Int
    /// When it is due; a day without a time, or a moment.
    var due: Date?, isDay: Bool, finished: Date?
    /// Where it stands in its list, and the one it is a part of.
    var order: Double, uid: String, parent: String?
    var key: String { book + "/" + item }

    init(_ book: String, _ item: String, _ entry: Entry) {
        (self.book, self.item, self.entry) = (book, item, entry)
        let c = entry.main
        (title, notes, isDone, importance, uid) = (c.text("SUMMARY"), c.text("DESCRIPTION"), c.isDone, c.importance, entry.uid)
        isFlagged = c.text("X-LARKSPUR-FLAGGED") == "1"
        let moment = c.due
        (due, isDay) = (moment?.date(entry.zones), moment?.isDay ?? false)
        finished = c["COMPLETED"].flatMap { Moment($0) }?.date()
        let created = c["CREATED"].flatMap { Moment($0) }?.date() ?? Date(timeIntervalSinceReferenceDate: 0)
        // As other programs do: without a place of its own, the older one comes first.
        order = Double(c.text("X-APPLE-SORT-ORDER")) ?? created.timeIntervalSinceReferenceDate
        parent = c.all("RELATED-TO").first { ($0.parameter("RELTYPE") ?? "PARENT").uppercased() == "PARENT" }.map(\.value).flatMap { $0.isEmpty ? nil : $0 }
    }
    func isLate(_ now: Date = Date()) -> Bool {
        guard let due, !isDone else { return false }
        return isDay ? Self.calendar.startOfDay(for: due) < Self.calendar.startOfDay(for: now) : due < now
    }
    /// That of the region, once the app runs.
    static var region: () -> Calendar = { .current }
    static var calendar: Calendar { region() }
    static func inOrder(_ a: Task, _ b: Task) -> Bool { (a.order, a.uid) < (b.order, b.uid) }
    static func sooner(_ a: Task, _ b: Task) -> Bool {
        guard let x = a.due, let y = b.due else { return a.due != nil && b.due == nil || a.due == nil && b.due == nil && inOrder(a, b) }
        let (d, e) = (calendar.startOfDay(for: x), calendar.startOfDay(for: y))
        if d != e { return d < e }
        // Those for the whole day come before those with a time.
        if a.isDay != b.isDay { return a.isDay }
        return x == y ? inOrder(a, b) : x < y
    }
}

/// What can be looked at: what fits from all lists, or one list.
enum Place: Hashable, Codable {
    case today, scheduled, all, flagged, done, list(String)
    static let smart: [Place] = [.today, .scheduled, .all, .flagged, .done]
    var title: String {
        switch self { case .today: tr("Today"); case .scheduled: tr("Scheduled"); case .all: tr("All", context: "reminders"); case .flagged: tr("Flagged"); case .done: tr("Completed"); case .list(let id): Books.shared[id]?.info.name ?? "" }
    }
}

/// Some of them under a title.
struct Group: Equatable {
    var id: String, title: String?, tasks: [Task]
    /// What a new one here gets: a list, and a day.
    var book: String?, day: Date?
    /// How far in each one stands.
    var depth: [String: Int] = [:]
}

enum Arranging {
    /// Parts come after what they belong to, and those whose whole is not here stand for themselves.
    static func nested(_ tasks: [Task], by order: (Task, Task) -> Bool = Task.inOrder) -> (tasks: [Task], depth: [String: Int]) {
        let known = Set(tasks.map(\.uid))
        var parts: [String: [Task]] = [:], top: [Task] = []
        for one in tasks.sorted(by: order) { if let parent = one.parent, parent != one.uid, known.contains(parent) { parts[parent, default: []].append(one) } else { top.append(one) } }
        var out: [Task] = [], depth: [String: Int] = [:], seen = Set<String>()
        func add(_ one: Task, _ d: Int) {
            guard seen.insert(one.key).inserted else { return }
            out.append(one)
            if d > 0 { depth[one.key] = d }
            for part in parts[one.uid] ?? [] { add(part, min(d + 1, 4)) }
        }
        top.forEach { add($0, 0) }
        // Those in a circle belong to nobody.
        for one in tasks.sorted(by: order) { add(one, 0) }
        return (out, depth)
    }
    /// Numbers for `count` new ones between two others, or nil if there is no room.
    static func between(_ a: Double?, _ b: Double?, _ count: Int) -> [Double]? {
        guard let a else { return b.map { b in (0..<count).map { b - Double(count - $0) * 1000 } } ?? (0..<count).map { Double($0 + 1) * 1000 } }
        guard let b else { return (0..<count).map { a + Double($0 + 1) * 1000 } }
        let step = ((b - a) / Double(count + 1)).rounded(.down)
        return step >= 1 ? (0..<count).map { a + step * Double($0 + 1) } : nil
    }

    static func groups(_ place: Place, _ all: [Task], names: [(id: String, name: String)], showsDone: Bool, staying: Set<String> = [], most: Int = .max, now: Date = Date(), day: (Date) -> String = { DateWords.day($0) }) -> [Group] {
        let calendar = Task.calendar, today = calendar.startOfDay(for: now)
        func isOpen(_ t: Task) -> Bool { !t.isDone || staying.contains(t.key) }
        func group(_ id: String, _ title: String?, _ tasks: [Task], book: String? = nil, day: Date? = nil, by order: (Task, Task) -> Bool = Task.inOrder) -> Group {
            let (tasks, depth) = nested(tasks, by: order)
            return Group(id: id, title: title, tasks: tasks, book: book, day: day, depth: depth)
        }
        switch place {
        case .list(let id):
            let mine = all.filter { $0.book == id && (showsDone || isOpen($0)) }
            return [group(id, nil, mine, book: id)]
        case .today:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
            return [group("today", nil, all.filter { isOpen($0) && $0.due.map { $0 < tomorrow } ?? false }, day: today, by: Task.sooner)]
        case .flagged: return [group("flagged", nil, all.filter { $0.isFlagged && isOpen($0) })]
        case .all:
            return names.map { list in group(list.id, list.name, all.filter { $0.book == list.id && (showsDone || isOpen($0)) }, book: list.id) }
        case .scheduled:
            let due = all.filter { $0.due != nil && isOpen($0) }, late = due.filter { calendar.startOfDay(for: $0.due!) < today }
            let days = Dictionary(grouping: due.filter { calendar.startOfDay(for: $0.due!) >= today }) { calendar.startOfDay(for: $0.due!) }
            return (late.isEmpty ? [] : [group("late", tr("Overdue"), late, by: Task.sooner)]) + days.keys.sorted().map { group("\(Int($0.timeIntervalSince1970))", day($0), days[$0]!, day: $0, by: Task.sooner) }
        case .done:
            let done = all.filter(\.isDone).sorted { ($0.finished ?? .distantPast, $0.uid) > ($1.finished ?? .distantPast, $1.uid) }.prefix(most)
            var out: [Group] = []
            for one in done {
                let start = one.finished.map(calendar.startOfDay(for:))
                let id = start.map { "\(Int($0.timeIntervalSince1970))" } ?? "before"
                if out.last?.id == id { out[out.count - 1].tasks.append(one) } else { out.append(Group(id: id, title: start.map(day) ?? tr("Earlier"), tasks: [one])) }
            }
            return out
        }
    }
}
