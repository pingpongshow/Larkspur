import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurMail
import LarkspurSystem

extension Symbol {
    static let mail = Symbol(path: "M4.5 5 H15.5 A1.5 1.5 0 0 1 17 6.5 V13.5 A1.5 1.5 0 0 1 15.5 15 H4.5 A1.5 1.5 0 0 1 3 13.5 V6.5 A1.5 1.5 0 0 1 4.5 5 M3.5 6 L10 11 L16.5 6")
    static let inboxes = Symbol(path: "M5.4 4 H14.6 L17 11 V14.5 A1.5 1.5 0 0 1 15.5 16 H4.5 A1.5 1.5 0 0 1 3 14.5 V11 Z M3 11 H7 A3 3 0 0 0 13 11 H17")
    static let reply = Symbol(path: "M8 5 L3.5 9.5 L8 14 M3.5 9.5 H11 A5.5 5.5 0 0 1 16.5 15")
    static let replyAll = Symbol(path: "M10 5 L5.5 9.5 L10 14 M6.5 5 L2 9.5 L6.5 14 M5.5 9.5 H12 A5.5 5.5 0 0 1 17.5 15")
    static let forwardMail = Symbol(path: "M12 5 L16.5 9.5 L12 14 M16.5 9.5 H9 A5.5 5.5 0 0 0 3.5 15")
    static let junk = Symbol(path: "M4.5 5 H15.5 A1.5 1.5 0 0 1 17 6.5 V13.5 A1.5 1.5 0 0 1 15.5 15 H4.5 A1.5 1.5 0 0 1 3 13.5 V6.5 A1.5 1.5 0 0 1 4.5 5 M7.5 7.5 L12.5 12.5 M12.5 7.5 L7.5 12.5")
    static let send = Symbol(path: "M17 3.5 L3 9.2 L8.2 11.8 L10.8 17 Z M17 3.5 L8.2 11.8")
    static let drafts = Symbol(path: "M11.5 3 H6 A1.5 1.5 0 0 0 4.5 4.5 V15.5 A1.5 1.5 0 0 0 6 17 H14 A1.5 1.5 0 0 0 15.5 15.5 V11 M9 11.5 L16 4.5 M9 11.5 V11.5")
    static let clip = Symbol(path: "M14.5 9.5 L9.2 14.8 A3.2 3.2 0 0 1 4.7 10.3 L10.8 4.2 A2.1 2.1 0 0 1 13.8 7.2 L8 13 A1 1 0 0 1 6.6 11.6 L11.8 6.4")
    static let compose = Symbol(path: "M10.5 4 H5.5 A1.5 1.5 0 0 0 4 5.5 V14.5 A1.5 1.5 0 0 0 5.5 16 H14.5 A1.5 1.5 0 0 0 16 14.5 V9.5 M8 12 L8.6 9.4 L14.8 3.2 A1.2 1.2 0 0 1 16.8 5.2 L10.6 11.4 Z")
    static let funnel = Symbol(path: "M3.5 5.5 H16.5 M6 10 H14 M8.5 14.5 H11.5")
    static let star = Symbol(path: "M10 3 L12.1 7.4 L16.9 7.9 L13.3 11.1 L14.3 15.9 L10 13.4 L5.7 15.9 L6.7 11.1 L3.1 7.9 L7.9 7.4 Z")
    static let cart = Symbol(path: "M2.5 4 H4.6 L6.6 12.5 H15 L16.6 6.5 H5.4 M8.2 15.6 A0.9 0.9 0 1 1 6.4 15.6 A0.9 0.9 0 1 1 8.2 15.6 M15 15.6 A0.9 0.9 0 1 1 13.2 15.6 A0.9 0.9 0 1 1 15 15.6")
    static let megaphone = Symbol(path: "M3.5 8.2 V11.8 H6 L13.5 15.5 V4.5 L6 8.2 Z M6 11.8 L7.2 16 H9.2 L8.4 12.9 M15.8 8 A2.6 2.6 0 0 1 15.8 12")
    static let bellSlash = Symbol(path: "M5 13.8 V9 A5 5 0 0 1 13.4 5.4 M15 8.6 V13.8 L16.4 15 H6.4 M8.4 17.2 H11.6 M3.5 3.5 L16.5 16.5")
    static let followUp = Symbol(path: "M8 5 L3.5 9.5 L8 14 M3.5 9.5 H11 A5.5 5.5 0 0 1 16.5 15 M14 3 V6 M12.5 4.5 H15.5")
    static let smart = Symbol(path: "M4 5 H16 L11.6 10.6 V15.5 L8.4 14 V10.6 Z")
    static let blocked = Symbol(path: "M16.5 10 A6.5 6.5 0 1 1 3.5 10 A6.5 6.5 0 1 1 16.5 10 M5.4 5.4 L14.6 14.6")
    static func of(_ r: Role) -> Symbol {
        switch r { case .inbox: .inboxes; case .drafts: .drafts; case .sent: .send; case .archive: .archive; case .junk: .junk; case .trash: .trash; case .outbox: .export; case .all: .tray; case .none: .folder }
    }
}

