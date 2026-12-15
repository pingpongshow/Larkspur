import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Keeps the books the same as on the servers: soon after a change here, when
/// the network comes back, and every quarter of an hour.
final class Keeper {
    private var isBusy = false, again = false, soon: EventLoop.Timer?, regular: EventLoop.Timer?, observation: Observation?, subscriptions: [Bus.Subscription] = []
    private var last: [Book] = []

    init() {
        last = Books.shared.all
        observation = Books.shared.observe { [unowned self] in
            let now = Books.shared.all
            // Only those with a server matter, and only if something in them is new.
            let isNew = now.contains { book in (book.info.account != nil || book.info.subscription != nil) && last.first { $0.id == book.id } != book }
            last = now
            if isNew, !isBusy { run(after: 2) }
        }
        regular = Application.shared.loop.schedule(after: 900, every: 900) { [unowned self] in run() }
        let network = "org.freedesktop.NetworkManager"
        subscriptions = [
            Bus.system.subscribe(network, nil, network, "StateChanged") { [unowned self] m in if m.arguments.first?.int == 70 { run(after: 3) } },
            Bus.system.subscribe("org.freedesktop.login1", nil, "org.freedesktop.login1.Manager", "PrepareForSleep") { [unowned self] m in if m.arguments.first?.bool == false { run(after: 8) } },
        ]
        AccountSettings.store.onChange = { [unowned self] in if AccountSettings.store.settings.accounts.contains(where: { AccountSettings.store.settings.synced[$0.id] == nil }) { run(after: 0.5) } }
        run(after: 5)
    }
    func run(after delay: Double) {
        soon?.cancel()
        soon = Application.shared.loop.schedule(after: delay) { [unowned self] in run() }
    }
    func run() {
        guard !isBusy else { again = true; return }
        let accounts = AccountSettings.store.settings.accounts, storage = Books.shared.storage, books = Books.shared.all.map(\.info)
        guard !accounts.isEmpty || books.contains(where: { $0.subscription != nil }) else { return }
        isBusy = true
        Application.shared.loop.inBackground({ () -> [String: String?] in
            var out: [String: String?] = [:]
            for account in accounts { out[account.id] = .some(Self.sync(account, storage)) }
            for book in books where book.subscription != nil {
                do { _ = try Sync.subscription(book, storage, CurlTransport(user: "", password: "")) } catch { out[book.id] = .some(Self.words(error)) }
            }
            return out
        }) { [self] results in
            isBusy = false
            AccountSettings.store.change { s in
                for (id, problem) in results {
                    s.problems[id] = problem
                    if problem == nil { s.synced[id] = Date() }
                }
                // Accounts and calendars that are gone.
                let known = Set(s.accounts.map(\.id) + books.map(\.id))
                s.problems = s.problems.filter { known.contains($0.key) }
            }
            if again { again = false; run(after: 1) }
        }
    }
    private static func words(_ error: Error) -> String { (error as? SyncProblem)?.message ?? tr("The calendars can’t be written to the disk.") }
    /// Returns what went wrong. One bad book does not keep the others from going on.
    private static func sync(_ account: Account, _ storage: Storage) -> String? {
        guard let password = Keyring.password(of: account.id) else { return tr("The password is missing. Enter it again.") }
        let sync = Sync(storage, Dav(CurlTransport(user: account.user, password: password)))
        do { try sync.books(account) } catch { return words(error) }
        var problem: String?
        for book in storage.read().map(\.info) where book.account == account.id {
            do { try sync.items(book) } catch { problem = words(error); if (error as? SyncProblem)?.kind == .offline { break } }
        }
        return problem
    }
}

