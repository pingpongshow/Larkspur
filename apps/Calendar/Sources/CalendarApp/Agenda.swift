import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// An event at one of its times, as the views show it.
struct Shown: Equatable {
    var book: String, item: String, occurrence: Entry.Occurrence
    var title: String, place: String
    /// The days it touches.
    var days: ClosedRange<Int>
    /// One of several with the same file.
    let repeats: Bool
    init(_ book: String, _ item: String, _ occurrence: Entry.Occurrence, repeats: Bool = false) {
        (self.book, self.item, self.occurrence, self.repeats) = (book, item, occurrence, repeats)
        (title, place) = (occurrence.content.text("SUMMARY"), occurrence.content.text("LOCATION"))
        let first = Days.index(occurrence.start)
        days = first...max(first, occurrence.end > occurrence.start ? Days.index(occurrence.end.addingTimeInterval(-1)) : first)
    }
    /// The same for the same one, also after it was moved.
    var key: String { repeats ? "\(book)/\(item)/\(occurrence.id.value)" : "\(book)/\(item)" }
    var isDay: Bool { occurrence.isDay }
    /// Shown above the hours, as it takes a day or more.
    var isBar: Bool { isDay || occurrence.end.timeIntervalSince(occurrence.start) >= 86400 }
    var isCancelled: Bool { occurrence.content.text("STATUS").uppercased() == "CANCELLED" }
    var name: String { title.isEmpty ? isReminder ? tr("New Reminder") : tr("New Event") : title }
    /// A reminder with a day, from the Reminders app.
    var isReminder: Bool { occurrence.content.name == "VTODO" }
    var isDone: Bool { isReminder && occurrence.content.isDone }
    static func sooner(_ a: Shown, _ b: Shown) -> Bool {
        if a.isBar != b.isBar { return a.isBar }
        if a.isBar { return (a.days.lowerBound, -a.days.count, a.title, a.key) < (b.days.lowerBound, -b.days.count, b.title, b.key) }
        return (a.occurrence.start, b.occurrence.end, a.title, a.key) < (b.occurrence.start, a.occurrence.end, b.title, b.key)
    }
    /// "Friday, 18 December, 9:00 – 10:30 AM".
    var when: String {
        let (start, end) = (occurrence.start, occurrence.end)
        if isDay { return days.count == 1 ? DateWords.day(start) : DateWords.day(start) + " – " + DateWords.day(Days.date(days.upperBound)) }
        if end <= start { return DateWords.day(start) + ", " + DateWords.text(start, "jmm") }
        let late = Days.index(end) == days.lowerBound ? DateWords.text(end, "jmm") : DateWords.day(end) + ", " + DateWords.text(end, "jmm")
        return DateWords.day(start) + ", " + DateWords.text(start, "jmm") + " – " + late
    }
}

/// What takes place on which days, from all calendars that are to be seen.
final class Agenda {
    static let shared = Agenda(), birthdays = "birthdays", reminders = "reminders"
    private struct Known { var item: Item, single: Shown? }
    /// Reading the dates of thousands of events takes a while, so only what is new is read.
    private var known: [String: Known] = [:]
    private var singles: [Shown] = [], repeating: [(book: String, item: String, entry: Entry)] = [], people: [(name: String, title: String, day: Person.Day)] = []
    private var parts: [Int: [Shown]] = [:], tints: [String: Color] = [:], fixed: Set<String> = []
    private static let part = 42
    /// One that is being made or moved, instead of how it is in its file.
    var draft: Shown? { didSet { if draft != oldValue { onDraft() } } }
    var onDraft: () -> Void = {}

    func reload() {
        let settings = CalendarSettings.store.settings
        (singles, repeating, people, parts, fixed) = ([], [], [], [:], [])
        var new: [String: Known] = [:]
        for book in Books.shared.books(.events) {
            tints[book.id] = book.info.tint
            if book.info.isReadOnly || book.info.subscription != nil { fixed.insert(book.id) }
            let isHidden = settings.hidden.contains(book.id)
            for (name, item) in book.items {
                guard let entry = item.entry, entry.kind == .event else { continue }
                let path = book.id + "/" + name
                if let old = known[path], old.item == item { new[path] = old } else {
                    let isSingle = !entry.repeats && entry.changed.isEmpty
                    new[path] = Known(item: item, single: isSingle ? entry.occurrences(from: .distantPast, to: .distantFuture, most: 1).first.map { Shown(book.id, name, $0) } : nil)
                }
                if isHidden { continue }
                if let one = new[path]!.single { singles.append(one) } else if entry.repeats || !entry.changed.isEmpty { repeating.append((book.id, name, entry)) }
            }
        }
        // Reminders that have a day, at that day; a repeating one only at its next time, as it goes on once it is done.
        if !settings.hidden.contains(Self.reminders) {
            for book in Books.shared.books(.tasks) {
                tints[book.id] = book.info.tint
                if book.info.isReadOnly || book.info.subscription != nil { fixed.insert(book.id) }
                for (name, item) in book.items {
                    guard let entry = item.entry, entry.kind == .task, let due = entry.main.due, settings.showsDoneReminders || !entry.main.isDone else { continue }
                    let start = due.date(entry.zones)
                    singles.append(Shown(book.id, name, Entry.Occurrence(start: start, end: due.isDay ? Days.date(Days.index(start) + 1) : start, isDay: due.isDay, id: due, content: entry.main)))
                }
            }
        }
        known = new
        if settings.showsBirthdays, !settings.hidden.contains(Self.birthdays) {
            for book in Books.shared.books(.people) { for (name, item) in book.items { if let person = item.person, let day = person.birthday { people.append((book.id + "/" + name, person.name, day)) } } }
        }
    }
    /// The time zone is another one, so every day has to be found again.
    func forget() { known = [:]; reload() }
    func tint(_ book: String) -> Color { book == Self.birthdays ? Color(hex: 0x64748B) : tints[book] ?? Color(hex: 0x3B82F6) }
    /// It cannot be changed here.
    func isFixed(_ book: String) -> Bool { book == Self.birthdays || fixed.contains(book) }