struct MailSettings: Codable, Equatable {
    var accounts: [MailAccount] = []
    /// Pictures from the net tell the sender that the message was read, so they are only loaded if wanted.
    var loadsPictures = false, trusted: [String] = [], notifies = true, undoSeconds = 10
    var side = 210.0, list = 320.0, showsSidebar = true, place = "", main = ""
    /// The inbox sorted into categories, and the one shown.
    var showsCategories = true, category = Category.primary.rawValue
    /// A face or the first letters of each sender in the list.
    var showsPhotos = true
    /// Sent messages that got no answer come back after three days.
    var followsUp = true, dismissed: [String] = []
    var rules: [MailRule] = [], smart: [SmartBox] = []
    static let store = SettingsStore<MailSettings>("mail", initial: .init())
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decode(T.self, forKey: k) { v = x } }
        read(.accounts, &accounts); read(.loadsPictures, &loadsPictures); read(.trusted, &trusted); read(.notifies, &notifies); read(.undoSeconds, &undoSeconds)
        read(.side, &side); read(.list, &list); read(.showsSidebar, &showsSidebar); read(.place, &place); read(.main, &main)
        read(.showsCategories, &showsCategories); read(.category, &category); read(.showsPhotos, &showsPhotos); read(.followsUp, &followsUp); read(.dismissed, &dismissed); read(.rules, &rules); read(.smart, &smart)
        if Category(rawValue: category) == nil { category = Category.primary.rawValue }
        dismissed = Array(dismissed.suffix(500))
        (side, list) = (min(max(side, 150), 400), min(max(list, 230), 600))
        undoSeconds = min(max(undoSeconds, 0), 60)
    }
}

/// A rule for messages that come: if one says something, something is done with it.
struct MailRule: Codable, Equatable {
    enum Field: String, Codable, CaseIterable { case from, to, subject, any }
    enum Action: String, Codable, CaseIterable { case move, flag, read, trash, archive }
    var id = UUID().uuidString, isOn = true, field = Field.from, words = "", action = Action.move
    /// For moving: the account and the path of the folder.
    var account = "", folder = ""
    func matches(_ l: Letter) -> Bool {
        let w = words.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard isOn, !w.isEmpty else { return false }
        func has(_ s: String) -> Bool { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(w) }
        switch field {
        case .from: return has(l.from.name + " " + l.from.email)
        case .to: return has(l.to)
        case .subject: return has(l.subject)
        case .any: return has(l.from.name + " " + l.from.email) || has(l.to) || has(l.subject) || has(l.preview)
        }
    }
}
/// A mailbox that is a search kept for later.
struct SmartBox: Codable, Equatable {
    var id = UUID().uuidString, name = "", words = "", show = 0
    var filter: Store.Filter { [Store.Filter.all, .unread, .flagged, .files][min(3, max(0, show))] }
}

/// What is shown in the list.
enum Place: Hashable {
    case inboxes, vip, flagged, reminders, drafts, sent, later, smart(String), box(Int)
    var word: String { switch self { case .inboxes: "inboxes"; case .vip: "vip"; case .flagged: "flagged"; case .reminders: "reminders"; case .drafts: "drafts"; case .sent: "sent"; case .later: "later"; case .smart(let id): "smart " + id; case .box(let i): "box \(i)" } }
    init(_ w: String) {
        switch w {
        case "vip": self = .vip; case "flagged": self = .flagged; case "reminders": self = .reminders; case "drafts": self = .drafts; case "sent": self = .sent; case "later": self = .later
        default: self = w.hasPrefix("smart ") ? .smart(String(w.dropFirst(6))) : w.hasPrefix("box ") ? Int(w.dropFirst(4)).map(Place.box) ?? .inboxes : .inboxes
        }
    }
}

