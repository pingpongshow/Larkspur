import Foundation
import LarkspurLanguage

/// Keeps one account the same here and on its server, on a thread of its own. Whatever is changed here
/// is written down first, and told to the server when there is one.
public final class Engine: @unchecked Sendable {
    public enum Status: Equatable, Sendable { case off, connecting, busy(String), ready, problem(MailProblem) }
    public enum News: Sendable { case status, changed, arrived([Int]), body(Int), sent, sendProblem(Int) }
    public let account: MailAccount
    private let store: Store, password: () -> String?, tell: (News) -> Void
    private let gate = NSCondition()
    private var isWoken = false, isStopped = false, wantsAll = false, wire: CurlWire?, wanted: [Int] = [], opened: Set<Int> = [], asks: [((Imap) throws -> Void, (MailProblem?) -> Void)] = [], sendingNow: Int?
    private var state = Status.off
    public var status: Status { gate.lock(); defer { gate.unlock() }; return state }
    /// Whole messages are kept for as many days; of older ones only the start.
    public static var days = 120.0

    public init(_ account: MailAccount, _ store: Store, password: @escaping () -> String?, tell: @escaping (News) -> Void) { (self.account, self.store, self.password, self.tell) = (account, store, password, tell) }

    // MARK: From the app, on any thread

    public func start() {
        let t = Thread { [self] in live() }
        (t.name, t.stackSize) = ("mail", 4 << 20)
        t.start()
    }
    public func stop() { gate.lock(); isStopped = true; gate.unlock(); wake() }
    public func wake() { gate.lock(); isWoken = true; wire?.wake(); gate.broadcast(); gate.unlock() }
    /// Looks for new mail everywhere.
    public func refresh() { gate.lock(); wantsAll = true; gate.unlock(); wake() }
    /// Somebody wants to read it now.
    public func want(_ letter: Int) { gate.lock(); wanted.removeAll { $0 == letter }; wanted.append(letter); gate.unlock(); wake() }
    /// Somebody looks at this folder.
    public func open(_ box: Int) { gate.lock(); let isNew = opened.insert(box).inserted; gate.unlock(); if isNew { refresh() } }
    /// Something that needs the server at once.
    public func ask(_ work: @escaping (Imap) throws -> Void, _ done: @escaping (MailProblem?) -> Void) {
        gate.lock()
        let isThere = wire != nil
        if isThere { asks.append((work, done)) }
        gate.unlock()
        if isThere { wake() } else { done(MailProblem(.offline, tr("There is no connection to “\(account.imap.host)”."))) }
    }
    /// Takes a message back that has not gone yet.
    public func takeBack(_ sending: Int) -> Bool { gate.lock(); defer { gate.unlock() }; return sendingNow != sending && store.endSending(sending) }

    // MARK: Living

