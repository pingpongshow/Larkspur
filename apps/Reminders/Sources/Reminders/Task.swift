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
    var tags: [String], section: String?, created: Date
    var key: String { book + "/" + item }

    init(_ book: String, _ item: String, _ entry: Entry) {
        (self.book, self.item, self.entry) = (book, item, entry)
        let c = entry.main
        (title, notes, isDone, importance, uid) = (c.text("SUMMARY"), c.text("DESCRIPTION"), c.isDone, c.importance, entry.uid)
        isFlagged = c.text("X-LARKSPUR-FLAGGED") == "1"
        let moment = c.due
        (due, isDay) = (moment?.date(entry.zones), moment?.isDay ?? false)
        finished = c["COMPLETED"].flatMap { Moment($0) }?.date()
        created = c["CREATED"].flatMap { Moment($0) }?.date() ?? Date(timeIntervalSinceReferenceDate: 0)
        (tags, section) = (c.tags, c.section)
        // As other programs do: without a place of its own, the older one comes first.
        order = Double(c.text("X-APPLE-SORT-ORDER")) ?? created.timeIntervalSinceReferenceDate
        parent = c.all("RELATED-TO").first { ($0.parameter("RELTYPE") ?? "PARENT").uppercased() == "PARENT" }.map(\.value).flatMap { $0.isEmpty ? nil : $0 }
    }
    /// When in the day it is due: nil for the whole day.
    var daytime: SmartList.Daytime? {
        guard let due, !isDay else { return nil }
        let hour = Self.calendar.component(.hour, from: due)
        return hour < 12 ? .morning : hour < 17 ? .afternoon : .tonight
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

/// What can be looked at: what fits from all lists, one list, a tag, or a list of one's own that gathers.
enum Place: Hashable, Codable {
    case today, scheduled, all, flagged, done, list(String), tag(String), tags, smart(String)
    static let overviews: [Place] = [.today, .scheduled, .all, .flagged, .done]
    var title: String {
        switch self {
        case .today: tr("Today"); case .scheduled: tr("Scheduled"); case .all: tr("All", context: "reminders"); case .flagged: tr("Flagged"); case .done: tr("Completed")
        case .list(let id): Books.shared[id]?.info.name ?? ""
        case .tag(let t): "#" + t
        case .tags: tr("All Tags")
        case .smart(let id): ListsData.now.smart.first { $0.id == id }?.name ?? ""
        }
    }
    /// It gathers from several lists.
    var isGathering: Bool { if case .list = self { false } else { true } }
}

/// Some of them under a title.
struct Group: Equatable {
    var id: String, title: String?, tasks: [Task]
    /// What a new one here gets: a list, a day, an hour and a section.
    var book: String?, day: Date?
    /// How far in each one stands.
    var depth: [String: Int] = [:]
    var hour: Int? = nil, section: String? = nil
    /// A section of a list, which can be named again.
    var isSection = false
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

    /// How a list is sorted.
    static func order(_ look: ListLook) -> (Task, Task) -> Bool {
        let base: (Task, Task) -> Bool
        switch look.sort {
        case .manual: return Task.inOrder
        case .due: base = Task.sooner
        case .created: base = { ($0.created, $0.uid) < ($1.created, $1.uid) }
        case .priority: base = { a, b in a.importance != b.importance ? a.importance > b.importance : Task.inOrder(a, b) }
        case .title: base = { a, b in let c = a.title.localizedStandardCompare(b.title); return c == .orderedSame ? Task.inOrder(a, b) : c == .orderedAscending }
        }
        return look.isReversed ? { base($1, $0) } : base
    }

    static func groups(_ place: Place, _ all: [Task], names: [(id: String, name: String)], showsDone: Bool, staying: Set<String> = [], most: Int = .max, now: Date = Date(),
                       looks: [String: ListLook] = [:], smart: [SmartList] = [], day: (Date) -> String = { DateWords.day($0) }, month: (Date) -> String = { DateWords.text($0, "LLLL") }, year: (Date) -> String = { DateWords.text($0, "y") }) -> [Group] {
        let calendar = Task.calendar, today = calendar.startOfDay(for: now)
        func isOpen(_ t: Task) -> Bool { !t.isDone || staying.contains(t.key) }
        func group(_ id: String, _ title: String?, _ tasks: [Task], book: String? = nil, day: Date? = nil, by order: (Task, Task) -> Bool = Task.inOrder) -> Group {
            let (tasks, depth) = nested(tasks, by: order)
            return Group(id: id, title: title, tasks: tasks, book: book, day: day, depth: depth)
        }
        /// Under the name of each list, those that have some.
        func byList(_ fits: (Task) -> Bool) -> [Group] {
            names.map { list in group(list.id, list.name, all.filter { $0.book == list.id && fits($0) }, book: list.id) }.filter { !$0.tasks.isEmpty }
        }
        func days(_ n: Int, from d: Date = today) -> Date { calendar.date(byAdding: .day, value: n, to: d)! }
        switch place {
        case .list(let id):
            let look = looks[id] ?? ListLook(), order = order(look), mine = all.filter { $0.book == id && (showsDone || isOpen($0)) }
            guard !look.sections.isEmpty else { return [group(id, nil, mine, book: id, by: order)] }
            let known = Set(look.sections.map(\.id))
            // A part goes where its whole goes.
            let whole = Dictionary(mine.map { ($0.uid, $0) }, uniquingKeysWith: { a, _ in a })
            func section(of t: Task) -> String? { var t = t, seen = Set<String>(); while let p = t.parent, let up = whole[p], seen.insert(p).inserted { t = up }; return t.section.flatMap { known.contains($0) ? $0 : nil } }
            var out = [group(id, nil, mine.filter { section(of: $0) == nil }, book: id, by: order)]
            for s in look.sections {
                var g = group("section:" + s.id, s.name, mine.filter { section(of: $0) == s.id }, book: id, by: order)
                (g.section, g.isSection) = (s.id, true)
                out.append(g)
            }
            return out
        case .today:
            let tomorrow = days(1), open = all.filter { isOpen($0) && $0.due.map { $0 < tomorrow } ?? false }
            let timed = open.filter { calendar.startOfDay(for: $0.due!) == today && !$0.isDay }
            var out = [group("today", nil, open.filter { t in !timed.contains { $0.key == t.key } }, day: today, by: Task.sooner)]
            // As the Mac has it: what is left for the morning, the afternoon and the evening.
            for (time, title, hour) in [(SmartList.Daytime.morning, tr("Morning"), 9), (.afternoon, tr("Afternoon"), 14), (.tonight, tr("Tonight"), 19)] {
                var g = group("today-" + time.rawValue, title, timed.filter { $0.daytime == time }, day: today, by: Task.sooner)
                g.hour = hour
                out.append(g)
            }
            return out
        case .flagged: return [group("flagged", nil, all.filter { $0.isFlagged && isOpen($0) })]
        case .all: return names.map { list in group(list.id, list.name, all.filter { $0.book == list.id && (showsDone || isOpen($0)) }, book: list.id) }
        case .tag(let t): return byList { isOpen($0) && $0.tags.contains { $0.caseInsensitiveCompare(t) == .orderedSame } }
        case .tags: return byList { isOpen($0) && !$0.tags.isEmpty }
        case .smart(let id):
            guard let list = smart.first(where: { $0.id == id }) else { return [] }
            return byList { isOpen($0) && list.matches($0, now: now) }
        case .scheduled:
            // A calendar of what comes: the next days each, the rest of the month, the months of a year, and then years.
            let due = all.filter { $0.due != nil && isOpen($0) }
            func within(_ a: Date, _ b: Date) -> [Task] { due.filter { let d = calendar.startOfDay(for: $0.due!); return d >= a && d < b } }
            var out: [Group] = []
            let late = due.filter { calendar.startOfDay(for: $0.due!) < today }
            if !late.isEmpty { out.append(group("late", tr("Overdue"), late, by: Task.sooner)) }
            for n in 0..<7 { let d = days(n); out.append(group("\(Int(d.timeIntervalSince1970))", day(d), within(d, days(1, from: d)), day: d, by: Task.sooner)) }
            let week = days(7), nextMonth = calendar.date(byAdding: .month, value: 1, to: calendar.dateInterval(of: .month, for: today)!.start)!
            if week < nextMonth { out.append(group("rest", tr("Rest of \(month(today))"), within(week, nextMonth), day: week, by: Task.sooner)) }
            // The months of this year always, so that one can add to them; those of the next only with some.
            let yearEnd = calendar.date(byAdding: .year, value: 1, to: calendar.dateInterval(of: .year, for: today)!.start)!
            let lastMonth = calendar.date(byAdding: .year, value: 1, to: yearEnd)!
            var m = week < nextMonth ? nextMonth : calendar.dateInterval(of: .month, for: week)!.start
            while m < lastMonth {
                let from = max(m, week), end = calendar.date(byAdding: .month, value: 1, to: m)!, these = within(from, end)
                if m < yearEnd || !these.isEmpty { out.append(group("m\(Int(m.timeIntervalSince1970))", calendar.isDate(m, equalTo: today, toGranularity: .year) ? month(m) : month(m) + " " + year(m), these, day: from, by: Task.sooner)) }
                m = end
            }
            let later = Dictionary(grouping: due.filter { $0.due! >= lastMonth }) { calendar.component(.year, from: $0.due!) }
            for y in later.keys.sorted() { out.append(group("y\(y)", String(y), later[y]!, by: Task.sooner)) }
            return out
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