/// All the mail, and what can be done with it.
final class Post {
    static let shared = Post()
    let store: Store
    private(set) var boxes: [Box] = [], engines: [String: Engine] = [:]
    private let observers = Observers(), bodies = Observers()
    private(set) var lastBody = 0
    var settings: MailSettings { MailSettings.store.settings }
    var accounts: [MailAccount] { settings.accounts }
    var active: [MailAccount] { accounts.filter(\.isOn) }

    private init() {
        let home = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory() + "/.local/share"
        guard let s = Store(home + "/larkspur/mail") else { fputs("Mail: the mail can’t be opened in \(home)\n", stderr); exit(1) }
        store = s
    }
    func observe(_ f: @escaping () -> Void) -> Observation { observers.add(f) }
    /// A whole message has come; `lastBody` says which.
    func observeBodies(_ f: @escaping () -> Void) -> Observation { bodies.add(f) }

    private var known: [MailAccount] = [], network: Bus.Subscription?, sleep: Bus.Subscription?
    func start() {
        boxes = store.boxes()
        MailSettings.store.onChange = { [unowned self] in settingsChanged() }
        settingsChanged()
        let n = "org.freedesktop.NetworkManager"
        network = Bus.system.subscribe(n, nil, n, "StateChanged") { [unowned self] m in if m.arguments.first?.int == 70 { engines.values.forEach { $0.refresh() } } }
        sleep = Bus.system.subscribe("org.freedesktop.login1", nil, "org.freedesktop.login1.Manager", "PrepareForSleep") { [unowned self] m in if m.arguments.first?.bool == false { restart() } }
        listenToNotices()
    }
    private func settingsChanged() {
        for a in known where !active.contains(a) { engines.removeValue(forKey: a.id)?.stop() }
        for a in active where engines[a.id] == nil { run(a) }
        for a in known where !accounts.contains(where: { $0.id == a.id }) { let store = store; Application.shared.loop.inBackground({ store.removeAccount(a.id) }) { [weak self] in self?.reload() } }
        known = accounts
        reload()
    }
    private func run(_ a: MailAccount) {
        let e = Engine(a, store, password: { Keyring.password(of: "mail:" + a.id) }) { [weak self] news in Application.shared.loop.post { self?.received(news, a) } }
        engines[a.id] = e
        e.start()
    }
    /// After a new password, or when the computer wakes up.
    func restart(_ id: String? = nil) { for (i, e) in engines where id == nil || i == id { e.stop(); engines[i] = nil }; for a in active where engines[a.id] == nil { run(a) } }
    func stop() { engines.values.forEach { $0.stop() } }
    func refresh() { engines.values.forEach { $0.refresh() } }

    private var soon: EventLoop.Timer?
    var remindTimer: EventLoop.Timer?, toldReminders = Set<String>(), isReminding = false
    private func received(_ news: Engine.News, _ a: MailAccount) {
        guard accounts.contains(where: { $0.id == a.id }) else { return }
        switch news {
        case .status: observers.tell()
        case .changed, .sent: if soon == nil { soon = Application.shared.loop.schedule(after: 0.12) { [unowned self] in soon = nil; reload() } }
        case .body(let id): lastBody = id; bodies.tell()
        case .arrived(let ids):
            let left = sortArrived(ids.compactMap(store.letter))
            notify(left.filter { !$0.isRead && role(of: $0) == .inbox && !store.isMuted($0.thread) }, a)
            reload()
        case .sendProblem(let id):
            reload()
            if let s = store.sendings(a.id).first(where: { $0.id == id }) { let found = store.letter(s.letter)?.subject ?? "", subject = found.isEmpty ? tr("No Subject") : found; notice(tr("“\(subject)” could not be sent"), s.problem, id: nil) }
        }
    }
    func reload() {
        boxes = store.boxes().filter { b in accounts.contains { $0.id == b.account } }
        // Reminders may have come due, or been set elsewhere.
        if !isReminding { isReminding = true; remindLater(); isReminding = false }
        tellDock()
        observers.tell()
    }