    private func part(_ n: Int) -> [Shown] {
        if let known = parts[n] { return known }
        let first = n * Self.part, days = first..<(first + Self.part)
        var out = singles.filter { $0.days.lowerBound < days.upperBound && $0.days.upperBound >= days.lowerBound }
        for one in repeating { out += one.entry.occurrences(from: Days.date(days.lowerBound), to: Days.date(days.upperBound)).map { Shown(one.book, one.item, $0, repeats: true) } }
        for (name, title, day) in people {
            for year in Set([Repeat.Day.date(days.lowerBound).y, Repeat.Day.date(days.upperBound).y]) {
                // Those born on 29 February have theirs on the 28th in other years.
                let at = Repeat.Day.number(year, day.month, min(day.day, Repeat.Day.length(year, day.month)))
                guard days.contains(at), (day.year ?? 0) <= year else { continue }
                var content = Component("VEVENT"), moment = Moment(day: Days.date(at))
                moment.isDay = true
                let age = day.year.map { year - $0 } ?? 0
                content.setText("SUMMARY", age > 0 ? tr("\(title)’s Birthday (\(age))") : tr("\(title)’s Birthday"))
                out.append(Shown(Self.birthdays, name, Entry.Occurrence(start: Days.date(at), end: Days.date(at + 1), isDay: true, id: moment, content: content), repeats: true))
            }
        }
        parts[n] = out
        return out
    }
    /// All that touch these days, in the order in which they are shown.
    func events(_ days: ClosedRange<Int>) -> [Shown] {
        var out: [Shown] = [], seen = Set<String>()
        for n in Days.floorDiv(days.lowerBound, Self.part)...Days.floorDiv(days.upperBound, Self.part) {
            for one in part(n) where one.days.overlaps(days) && one.key != draft?.key && seen.insert(one.key).inserted { out.append(one) }
        }
        if let draft, draft.days.overlaps(days) { out.append(draft) }
        return out.sorted(by: Shown.sooner)
    }
    func find(_ key: String, near days: ClosedRange<Int>) -> Shown? { events(days).first { $0.key == key } }

    /// Those with all the words in them, the next one first, then those that were.
    func search(_ words: String) -> [Shown] {
        let words = Self.simple(words).split(separator: " "), now = Date()
        guard !words.isEmpty else { return [] }
        func fits(_ c: Component) -> Bool { let text = Self.simple(["SUMMARY", "LOCATION", "DESCRIPTION"].map(c.text).joined(separator: " ")); return words.allSatisfy { text.contains($0) } }
        var out = singles.filter { fits($0.occurrence.content) }
        for one in repeating where fits(one.entry.main) || one.entry.changed.contains(where: fits) {
            let all = one.entry.occurrences(from: now.addingTimeInterval(-366 * 86400), to: now.addingTimeInterval(731 * 86400)).filter { fits($0.content) }
            // Of one that takes place every day, the next few are enough.
            out += (all.filter { $0.end < now }.suffix(5) + all.filter { $0.end >= now }.prefix(10)).map { Shown(one.book, one.item, $0, repeats: true) }
        }
        return out.sorted { $0.occurrence.start < $1.occurrence.start }
    }
    static func simple(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
}

struct CalendarSettings: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case day, week, month, year
        var title: String { switch self { case .day: tr("Day"); case .week: tr("Week"); case .month: tr("Month"); case .year: tr("Year") } }
        /// In the View menu.
        var choice: String { switch self { case .day: tr("By Day"); case .week: tr("By Week"); case .month: tr("By Month"); case .year: tr("By Year") } }
    }
    var mode = Mode.month, hidden: Set<String> = []
    /// Where new events go.
    var book: String?
    var showsWeekNumbers = false, showsBirthdays = true, showsSidebar = true
    /// Reminders that are done stay where they were.
    var showsDoneReminders = false
    /// The list that new reminders went to last.
    var reminderList: String?
    /// How far an hour goes in points.
    var hour = 48.0
    /// Seconds before the start that new events tell; nil for never.
    var alert: Int?
    static let store = SettingsStore<CalendarSettings>("calendar", initial: .init())
    static var now: CalendarSettings { store.settings }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decode(Mode.self, forKey: .mode)) ?? .month
        hidden = (try? c.decode(Set<String>.self, forKey: .hidden)) ?? []
        book = try? c.decode(String.self, forKey: .book)
        showsWeekNumbers = (try? c.decode(Bool.self, forKey: .showsWeekNumbers)) ?? false
        showsBirthdays = (try? c.decode(Bool.self, forKey: .showsBirthdays)) ?? true
        showsSidebar = (try? c.decode(Bool.self, forKey: .showsSidebar)) ?? true
        showsDoneReminders = (try? c.decode(Bool.self, forKey: .showsDoneReminders)) ?? false
        reminderList = try? c.decode(String.self, forKey: .reminderList)
        hour = (try? c.decode(Double.self, forKey: .hour)).map { min(max($0, 28), 140) } ?? 48
        alert = try? c.decode(Int.self, forKey: .alert)
    }
    /// The calendar for new events, which can be written to.
    static var bookForNew: Book? {
        let all = Books.shared.books(.events).filter { !Agenda.shared.isFixed($0.id) }
        return all.first { $0.id == now.book } ?? all.first { !now.hidden.contains($0.id) } ?? all.first
    }
}