    private var stopped: Bool { gate.lock(); defer { gate.unlock() }; return isStopped }
    private func set(_ s: Status) { gate.lock(); let isNew = s != state; state = s; gate.unlock(); if isNew { tell(.status) } }
    private func wait(_ seconds: Double) {
        gate.lock()
        let end = Date().addingTimeInterval(seconds)
        while !isWoken, !isStopped, gate.wait(until: end) {}
        isWoken = false
        gate.unlock()
    }
    private func live() {
        var pause = 10.0
        while !stopped {
            var imap: Imap?
            do {
                try sendDue()
                set(.connecting)
                guard let key = password() else { throw MailProblem(.password, tr("The password is missing. Enter it again.")) }
                let w = try CurlWire(account.imap, password: key)
                gate.lock(); wire = w; gate.unlock()
                let i = try Imap(w)
                imap = i
                pause = 10
                try stay(i)
            } catch {
                let p = error as? MailProblem ?? MailProblem(.other, tr("The mail can’t be written to the disk."))
                gate.lock(); wire = nil; let left = asks; asks = []; gate.unlock()
                for a in left { a.1(p) }
                if !stopped { set(.problem(p)) }
                // A wrong password is not tried again and again, or the server locks the account.
                let next = store.sendings(account.id).filter { !$0.isFinal }.map { max(1, $0.after.timeIntervalSinceNow) }.min() ?? 1e9
                if !stopped { wait(min(p.kind == .password ? 3600 : pause, p.kind == .password ? 1e9 : next)) }
                pause = min(pause * 2, 600)
            }
            gate.lock(); wire = nil; gate.unlock()
            imap?.close()
        }
        set(.off)
    }
    private func stay(_ imap: Imap) throws {
        var listed = Date.distantPast, looked = Date.distantPast, isFirst = true
        while !stopped {
            gate.lock()
            let all = wantsAll || Date().timeIntervalSince(looked) > 290
            wantsAll = false; isWoken = false
            gate.unlock()
            try serve(imap)
            if all, Date().timeIntervalSince(listed) > 600 || isFirst { try list(imap); listed = Date() }
            try work(imap)
            try sendDue()
            let boxes = store.boxes(account.id).filter(\.isSelectable)
            if let inbox = boxes.first(where: { $0.role == .inbox }) { try sync(imap, inbox, isFirst: isFirst) }
            if all {
                gate.lock(); let opened = opened; gate.unlock()
                let order: [Role] = [.drafts, .sent, .archive, .none, .trash, .junk, .all]
                for b in boxes.filter({ $0.role != .inbox && ($0.role != .all || opened.contains($0.id)) }).sorted(by: { order.firstIndex(of: $0.role)! < order.firstIndex(of: $1.role)! }) {
                    if stopped { return }
                    do { try sync(imap, b, isFirst: isFirst) } catch let p as MailProblem where p.kind == .refused {}
                    try serve(imap)
                }
                looked = Date()
                isFirst = false
            }
            try bodies(imap)
            set(.ready)
            try work(imap)
            // Something came in while this was going on.
            gate.lock(); let goesOn = isWoken || wantsAll || isStopped; gate.unlock()
            if goesOn { continue }
            if imap.selected != "INBOX" { try imap.select("INBOX") }
            let next = store.sendings(account.id).filter { !$0.isFinal && $0.problem.isEmpty }.map { $0.after.timeIntervalSinceNow }.min() ?? 1e9, time = max(0.5, min(290, next))
            if imap.abilities.contains("IDLE") { _ = try imap.idle(time) } else { wait(min(60, time)); try imap.rest() }
        }
    }
    /// What somebody is waiting for.
    private func serve(_ imap: Imap) throws {
        while true {
            gate.lock()
            let ask = asks.isEmpty ? nil : asks.removeFirst(), letter = ask == nil ? wanted.popLast() : nil
            gate.unlock()
            if let ask {
                do { try ask.0(imap); ask.1(nil) } catch let p as MailProblem { ask.1(p); if p.kind == .offline { throw p } }
            } else if let letter {
                guard let l = store.letter(letter), l.body < 2, l.uid > 0, let b = store.box(l.box) else { tell(.body(letter)); continue }
                if imap.selected != b.path { try imap.select(b.path) }
                try imap.messages([l.uid]) { if let d = $0.data { self.store.setBody(letter, d, isWhole: true) } }
                tell(.body(letter))
            } else { return }
        }
    }
    private func list(_ imap: Imap) throws {
        var boxes = try imap.boxes()
        // A place for what is begun, sent and thrown away has to be there.
        for (role, name) in [(Role.drafts, "Drafts"), (.sent, "Sent"), (.trash, "Trash")] where !boxes.contains(where: { $0.role == role }) {
            let d = boxes.first { $0.role == .inbox }?.delimiter ?? "/"
            do { try imap.create(name) } catch let p as MailProblem where p.kind == .refused { _ = try? imap.create("INBOX" + d + name) }
            boxes = try imap.boxes()
        }
        store.setBoxes(boxes, account.id)
        _ = store.outbox(account.id)
        tell(.changed)
    }

    // MARK: Getting