    // MARK: Places

    func boxes(_ p: Place) -> [Box] {
        switch p {
        case .inboxes, .vip: boxes.filter { $0.role == .inbox }
        case .drafts: boxes.filter { $0.role == .drafts }
        case .sent: boxes.filter { $0.role == .sent }
        case .later: boxes.filter { $0.role == .outbox }
        case .flagged, .reminders, .smart: boxes.filter { ![.trash, .junk, .outbox, .all].contains($0.role) }
        case .box(let i): boxes.filter { $0.id == i }
        }
    }
    /// Whether the list is that of an inbox, which can be sorted into categories.
    func isInbox(_ p: Place) -> Bool { if case .box = p { boxes(p).first?.role == .inbox } else { p == .inboxes } }
    func title(_ b: Box) -> String {
        switch b.role { case .inbox: tr("Inbox"); case .drafts: tr("Drafts"); case .sent: tr("Sent"); case .archive: tr("Archive"); case .junk: tr("Junk"); case .trash: tr("Trash"); case .outbox: tr("Outbox"); case .all: tr("All Mail"); case .none: b.name }
    }
    func title(_ p: Place) -> String {
        switch p { case .inboxes: accounts.count > 1 ? tr("All Inboxes") : tr("Inbox"); case .vip: tr("VIPs"); case .flagged: tr("Flagged"); case .reminders: tr("Remind Me"); case .drafts: tr("Drafts"); case .sent: tr("Sent"); case .later: tr("Send Later"); case .smart(let id): settings.smart.first { $0.id == id }?.name ?? tr("Smart Mailbox"); case .box: boxes(p).first.map { b in title(b) + (accounts.count > 1 ? " – " + (accounts.first { $0.id == b.account }?.title ?? "") : "") } ?? tr("Mail") }
    }
    /// Messages from files, which are in no folder. Their numbers are below zero.
    private var outsiders: [Int: Message] = [:]
    func outside(_ m: Message, size: Int) -> Letter { let id = -(outsiders.count + 1); outsiders[id] = m; return Letter(m, id: id, size: size) }
    func message(of l: Letter) -> Message? { l.id < 0 ? outsiders[l.id] : store.message(l.id) }
    func account(of l: Letter) -> MailAccount? { boxes.first { $0.id == l.box }.flatMap { b in accounts.first { $0.id == b.account } } }
    func role(of l: Letter) -> Role { boxes.first { $0.id == l.box }?.role ?? .none }

    // MARK: Changing

    private struct Step { var title: String, undo: () -> Void, redo: () -> Void }
    private var past: [Step] = [], future: [Step] = []
    var undoTitle: String? { past.last?.title }
    var redoTitle: String? { future.last?.title }
    func undo() { if let s = past.popLast() { s.undo(); future.append(s); changed() } }
    func redo() { if let s = future.popLast() { s.redo(); past.append(s); changed() } }
    func step(_ title: String, _ redo: @escaping () -> Void, undo: @escaping () -> Void) { redo(); past.append(Step(title: title, undo: undo, redo: redo)); if past.count > 50 { past.removeFirst() }; future = []; changed() }
    private func changed() { engines.values.forEach { $0.wake() }; reload() }