/// Tells what is due, also what was due while the computer slept.
final class Teller {
    struct State: Codable, Equatable { var until = Date(), snoozed: [Snoozed] = [] }
    struct Snoozed: Codable, Equatable { var book: String, item: String, id: String, at: Date }
    private static let notices = ("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
    private static let store = SettingsStore<State>("alerts", initial: .init())
    private var wake: WakeUp!, observation: Observation?, subscriptions: [Bus.Subscription] = [], told: [Int: Due] = [:]

    init() {
        wake = WakeUp { [unowned self] in check() }
        observation = Books.shared.observe { [unowned self] in check() }
        let (name, path) = Self.notices
        subscriptions = [
            Bus.session.subscribe(name, path, name, "ActionInvoked") { [unowned self] m in if let id = m.arguments.first?.int, let due = told.removeValue(forKey: id) { act(m.arguments.dropFirst().first?.string ?? "", due) } },
            Bus.session.subscribe(name, path, name, "NotificationClosed") { [unowned self] m in if let id = m.arguments.first?.int { told[id] = nil } },
        ]
        check()
    }
    private func check() {
        guard Books.shared.hasLoaded else { return }
        let now = Date(), state = Self.store.settings
        // What is older than a day is no news any more. A clock that was set back starts again.
        let from = min(max(state.until, now.addingTimeInterval(-86400)), now)
        let due = Due.find(Books.shared.all, after: from, to: now), later = state.snoozed.filter { $0.at <= now }
        if !due.isEmpty || !later.isEmpty || now.timeIntervalSince(state.until) > 60 || state.until > now { Self.store.change { s in s.until = now; s.snoozed.removeAll { $0.at <= now } } }
        for one in due where one.kind == .task || one.end > now.addingTimeInterval(-3600) || one.isDay { tell(one) }
        for one in later { if let item = Books.shared[one.book]?.items[one.item]?.entry, let id = Moment(one.id), let due = Self.find(item, id, one) { tell(due) } }
        let next = Due.find(Books.shared.all, after: now, to: now.addingTimeInterval(2 * 86400)).first?.at
        wake.set(([next, now.addingTimeInterval(86400)].compactMap { $0 } + Self.store.settings.snoozed.map(\.at)).min())
    }
    /// What was put off, if it is still there and not done.
    private static func find(_ entry: Entry, _ id: Moment, _ one: Snoozed) -> Due? {
        guard !(entry.kind == .task && entry.main.isDone) else { return nil }
        let day = id.date().addingTimeInterval(-40 * 86400)
        guard let o = entry.occurrences(from: day, to: day.addingTimeInterval(80 * 86400)).first(where: { $0.id.value == id.value }) else { return nil }
        return Due(at: one.at, book: one.book, item: one.item, kind: entry.kind, o)
    }
    static func words(_ due: Due, now: Date = Date()) -> String {
        let calendar = RegionSettings.store.settings.calendar
        let day = calendar.isDate(due.start, inSameDayAs: now) ? tr("Today") : calendar.isDateInTomorrow(due.start) ? tr("Tomorrow") : calendar.isDateInYesterday(due.start) ? tr("Yesterday") : RegionSettings.format("EEEEdMMMM").string(from: due.start)
        let time = RegionSettings.format("jmm")
        let (from, to) = (time.string(from: due.start), time.string(from: due.end))
        let when = due.isDay ? day : due.kind == .task || due.end <= due.start ? tr("\(day) at \(from)") : "\(day), \(from) – \(to)"
        return due.place.isEmpty ? when : when + "\n" + due.place.components(separatedBy: "\n")[0]
    }
    private func tell(_ due: Due) {
        let (app, name) = due.kind == .task ? ("org.larkspur.Reminders", tr("Reminders")) : ("org.larkspur.Calendar", tr("Calendar"))
        let actions = ["default", tr("Open")] + (due.kind == .task ? ["done", tr("Done"), "snooze", tr("In an Hour")] : ["snooze", tr("Snooze")])
        let hints: [BusValue] = [.entry(.string("desktop-entry"), .variant(.string(app))), .entry(.string("urgency"), .variant(.byte(2))), .entry(.string("category"), .variant(.string("calendar")))]
        Bus.session.call(Self.notices.0, Self.notices.1, Self.notices.0, "Notify",
                         [.string(name), .uint32(0), .string(app), .string(due.title.isEmpty ? due.kind == .task ? tr("Reminder") : tr("Event") : due.title), .string(Self.words(due)), .array("s", actions.map(BusValue.string)), .array("{sv}", hints), .int32(0)]) { [self] result in
            if case .success(let values) = result, let id = values.first?.int { told[id] = due }
        }
    }
    private func act(_ action: String, _ due: Due) {
        switch action {
        case "done":
            guard var entry = Books.shared[due.book]?.items[due.item]?.entry, !entry.main.isDone else { return }
            entry.finish(now: max(Date(), due.start))
            Books.shared.save(entry, as: due.item, in: due.book)
        case "snooze":
            let at = Date().addingTimeInterval(due.kind == .task ? 3600 : 600)
            Self.store.change { $0.snoozed.append(Snoozed(book: due.book, item: due.item, id: due.id.value, at: at)) }
            check()
        case "default":
            let id = due.kind == .task ? "org.larkspur.Reminders" : "org.larkspur.Calendar"
            Bus.session.call(id, "/" + id.replacingOccurrences(of: ".", with: "/"), FilesApp.standard, "ActivateAction",
                             [.string("show"), .array("v", [due.book, due.item, due.id.value].map { .variant(.string($0)) }), FilesApp.platform(nil)], timeout: 15)
        default: break
        }
    }
}