    private var rounds = 0
    private func sync(_ imap: Imap, _ box: Box, isFirst: Bool) throws {
        rounds += 1
        let s = box.path == imap.selected ? try { try imap.rest(); return try imap.select(box.path) }() : try imap.state(box.path), hasMarks = s.modified > 0 && box.modified > 0
        let isSame = s.validity == box.validity && s.next == box.next && s.messages == store.uids(box.id).count && (hasMarks ? s.modified == box.modified : !isFirst && rounds % 5 != 0)
        if isSame { return }
        if imap.selected != box.path { try imap.select(box.path) }
        if box.validity != 0, s.validity != box.validity { store.forget(store.uids(box.id).values.map(\.id)) }
        let had = store.uids(box.id), there = try imap.ids(), now = Set(there)
        let gone = had.filter { !now.contains($0.key) }.map(\.value.id)
        store.forget(gone)
        let new = there.filter { had[$0] == nil }.sorted(by: >)
        if new.count > 100 { set(.busy(tr("Getting messages…"))) }
        var arrived: [Int] = [], at = 0
        while at < new.count {
            let some = Array(new[at..<min(new.count, at + (at == 0 ? 50 : 200))])
            var got: [Imap.Item] = []
            try imap.heads(some) { got.append($0) }
            store.all {
                for i in got.sorted(by: { $0.uid < $1.uid }) {
                    let r = store.add(Message(i.data ?? Data()), box: box, uid: i.uid, flags: i.flags ?? [], date: i.date, size: i.size, hasFiles: i.hasFiles)
                    if r.isNew, box.role == .inbox, box.next > 0, i.uid >= box.next, i.flags?.contains(.seen) != true { arrived.append(r.id) }
                }
            }
            at += some.count
            tell(.changed)
            if at < new.count { try serve(imap); if stopped { return }; if imap.selected != box.path { try imap.select(box.path) } }
        }
        // What is still to be told to the server is newer than what it says.
        let waiting = Set(store.jobs(account.id).map(\.letter))
        var changes: [(Int, Flags)] = []
        func take(_ i: Imap.Item) { if let k = had[i.uid], let f = i.flags, f != k.flags, !waiting.contains(k.id) { changes.append((k.id, f)) } }
        if hasMarks, s.validity == box.validity { if s.modified != box.modified { try imap.flags(since: box.modified) { take($0) } } } else {
            let known = had.keys.filter(now.contains).sorted(by: >)
            try imap.flags(isFirst ? known : Array(known.prefix(1000))) { take($0) }
        }
        store.all { for (id, f) in changes { store.setFlags(id, f) } }
        store.tidy(box.id)
        store.setState(box.id, s)
        if !gone.isEmpty || !changes.isEmpty || !new.isEmpty { tell(.changed) }
        if !arrived.isEmpty {
            // So that it can be said what they are about.
            try fill(imap, box, arrived.suffix(20).compactMap { id in store.letter(id).map { (id, $0.uid) } }, first: nil)
            tell(.arrived(arrived))
        }
    }
    private func fill(_ imap: Imap, _ box: Box, _ some: [(id: Int, uid: Int)], first: Int?) throws {
        guard !some.isEmpty else { return }
        if imap.selected != box.path { try imap.select(box.path) }
        let by = Dictionary(some.map { ($0.uid, $0.id) }, uniquingKeysWith: { a, _ in a })
        var got = Set<Int>()
        try imap.messages(some.map(\.uid), first: first) { i in if let id = by[i.uid], let d = i.data { self.store.setBody(id, d, isWhole: first == nil); got.insert(id) } }
        // Those that the server does not give are not asked for again and again.
        for (id, _) in some where !got.contains(id) { skipped.insert(id) }
        tell(.changed)
    }
    private var skipped = Set<Int>()
    private func bodies(_ imap: Imap) throws {
        let order: [Role] = [.inbox, .drafts, .sent, .archive, .none, .all], recent = Date().addingTimeInterval(-Self.days * 86400)
        for (body, first, since, size, count) in [(2, nil, recent, 1_500_000, 12), (1, 8000, Date.distantPast, Int.max >> 1, 40)] as [(Int, Int?, Date, Int, Int)] {
            for box in store.boxes(account.id).filter({ $0.isSelectable && order.contains($0.role) }).sorted(by: { order.firstIndex(of: $0.role)! < order.firstIndex(of: $1.role)! }) {
                while !stopped {
                    let some = store.missing(box.id, body: body, since: since, upTo: size, limit: count + skipped.count).filter { !skipped.contains($0.id) }.prefix(count)
                    if some.isEmpty { break }
                    set(.busy(tr("Getting messages…")))
                    try fill(imap, box, Array(some), first: first)
                    try serve(imap)
                    if !store.jobs(account.id).isEmpty { try work(imap) }
                    try sendDue()
                    gate.lock(); let isUrgent = wantsAll; gate.unlock()
                    if isUrgent { return wake() }
                }
            }
        }
    }