    func mark(_ some: [Letter], _ flag: Flags, _ isOn: Bool, quietly: Bool = false) {
        let ids = some.filter { $0.flags.contains(flag) != isOn && role(of: $0) != .outbox }.map(\.id)
        guard !ids.isEmpty else { return }
        let go: (Bool) -> Void = { [unowned self] on in store.all { for l in ids.compactMap(store.letter) { if let a = account(of: l) { store.mark(l, flag, on, a.id) } } } }
        if quietly { go(isOn); changed() } else { step(flag == .seen ? (isOn ? tr("Mark as Read") : tr("Mark as Unread")) : isOn ? tr("Flag") : tr("Remove Flag"), { go(isOn) }, undo: { go(!isOn) }) }
    }
    func move(_ some: [Letter], to box: Box, _ title: String = tr("Move")) {
        let here = some.filter { l in l.box != box.id && account(of: l)?.id == box.account && role(of: l) != .outbox }, places = Dictionary(here.map { ($0.id, $0.box) }, uniquingKeysWith: { a, _ in a })
        guard !here.isEmpty else { return }
        step(title, { [unowned self] in store.move(places.keys.compactMap(store.letter), to: box) }, undo: { [unowned self] in
            for (to, ids) in Dictionary(grouping: places.keys, by: { places[$0]! }) { if let b = store.box(to) { store.move(ids.compactMap(store.letter), to: b) } }
        })
    }
    /// To the folder of their own account that is for this. It is made there if it is missing.
    func move(_ some: [Letter], toRole role: Role, _ title: String) {
        for (id, letters) in Dictionary(grouping: some, by: { account(of: $0)?.id ?? "" }) {
            if let b = boxes.first(where: { $0.account == id && $0.role == role }) { move(letters, to: b, title); continue }
            let name = role == .archive ? tr("Archive") : role == .junk ? tr("Junk") : tr("Trash"), store = store
            engines[id]?.ask({ imap in
                try imap.create(name)
                store.setBoxes(try imap.boxes(), id)
            }) { [weak self] problem in Application.shared.loop.post {
                guard let self else { return }
                self.reload()
                if problem == nil, let b = self.boxes.first(where: { $0.account == id && $0.role == role }) { self.move(letters, to: b, title) } else { MailWindow.current?.say("The folder “\(name)” can’t be made.", problem?.message ?? "The server has one that can’t be used.") }
            } }
        }
    }
    func erase(_ some: [Letter]) { store.erase(some); past = []; future = []; changed() }

    // MARK: Writing

    /// Sends after a moment, in which it can be taken back.
    func send(_ d: Draft, _ a: MailAccount, replacing draft: Int?, at: Date? = nil) -> Bool {
        var d = d
        d.id = Draft.newID(a.email)
        let box = store.outbox(a.id)
        guard let b = store.box(box), let id = store.keep(d.data(showsHidden: true), in: b, flags: [.seen], tells: false) else { return false }
        store.send(a.id, letter: id, from: d.from.email, to: d.recipients.map(\.email), answers: d.answers, after: at ?? Date().addingTimeInterval(Double(settings.undoSeconds)), isLater: at != nil)
        if let draft, let l = store.letter(draft) { store.erase([l]) }
        changed()
        return true
    }
    /// Keeps what is written so far, also on the server. Returns its number.
    func keep(_ d: Draft, _ a: MailAccount, replacing old: Int?) -> Int? {
        guard let b = boxes.first(where: { $0.account == a.id && $0.role == .drafts }) ?? boxes.first(where: { $0.account == a.id && $0.role == .outbox }) else { return old }
        guard let id = store.keep(d.data(showsHidden: true), in: b, flags: [.seen, .draft], tells: b.role == .drafts) else { return old }
        if let old, let l = store.letter(old) { store.erase([l]) }
        changed()
        return id
    }
    func sending(of l: Letter) -> Store.Sending? { account(of: l).flatMap { store.sendings($0.id).first { $0.letter == l.id } } }
    /// The last one that was sent, as long as it can be taken back.
    var waiting: Letter? { accounts.flatMap { store.sendings($0.id) }.filter { $0.after > Date() && !$0.isLater }.max { $0.after < $1.after }.flatMap { store.letter($0.letter) } }
    /// Those that wait for the time they were given.
    var later: [Store.Sending] { accounts.flatMap { store.sendings($0.id) }.filter { $0.isLater && !$0.isFinal } }
    func sendNow(_ l: Letter) { if let s = sending(of: l) { store.sendNow(s.id); changed() } }
    /// Takes a message out of the outbox to go on writing it.
    func takeBack(_ l: Letter) -> Draft? {
        guard let a = account(of: l), let s = sending(of: l), let m = store.message(l.id), engines[a.id]?.takeBack(s.id) ?? store.endSending(s.id) else { return nil }
        store.forget([l.id])
        changed()
        return Draft(m)
    }
    func tryAgain(_ l: Letter) { if let s = sending(of: l) { store.setSending(s.id, problem: "", isFinal: false); changed() } }
    /// The account for a new message.
    var main: MailAccount? { active.first { $0.id == settings.main } ?? active.first }