    // MARK: Telling

    private func work(_ imap: Imap) throws {
        while !stopped {
            let jobs = store.jobs(account.id)
            guard let first = jobs.first else { return }
            // Those that are alike go together.
            let group = Array(jobs.prefix { $0.kind == first.kind && $0.value.split(separator: "\u{1}", omittingEmptySubsequences: false).dropFirst().elementsEqual(first.value.split(separator: "\u{1}", omittingEmptySubsequences: false).dropFirst()) }.prefix(first.kind == .append ? 1 : 200)), ids = store.begin(group.map(\.id))
            defer { _ = store.begin([]) }
            if ids.isEmpty { continue }
            do {
                try perform(imap, store.jobs(account.id).filter { ids.contains($0.id) })
                store.endJobs(ids)
            } catch let p as MailProblem where p.kind == .refused {
                // What the server does not want is dropped, and things are as it says again.
                store.endJobs(ids)
                for b in store.boxes(account.id) { store.setState(b.id, Imap.State(validity: b.validity, next: b.next, messages: 0, modified: 0)) }
                gate.lock(); wantsAll = true; gate.unlock()
            }
            tell(.changed)
        }
    }
    /// The value of a job: the number there, then where, then what.
    static func value(_ uid: Int, _ box: Box, _ more: String = "") -> String { [String(uid), box.path, String(box.validity), more].joined(separator: "\u{1}") }
    private var given: [Int: Int] = [:]
    private func perform(_ imap: Imap, _ jobs: [Store.Job]) throws {
        guard !jobs.isEmpty else { return }
        let parts = jobs[0].value.split(separator: "\u{1}", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 else { return }
        if jobs[0].kind == .append {
            guard let l = store.letter(jobs[0].letter), l.uid < 0, let d = store.data(l.id) else { return }
            if let uid = try imap.append(d, to: parts[1], flags: l.flags) { store.setUID(l.id, uid) }
            return
        }
        // One without a number there was moved just before. It has one by now, if the server told.
        var uids: [Int: Int] = [:]
        for j in jobs { let n = Int(j.value.prefix { $0 != "\u{1}" }) ?? 0, uid = n > 0 ? n : given[j.letter] ?? store.letter(j.letter)?.uid ?? 0; if uid > 0 { uids[uid] = j.letter } }
        guard !uids.isEmpty else { return }
        let s = try imap.select(parts[1])
        // The numbers mean something else now.
        guard parts[2] == "0" || s.validity == 0 || Int(parts[2]) == s.validity else { return }
        switch jobs[0].kind {
        case .flag, .unflag: try imap.store(Array(uids.keys), Flags(rawValue: Int(parts[3]) ?? 0), isOn: jobs[0].kind == .flag)
        case .erase: try imap.erase(Array(uids.keys))
        case .move: for (from, to) in try imap.move(Array(uids.keys), to: parts[3]) {
            guard let id = uids[from], let l = store.letter(id) else { continue }
            given[id] = to
            // It may have been moved on in the meantime.
            if store.box(l.box)?.path == parts[3] { store.setUID(id, to); given[id] = nil }
        }
        case .append: break
        }
    }
    /// Sends what is due. Being offline is no problem: it goes later.
    private func sendDue() throws {
        for s in store.sendings(account.id) where !s.isFinal && s.after <= Date() && s.problem.isEmpty {
            guard let key = password() else { return }
            gate.lock()
            // Taken back just now.
            let isThere = store.sendings(account.id).contains { $0.id == s.id }
            if isThere { sendingNow = s.id }
            gate.unlock()
            guard isThere else { continue }
            defer { gate.lock(); sendingNow = nil; gate.unlock() }
            guard let data = store.data(s.letter) else { store.endSending(s.id); continue }
            do {
                try Smtp.send(Self.withoutHidden(data), from: s.sender, to: s.recipients, account.smtp, password: key)
            } catch let p as MailProblem {
                if p.kind == .offline { return }
                store.setSending(s.id, problem: p.message, isFinal: true)
                tell(.sendProblem(s.id))
                continue
            }
            store.all {
                store.endSending(s.id)
                if account.keepsSent, let box = store.box(account.id, .sent) { store.move(s.letter, to: box.id); store.addJob(account.id, .append, s.letter, Self.value(0, box)) } else { store.forget([s.letter]) }
                if !s.answers.isEmpty { for l in store.letters(with: s.answers, account.id) where !l.flags.contains(.answered) { store.mark(l, .answered, true, account.id) } }
            }
            tell(.sent)
        }
    }
    /// The line with those who get it in secret does not go out.
    static func withoutHidden(_ data: Data) -> Data {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return data }
        var out: [String] = [], isHidden = false
        for line in String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n") {
            if !(line.hasPrefix(" ") || line.hasPrefix("\t")) { isHidden = line.lowercased().hasPrefix("bcc:") }
            if !isHidden { out.append(line) }
        }
        return Data(out.joined(separator: "\r\n").utf8) + data[end.lowerBound...]
    }
}