    // MARK: Telling

    private static let notices = ("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
    private var told: [Int: Int] = [:], subscriptions: [Bus.Subscription] = []
    private func listenToNotices() {
        let (name, path) = Self.notices
        subscriptions = [
            Bus.session.subscribe(name, path, name, "ActivationToken") { [unowned self] m in if let id = m.arguments.first?.int, told[id] != nil { token = m.arguments.dropFirst().first?.string } },
            Bus.session.subscribe(name, path, name, "ActionInvoked") { [unowned self] m in
                guard let id = m.arguments.first?.int, let letter = told.removeValue(forKey: id) else { return }
                let what = m.arguments.dropFirst().first?.string
                defer { token = nil }
                guard let l = store.letter(letter) else { return MailWindow.show(token: token) }
                switch what { case "read": mark([l], .seen, true); case "trash": move([l], toRole: .trash, tr("Delete")); default: MailWindow.show(token: token); MailWindow.current?.reveal(l) }
            },
            Bus.session.subscribe(name, path, name, "NotificationClosed") { [unowned self] m in if let id = m.arguments.first?.int { told[id] = nil } },
        ]
    }
    private var token: String?
    private func notify(_ some: [Letter], _ a: MailAccount) {
        guard settings.notifies, !some.isEmpty else { return }
        for l in some.sorted(by: { $0.date < $1.date }).suffix(some.count > 4 ? 0 : 4) { notice(l.from.title, (l.subject.isEmpty ? tr("No Subject") : l.subject) + (l.preview.isEmpty ? "" : "\n" + l.preview), id: l.id) }
        if some.count > 4 { notice(tr("\(some.count) new messages"), a.title, id: some.max { $0.date < $1.date }!.id) }
    }
    func notice(_ title: String, _ text: String, id: Int?) {
        let hints: [BusValue] = [.entry(.string("desktop-entry"), .variant(.string("org.larkspur.Mail"))), .entry(.string("category"), .variant(.string("email.arrived")))]
        // The text is shown as it is, and not taken for markup.
        let safe = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        Bus.session.call(Self.notices.0, Self.notices.1, Self.notices.0, "Notify",
                         [.string(tr("Mail")), .uint32(0), .string("org.larkspur.Mail"), .string(title), .string(safe), .array("s", (id == nil ? ["default", tr("Open")] : ["default", tr("Open"), "read", tr("Mark as Read"), "trash", tr("Delete")]).map(BusValue.string)), .array("{sv}", hints), .int32(-1)]) { [weak self] r in
            if case .success(let v) = r, let n = v.first?.int { self?.told[n] = id ?? -1 }
        }
    }
    private var count = -1
    private func tellDock() {
        let n = boxes.filter { $0.role == .inbox }.reduce(0) { $0 + $1.unread }
        guard n != count else { return }
        count = n
        Bus.session.emit("/org/larkspur/Mail", "com.canonical.Unity.LauncherEntry", "Update", [.string("application://org.larkspur.Mail.desktop"), .array("{sv}", [.entry(.string("count"), .variant(.int64(Int64(n)))), .entry(.string("count-visible"), .variant(.bool(n > 0)))])])
    }
}

/// Names and faces from Contacts.
enum People {
    private static var byMail: [String: Person] = [:], watch: Observation?, all: [Address] = []
    static func start() { watch = Books.shared.observe(fill); fill() }
    private static func fill() {
        (byMail, all, faces, asked) = ([:], [], [:], [])
        for b in Books.shared.books(.people) { for i in b.items.values { if let p = i.person { for e in p.emails where !e.value.isEmpty { byMail[e.value.lowercased()] = p; all.append(Address(name: p.name, email: e.value)) } } } }
        all.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func isKnown(_ a: Address) -> Bool { byMail[a.email.lowercased()] != nil }
    /// The picture of somebody from their card, made small once, in the background.
    private static var faces: [String: Image?] = [:], asked = Set<String>()
    static var onFace: () -> Void = {}
    static func face(_ a: Address) -> Image? {
        let key = a.email.lowercased()
        if let f = faces[key] { return f }
        guard let p = byMail[key], asked.insert(key).inserted else { return nil }
        Application.shared.loop.inBackground({ p.photo.flatMap { Image(data: $0, fitting: 96, 96) } }) { image in faces[key] = .some(image); if image != nil { onFace() } }
        return nil
    }
    /// Up to two letters for somebody without a picture.
    static func initials(_ a: Address) -> String {
        if let p = byMail[a.email.lowercased()], !p.initials.isEmpty { return p.initials }
        let words = name(a).split { $0.isWhitespace || $0 == "." || $0 == "," }.filter { $0.first?.isLetter ?? false }
        if words.count >= 2 { return String(words[0].prefix(1) + words[words.count - 1].prefix(1)).uppercased() }
        return String((words.first ?? Substring(a.email)).prefix(1)).uppercased()
    }
    static func name(_ a: Address) -> String { byMail[a.email.lowercased()]?.name ?? a.title }
    static func matching(_ text: String) -> [Address] {
        let t = fold(text)
        guard !t.isEmpty else { return [] }
        let mine = all.filter { a in fold(a.email).hasPrefix(t) || fold(a.name).hasPrefix(t) || fold(a.name).split(separator: " ").contains { $0.hasPrefix(t) } }
        var seen = Set(mine.map { $0.email.lowercased() })
        return Array((mine + Post.shared.store.people(text).filter { seen.insert($0.email.lowercased()).inserted }).prefix(7))
    }
    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

enum When {
    /// Today’s by the time, and the others by the day.
    static func short(_ d: Date) -> String {
        let c = RegionSettings.store.settings.calendar, now = Date()
        if c.isDateInToday(d) { return DateWords.text(d, "jmm") }
        if c.isDateInYesterday(d) { return tr("Yesterday") }
        if d < now, now.timeIntervalSince(d) < 6 * 86400 { return DateWords.text(d, "EEEE") }
        return DateWords.text(d, c.component(.year, from: d) == c.component(.year, from: now) ? "dMMM" : "yMd")
    }
    static func long(_ d: Date) -> String { let (day, time) = (DateWords.text(d, "yMMMMd"), DateWords.text(d, "jmm")); return tr("\(day) at \(time)") }
    /// The times offered for Remind Me and Send Later: in an hour, tonight, tomorrow morning.
    static func choices(_ now: Date, sending: Bool = false) -> [(title: String, date: Date)] {
        let c = RegionSettings.store.settings.calendar
        func at(_ hour: Int, _ days: Int) -> Date { c.date(bySettingHour: hour, minute: 0, second: 0, of: c.date(byAdding: .day, value: days, to: now)!)! }
        var out: [(String, Date)] = []
        if !sending { out.append((tr("Remind Me in 1 Hour"), now.addingTimeInterval(3600))) }
        let tonight = at(21, 0), tomorrow = at(8, 0 + 1)
        if tonight.timeIntervalSince(now) > 1800 { out.append((sending ? tr("Send \(DateWords.text(tonight, "jmm")) Tonight") : tr("Remind Me Tonight"), tonight)) }
        out.append((sending ? tr("Send \(DateWords.text(tomorrow, "jmm")) Tomorrow") : tr("Remind Me Tomorrow"), tomorrow))
        return out
    }
}

// MARK: Senders, reminders and rules

extension Post {
    func sender(_ l: Letter) -> Store.Sender { store.sender(l.from.email) }
    func editSender(_ some: [Letter], _ title: String, _ edit: @escaping (inout Store.Sender) -> Void) {
        let emails = Set(some.map { $0.from.email.lowercased() }.filter { !$0.isEmpty })
        guard !emails.isEmpty else { return }
        let before = Dictionary(uniqueKeysWithValues: emails.map { ($0, store.sender($0)) })
        step(title, { [unowned self] in for e in emails { store.setSender(e, edit) } }, undo: { [unowned self] in for (e, s) in before { store.setSender(e) { $0 = s } } })
    }
    var vips: [String] { store.senders(vip: true) }

    /// Brings messages back at a time: unread, on top of the inbox and told of.
    func remind(_ some: [Letter], at: Date?) {
        for l in some { if let a = account(of: l), !l.messageID.isEmpty { store.remind(l.messageID, a.id, at: at) } }
        reload()
    }
    /// The reminders whose time has come.
    var reminded: Set<String> { Set(store.reminders().filter { $0.at <= Date() }.map(\.messageID)) }
    var reminders: [Store.Reminder] { store.reminders() }
    /// The conversations that some reminders are for.
    func threads(of some: [Store.Reminder]) -> Set<Int> { Set(some.flatMap { store.letters(with: $0.messageID, $0.account) }.map(\.thread)) }
    func reminder(of l: Letter) -> Store.Reminder? { store.reminders().first { $0.messageID == l.messageID && $0.account == account(of: l)?.id } }
    /// Looks for reminders that are due, and waits for the next.
    func remindLater() {
        remindTimer?.cancel()
        let all = store.reminders(), now = Date()
        for r in all where r.at <= now && !toldReminders.contains("\(r.messageID) \(r.at.timeIntervalSince1970)") {
            toldReminders.insert("\(r.messageID) \(r.at.timeIntervalSince1970)")
            let letters = store.letters(with: r.messageID, r.account).filter { role(of: $0) != .trash && role(of: $0) != .junk }
            guard let l = letters.first else { store.remind(r.messageID, r.account, at: nil); continue }
            // One that came due days ago, while Mail was not running, is only marked.
            if r.at > now.addingTimeInterval(-86400 * 2) { notice(tr("Remind Me"), (l.subject.isEmpty ? tr("No Subject") : l.subject) + "\n" + l.from.title, id: l.id) }
            mark(letters, .seen, false, quietly: true)
        }
        if let next = all.map(\.at).filter({ $0 > now }).min() { remindTimer = Application.shared.loop.schedule(after: min(3600, next.timeIntervalSinceNow + 0.5)) { [weak self] in self?.reload() } }
    }
    /// Read now: its reminder is done.
    func readReminded(_ some: [Letter]) {
        let due = reminded
        for l in some where due.contains(l.messageID) { if let a = account(of: l) { store.remind(l.messageID, a.id, at: nil) } }
    }

    /// Sent messages without an answer, from three days to two weeks ago.
    var followUps: [Letter] {
        guard settings.followsUp else { return [] }
        let now = Date(), gone = Set(settings.dismissed)
        return store.unanswered(sent: boxes(.sent).map(\.id), from: now.addingTimeInterval(-14 * 86400), to: now.addingTimeInterval(-3 * 86400)).filter { !gone.contains($0.messageID) }
    }
    func dismissFollowUp(_ l: Letter) { MailSettings.store.change { $0.dismissed.append(l.messageID) }; reload() }

    /// What is done with messages as they come: blocked senders go to the Trash, then the rules.
    func sortArrived(_ some: [Letter]) -> [Letter] {
        let blocked = Set(store.senders(vip: false))
        let gone = some.filter { blocked.contains($0.from.email.lowercased()) && role(of: $0) == .inbox }
        if !gone.isEmpty { moveQuietly(gone, toRole: .trash) }
        var left = some.filter { l in !gone.contains { $0.id == l.id } }
        for rule in settings.rules where rule.isOn {
            let hit = left.filter { role(of: $0) == .inbox && rule.matches($0) }
            guard !hit.isEmpty else { continue }
            switch rule.action {
            case .flag: mark(hit, .flagged, true, quietly: true)
            case .read: mark(hit, .seen, true, quietly: true)
            case .trash: moveQuietly(hit, toRole: .trash)
            case .archive: moveQuietly(hit, toRole: .archive)
            case .move:
                if let b = boxes.first(where: { $0.account == rule.account && $0.path == rule.folder }) { store.move(hit.filter { account(of: $0)?.id == b.account }, to: b) }
            }
            if [.trash, .archive, .move].contains(rule.action) { left.removeAll { l in hit.contains { $0.id == l.id } } }
        }
        return left
    }
    private func moveQuietly(_ some: [Letter], toRole r: Role) {
        for (id, letters) in Dictionary(grouping: some, by: { account(of: $0)?.id ?? "" }) { if let b = boxes.first(where: { $0.account == id && $0.role == r }) { store.move(letters, to: b) } }
    }
}