/// What the app does with messages: it is seen at once here, and the server hears of it later.
extension Store {
    private func source(_ l: Letter) -> Box? { box(l.box) }
    public func mark(_ l: Letter, _ flag: Flags, _ isOn: Bool, _ account: String) {
        guard l.flags.contains(flag) != isOn, let b = source(l), b.role != .outbox else { return }
        all { setFlags(l.id, isOn ? l.flags.union(flag) : l.flags.subtracting(flag)); addJob(account, isOn ? .flag : .unflag, l.id, Engine.value(max(0, l.uid), b, String(flag.rawValue))) }
    }
    public func move(_ letters: [Letter], to box: Box) {
        all {
            for l in letters where l.box != box.id {
                guard let b = source(l), b.account == box.account, b.role != .outbox else { continue }
                // Two moves that the server knows nothing of become one, or none.
                if let j = waitingMove(l.id) {
                    var p = j.value.components(separatedBy: "\u{1}")
                    if p[1] == box.path { endJobs([j.id]); move(l.id, to: box.id); if let n = Int(p[0]), n > 0 { setUID(l.id, n) }; continue }
                    p[3] = box.path
                    setJob(j.id, p.joined(separator: "\u{1}"))
                } else { addJob(box.account, .move, l.id, Engine.value(max(0, l.uid), b, box.path)) }
                move(l.id, to: box.id)
            }
        }
    }
    /// For good.
    public func erase(_ letters: [Letter]) {
        all {
            for l in letters {
                guard let b = source(l) else { continue }
                if l.uid > 0, b.role != .outbox {
                    // The number has to outlive the message here, so the job belongs to none.
                    addJob(b.account, .erase, 0, Engine.value(l.uid, b))
                } else if let j = waitingMove(l.id) {
                    // It is still where it was before.
                    var p = j.value.components(separatedBy: "\u{1}")
                    p[3] = ""
                    if p[0] != "0" { addJob(b.account, .erase, 0, p.joined(separator: "\u{1}")) }
                }
                forget([l.id])
            }
        }
    }
    /// Keeps a message that was made here.
    @discardableResult public func keep(_ data: Data, in box: Box, flags: Flags, tells: Bool) -> Int? {
        all {
            let m = Message(data)
            let id = add(m, box: box, uid: -Int.random(in: 1 << 40...1 << 50), flags: flags, date: nil, size: data.count, hasFiles: !m.files.isEmpty).id
            guard id > 0 else { return nil }
            move(id, to: box.id)
            setBody(id, data, isWhole: true)
            if tells { addJob(box.account, .append, id, Engine.value(0, box)) }
            return id
        }
    }
}
