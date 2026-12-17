import Foundation
import LarkspurDatabase

/// A folder of mail, as it is known here.
public struct Box: Equatable, Identifiable, Sendable {
    public var id: Int, account: String, path: String, name: String, delimiter: String, role: Role, isSelectable: Bool
    public var validity = 0, next = 0, modified = 0, unread = 0, total = 0
    public var depth: Int { role == .inbox || delimiter.isEmpty ? 0 : path.components(separatedBy: delimiter).count - 1 }
}
/// What is known about a message without reading it.
public struct Letter: Equatable, Identifiable, Sendable {
    public var id: Int, box: Int, uid: Int, messageID: String, thread: Int, subject: String, from: Address, to: String, date: Date, size: Int, flags: Flags, preview: String, hasFiles: Bool
    /// 0: nothing yet, 1: the first words, 2: everything.
    public var body: Int
    public var isRead: Bool { flags.contains(.seen) }
}
/// Messages that belong together.
extension Letter {
    /// One that is in no folder, but for instance in a file.
    public init(_ m: Message, id: Int, size: Int) {
        self.init(id: id, box: 0, uid: 0, messageID: m.id, thread: id, subject: m.subject, from: m.from, to: m.to.map(\.title).joined(separator: ", "), date: m.date ?? Date(), size: size, flags: [.seen], preview: m.preview, hasFiles: !m.files.isEmpty, body: 2)
    }
}

public struct Conversation: Equatable, Identifiable, Sendable {
    /// The newest one.
    public var letter: Letter, count: Int, unread: Int, isFlagged: Bool, hasFiles: Bool, names: [String]
    public var id: Int { letter.thread }
    public init(letter: Letter, count: Int, unread: Int, isFlagged: Bool, hasFiles: Bool, names: [String]) { (self.letter, self.count, self.unread, self.isFlagged, self.hasFiles, self.names) = (letter, count, unread, isFlagged, hasFiles, names) }
}

/// Keeps the mail on this computer.
public final class Store: @unchecked Sendable {
    public let folder: String
    private let db: Database, lock = NSRecursiveLock()

    public init?(_ folder: String) {
        self.folder = folder
        guard (try? FileManager.default.createDirectory(atPath: folder + "/messages", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        // Nobody else on this computer has a look.
        chmod(folder, 0o700)
        let path = folder + "/mail.db"
        guard let db = Database(path) else { return nil }
        chmod(path, 0o600)
        self.db = db
        guard db.script("""
        PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;
        CREATE TABLE IF NOT EXISTS boxes(id INTEGER PRIMARY KEY, account TEXT NOT NULL, path TEXT NOT NULL, name TEXT NOT NULL, delimiter TEXT NOT NULL, role TEXT NOT NULL, selectable INTEGER NOT NULL, validity INTEGER NOT NULL DEFAULT 0, next INTEGER NOT NULL DEFAULT 0, modified INTEGER NOT NULL DEFAULT 0, UNIQUE(account, path));
        CREATE TABLE IF NOT EXISTS letters(id INTEGER PRIMARY KEY, box INTEGER NOT NULL REFERENCES boxes(id), uid INTEGER NOT NULL, messageid TEXT NOT NULL, thread INTEGER NOT NULL, subject TEXT NOT NULL, base TEXT NOT NULL, name TEXT NOT NULL, email TEXT NOT NULL, recipients TEXT NOT NULL, date REAL NOT NULL, size INTEGER NOT NULL, flags INTEGER NOT NULL, preview TEXT NOT NULL DEFAULT '', files INTEGER NOT NULL DEFAULT 0, body INTEGER NOT NULL DEFAULT 0);
        CREATE UNIQUE INDEX IF NOT EXISTS letters_uid ON letters(box, uid);
        CREATE INDEX IF NOT EXISTS letters_date ON letters(box, date);
        CREATE INDEX IF NOT EXISTS letters_thread ON letters(thread);
        CREATE INDEX IF NOT EXISTS letters_messageid ON letters(messageid);
        CREATE INDEX IF NOT EXISTS letters_base ON letters(base, date);
        CREATE TABLE IF NOT EXISTS refs(messageid TEXT NOT NULL, thread INTEGER NOT NULL, account TEXT NOT NULL, PRIMARY KEY(messageid, account)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS jobs(id INTEGER PRIMARY KEY, account TEXT NOT NULL, kind TEXT NOT NULL, letter INTEGER NOT NULL, value TEXT NOT NULL, tries INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE IF NOT EXISTS outbox(id INTEGER PRIMARY KEY, account TEXT NOT NULL, letter INTEGER NOT NULL, sender TEXT NOT NULL, recipients TEXT NOT NULL, answers TEXT NOT NULL, after REAL NOT NULL, problem TEXT NOT NULL DEFAULT '', final INTEGER NOT NULL DEFAULT 0);
        CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(subject, people, body, content='', contentless_delete=1, tokenize='unicode61 remove_diacritics 2');
        CREATE TABLE IF NOT EXISTS senders(email TEXT PRIMARY KEY, category INTEGER NOT NULL DEFAULT 0, vip INTEGER NOT NULL DEFAULT 0, blocked INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS reminders(messageid TEXT NOT NULL, account TEXT NOT NULL, at REAL NOT NULL, PRIMARY KEY(messageid, account)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS muted(thread INTEGER PRIMARY KEY);
        """) else { return nil }
        // Columns that came later.
        var columns = Set<String>()
        db.run("SELECT name FROM pragma_table_info('outbox')") { columns.insert($0.text(0)) }
        if !columns.contains("later") { db.run("ALTER TABLE outbox ADD COLUMN later INTEGER NOT NULL DEFAULT 0") }
        columns = []
        db.run("SELECT name FROM pragma_table_info('letters')") { columns.insert($0.text(0)) }
        if !columns.contains("category") {
            db.run("ALTER TABLE letters ADD COLUMN category INTEGER NOT NULL DEFAULT 0")
            sortOld()
        }
    }
    /// Messages kept before there were categories are sorted by what is known of them.
    private func sortOld() {
        all {
            var found: [(Int, Category)] = []
            db.run("SELECT id, name, email, subject, preview FROM letters") { r in found.append((r.int(0), Category.of(from: Address(name: r.text(1), email: r.text(2)), subject: r.text(3), preview: r.text(4)))) }
            for (id, c) in found { db.run("UPDATE letters SET category=? WHERE id=?", [.int(c.rawValue), .int(id)]) }
        }
    }
    private func locked<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }
    /// Many changes at once, or none of them.
    public func all<T>(_ f: () throws -> T) rethrows -> T {
        try locked {
            db.run("SAVEPOINT s")
            do { let r = try f(); db.run("RELEASE s"); return r } catch { db.run("ROLLBACK TO s"); db.run("RELEASE s"); throw error }
        }
    }

    // MARK: Folders

    public func boxes(_ account: String? = nil) -> [Box] {
        locked {
            var out: [Box] = []
            db.run("SELECT b.id, account, path, b.name, delimiter, role, selectable, validity, next, modified, (SELECT COUNT(*) FROM letters WHERE box=b.id AND flags & 1 = 0 AND flags & 32 = 0), (SELECT COUNT(*) FROM letters WHERE box=b.id) FROM boxes b WHERE ?1 = '' OR account = ?1 ORDER BY path COLLATE NOCASE", [.text(account ?? "")]) { r in
                out.append(Box(id: r.int(0), account: r.text(1), path: r.text(2), name: r.text(3), delimiter: r.text(4), role: Role(rawValue: r.text(5)) ?? .none, isSelectable: r.int(6) == 1, validity: r.int(7), next: r.int(8), modified: r.int(9), unread: r.int(10), total: r.int(11)))
            }
            return out
        }
    }
    public func box(_ id: Int) -> Box? { boxes().first { $0.id == id } }
    /// One that only exists here, such as that for what is to be sent.
    public func box(_ account: String, _ role: Role) -> Box? { boxes(account).first { $0.role == role } }
    public func setBoxes(_ list: [ImapBox], _ account: String) {
        all {
            let old = boxes(account)
            for b in old where b.role != .outbox && !list.contains(where: { $0.path == b.path }) { forget(letters(in: b.id)); db.run("DELETE FROM boxes WHERE id=?", [.int(b.id)]) }
            for b in list {
                db.run("INSERT INTO boxes(account, path, name, delimiter, role, selectable) VALUES(?,?,?,?,?,?) ON CONFLICT(account, path) DO UPDATE SET name=excluded.name, delimiter=excluded.delimiter, role=excluded.role, selectable=excluded.selectable WHERE name<>excluded.name OR role<>excluded.role OR selectable<>excluded.selectable",
                       [.text(account), .text(b.path), .text(b.name), .text(b.delimiter), .text(b.role.rawValue), .int(b.isSelectable ? 1 : 0)])
            }
        }
    }
    public func outbox(_ account: String) -> Int {
        all {
            if let b = box(account, .outbox) { return b.id }
            db.run("INSERT INTO boxes(account, path, name, delimiter, role, selectable) VALUES(?,'\u{1}outbox','Outbox','','outbox',0)", [.text(account)])
            return db.last
        }
    }
    public func setState(_ box: Int, _ s: Imap.State) { locked { _ = db.run("UPDATE boxes SET validity=?, next=?, modified=? WHERE id=?", [.int(s.validity), .int(s.next), .int(s.modified), .int(box)]) } }
    public func removeAccount(_ account: String) {
        all {
            for b in boxes(account) { forget(letters(in: b.id)) }
            for t in ["boxes", "jobs", "outbox", "refs"] { db.run("DELETE FROM \(t) WHERE account=?", [.text(account)]) }
        }
    }

    // MARK: Messages

    private static let columns = "l.id, box, uid, messageid, thread, subject, l.name, email, recipients, date, size, flags, preview, files, body"
    private func letter(_ r: Database.Row) -> Letter {
        Letter(id: r.int(0), box: r.int(1), uid: r.int(2), messageID: r.text(3), thread: r.int(4), subject: r.text(5), from: Address(name: r.text(6), email: r.text(7)), to: r.text(8), date: Date(timeIntervalSince1970: r.real(9)), size: r.int(10), flags: Flags(rawValue: r.int(11)), preview: r.text(12), hasFiles: r.int(13) == 1, body: r.int(14))
    }
    public func letter(_ id: Int) -> Letter? { locked { var out: Letter?; db.run("SELECT \(Self.columns) FROM letters l WHERE l.id=?", [.int(id)]) { out = self.letter($0) }; return out } }
    private func letters(in box: Int) -> [Int] { var out: [Int] = []; db.run("SELECT id FROM letters WHERE box=?", [.int(box)]) { out.append($0.int(0)) }; return out }
    /// By their numbers on the server.
    public func uids(_ box: Int) -> [Int: (id: Int, flags: Flags)] { locked { var out: [Int: (Int, Flags)] = [:]; db.run("SELECT uid, id, flags FROM letters WHERE box=? AND uid>0", [.int(box)]) { out[$0.int(0)] = ($0.int(1), Flags(rawValue: $0.int(2))) }; return out } }
    /// Everything that was said in one conversation, each message once.
    public func conversation(_ thread: Int, preferring box: Int? = nil) -> [Letter] {
        locked {
            var out: [Letter] = [], seen: [String: Int] = [:]
            db.run("SELECT \(Self.columns), b.role FROM letters l JOIN boxes b ON b.id=l.box WHERE thread=? AND flags & 32 = 0 ORDER BY date, l.id", [.int(thread)]) { r in
                let l = self.letter(r), role = Role(rawValue: r.text(15)) ?? .none
                // What was thrown away is only shown where it lies.
                if role == .trash || role == .junk, l.box != box { return }
                if let i = seen[l.messageID], !l.messageID.isEmpty { if l.box == box { out[i] = l }; return }
                seen[l.messageID] = out.count
                out.append(l)
            }
            return out
        }
    }
    public enum Filter: Equatable, Sendable { case all, unread, flagged, files }
    /// The conversations of some folders, the newest first.
    public func conversations(_ boxes: [Int], filter: Filter = .all, words: String = "", category: Category? = nil, onlyVIPs: Bool = false, limit: Int = 100_000) -> [Conversation] {
        guard !boxes.isEmpty else { return [] }
        return locked {
            let set = boxes.map(String.init).joined(separator: ",")
            var rule = "l.box IN (\(set)) AND l.flags & 32 = 0", values: [Database.Value] = []
            if let category { rule += " AND \(Self.category) " + (category == .primary ? "IN (0, 1)" : "= \(category.rawValue)") }  // never shown
            if onlyVIPs { rule += " AND LOWER(l.email) IN (SELECT email FROM senders WHERE vip=1)" }
            switch filter { case .all: break; case .unread: rule += " AND l.flags & 1 = 0"; case .flagged: rule += " AND l.flags & 2 = 2"; case .files: rule += " AND l.files = 1" }
            if !words.allSatisfy(\.isWhitespace) {
                guard let q = Self.query(words) else { return [] }
                rule += " AND l.id IN (SELECT rowid FROM words WHERE words MATCH ?)"
                values.append(.text(q))
            }
            var order: [Int] = [], by: [Int: Conversation] = [:], seen = Set<String>()
            db.run("SELECT \(Self.columns) FROM letters l WHERE \(rule) ORDER BY date DESC, l.id DESC LIMIT \(limit)", values) { r in
                let l = self.letter(r), name = l.from.name.isEmpty ? l.from.email : l.from.name
                if !l.messageID.isEmpty, !seen.insert(l.messageID).inserted { return }
                if var c = by[l.thread] {
                    c.count += 1
                    if !l.isRead { c.unread += 1 }
                    if l.flags.contains(.flagged) { c.isFlagged = true }
                    if l.hasFiles { c.hasFiles = true }
                    if !c.names.contains(name) { c.names.append(name) }
                    by[l.thread] = c
                } else {
                    order.append(l.thread)
                    by[l.thread] = Conversation(letter: l, count: 1, unread: l.isRead ? 0 : 1, isFlagged: l.flags.contains(.flagged), hasFiles: l.hasFiles, names: [name])
                }
            }
            // What was said in other folders belongs to it as well, such as one's own answers.
            for (start, part) in order.indexed(by: 400) where start < 2000 && words.isEmpty {
                db.run("SELECT l.thread, COUNT(DISTINCT CASE WHEN l.messageid='' THEN l.id ELSE l.messageid END) FROM letters l JOIN boxes b ON b.id=l.box WHERE l.thread IN (\(part.map(String.init).joined(separator: ","))) AND l.flags & 32 = 0 AND (b.role NOT IN ('trash','junk') OR b.id IN (\(set))) GROUP BY l.thread") { r in let t = r.int(0), n = r.int(1); if let old = by[t]?.count, n > old { by[t]!.count = n } }
            }
            return order.map { by[$0]! }
        }
    }
    /// What the user chose for a sender comes before what the message says.
    private static let category = "COALESCE((SELECT NULLIF(s.category, 0) FROM senders s WHERE s.email=LOWER(l.email)), l.category)"
    /// Unread messages in each category of some folders.
    public func unread(byCategory boxes: [Int]) -> [Category: Int] {
        guard !boxes.isEmpty else { return [:] }
        return locked {
            var out: [Category: Int] = [:]
            db.run("SELECT \(Self.category) c, COUNT(*) FROM letters l WHERE l.box IN (\(boxes.map(String.init).joined(separator: ","))) AND l.flags & 1 = 0 AND l.flags & 32 = 0 GROUP BY c") { r in out[Category(rawValue: r.int(0)) ?? .primary, default: 0] += r.int(1) }
            return out
        }
    }
    public func category(of l: Letter) -> Category {
        locked { var out = Category.primary; db.run("SELECT \(Self.category) FROM letters l WHERE l.id=?", [.int(l.id)]) { out = Category(rawValue: $0.int(0)) ?? .primary }; return out }
    }

    // MARK: Senders

    public struct Sender: Equatable, Sendable { public var category: Category?, isVIP = false, isBlocked = false; public init() {} }
    public func sender(_ email: String) -> Sender {
        locked {
            var out = Sender()
            db.run("SELECT category, vip, blocked FROM senders WHERE email=?", [.text(email.lowercased())]) { r in (out.category, out.isVIP, out.isBlocked) = (Category(rawValue: r.int(0)), r.int(1) == 1, r.int(2) == 1) }
            return out
        }
    }
    public func setSender(_ email: String, _ edit: (inout Sender) -> Void) {
        locked {
            var s = sender(email)
            edit(&s)
            if s == Sender() { db.run("DELETE FROM senders WHERE email=?", [.text(email.lowercased())]); return }
            db.run("INSERT OR REPLACE INTO senders(email, category, vip, blocked) VALUES(?,?,?,?)", [.text(email.lowercased()), .int(s.category?.rawValue ?? 0), .int(s.isVIP ? 1 : 0), .int(s.isBlocked ? 1 : 0)])
        }
    }
    /// The addresses of those who are important, or blocked.
    public func senders(vip: Bool) -> [String] { locked { var out: [String] = []; db.run("SELECT email FROM senders WHERE \(vip ? "vip" : "blocked")=1 ORDER BY email") { out.append($0.text(0)) }; return out } }

    // MARK: Coming back later

    public struct Reminder: Equatable, Sendable { public var messageID: String, account: String, at: Date; public init(messageID: String, account: String, at: Date) { (self.messageID, self.account, self.at) = (messageID, account, at) } }
    public func remind(_ messageID: String, _ account: String, at: Date?) {
        locked {
            if let at { _ = db.run("INSERT OR REPLACE INTO reminders(messageid, account, at) VALUES(?,?,?)", [.text(messageID), .text(account), .real(at.timeIntervalSince1970)]) }
            else { _ = db.run("DELETE FROM reminders WHERE messageid=? AND account=?", [.text(messageID), .text(account)]) }
        }
    }
    public func reminders() -> [Reminder] { locked { var out: [Reminder] = []; db.run("SELECT messageid, account, at FROM reminders ORDER BY at") { out.append(Reminder(messageID: $0.text(0), account: $0.text(1), at: Date(timeIntervalSince1970: $0.real(2)))) }; return out } }
    public func mute(_ thread: Int, _ isOn: Bool) { locked { _ = isOn ? db.run("INSERT OR IGNORE INTO muted(thread) VALUES(?)", [.int(thread)]) : db.run("DELETE FROM muted WHERE thread=?", [.int(thread)]) } }
    public func isMuted(_ thread: Int) -> Bool { locked { var n = 0; db.run("SELECT COUNT(*) FROM muted WHERE thread=?", [.int(thread)]) { n = $0.int(0) }; return n > 0 } }
    /// The newest message in each conversation of some folders that has none from anybody else after it, sent between two dates.
    public func unanswered(sent boxes: [Int], from: Date, to: Date) -> [Letter] {
        guard !boxes.isEmpty else { return [] }
        return locked {
            var out: [Letter] = []
            db.run("SELECT \(Self.columns) FROM letters l WHERE l.box IN (\(boxes.map(String.init).joined(separator: ","))) AND l.flags & 32 = 0 AND date BETWEEN ? AND ? AND NOT EXISTS (SELECT 1 FROM letters o WHERE o.thread=l.thread AND o.date>l.date AND o.flags & 32 = 0) ORDER BY date DESC LIMIT 200", [.real(from.timeIntervalSince1970), .real(to.timeIntervalSince1970)]) { out.append(self.letter($0)) }
            return out.filter { !$0.to.isEmpty }
        }
    }

    /// All of the words, the last one perhaps only begun. `from:jane` and `subject:x` look in one place.
    static func query(_ text: String) -> String? {
        let parts = text.split(whereSeparator: \.isWhitespace).prefix(12).compactMap { w -> String? in
            var w = String(w), column = ""
            for (name, c) in [("from:", "people : "), ("to:", "people : "), ("subject:", "subject : ")] where w.lowercased().hasPrefix(name) { w = String(w.dropFirst(name.count)); column = c }
            let clean = w.replacingOccurrences(of: "\"", with: "")
            return clean.contains { $0.isLetter || $0.isNumber } ? column + "\"\(clean)\"*" : nil
        }
        return parts.isEmpty ? nil : parts.joined(separator: " AND ")
    }

    /// Finds the conversation that a message belongs to, and joins those that it connects.
    private func thread(_ account: String, _ id: String, _ references: [String], _ base: String, _ isAnswer: Bool, _ date: Double) -> Int {
        var found: [Int] = []
        for r in [id] + references where !r.isEmpty { db.run("SELECT thread FROM refs WHERE messageid=? AND account=?", [.text(r), .text(account)]) { let t = $0.int(0); if !found.contains(t) { found.append(t) } } }
        // Some programs forget to say what they answer.
        if found.isEmpty, references.isEmpty, isAnswer, base.count > 3 {
            db.run("SELECT thread FROM letters l JOIN boxes b ON b.id=l.box WHERE base=? AND account=? AND date BETWEEN ? AND ? ORDER BY date DESC LIMIT 1", [.text(base), .text(account), .real(date - 45 * 86400), .real(date + 86400)]) { found.append($0.int(0)) }
        }
        let t: Int
        if let f = found.min() { t = f } else { var top = 0; db.run("SELECT MAX(m) FROM (SELECT MAX(thread) m FROM letters UNION ALL SELECT MAX(thread) FROM refs)") { top = $0.int(0) }; t = top + 1 }
        for o in found where o != t {
            db.run("UPDATE letters SET thread=? WHERE thread=?", [.int(t), .int(o)]); db.run("UPDATE refs SET thread=? WHERE thread=?", [.int(t), .int(o)])
            db.run("UPDATE OR IGNORE muted SET thread=? WHERE thread=?", [.int(t), .int(o)]); db.run("DELETE FROM muted WHERE thread=?", [.int(o)])
        }
        for r in [id] + references where !r.isEmpty { db.run("INSERT OR REPLACE INTO refs(messageid, thread, account) VALUES(?,?,?)", [.text(r), .int(t), .text(account)]) }
        return t
    }
    /// Returns its number here, and whether it was not there before.
    @discardableResult public func add(_ m: Message, box: Box, uid: Int, flags: Flags, date: Date?, size: Int, hasFiles: Bool) -> (id: Int, isNew: Bool) {
        all {
            let id = m.id, sent = m.date ?? date ?? Date(timeIntervalSince1970: 0)
            // One that says it comes from the future would stay on top for ever.
            let when = min(sent, (date ?? sent).addingTimeInterval(86400)).timeIntervalSince1970
            // Moved here a moment ago, before the server gave it a number.
            if uid > 0, !id.isEmpty {
                var known: Int?
                db.run("SELECT id FROM letters WHERE box=? AND uid<0 AND messageid=? LIMIT 1", [.int(box.id), .text(id)]) { known = $0.int(0) }
                if let known { db.run("UPDATE letters SET uid=?, flags=? WHERE id=?", [.int(uid), .int(flags.rawValue), .int(known)]); return (known, false) }
            }
            let base = Subject.base(m.subject).lowercased()
            let t = thread(box.account, id, m.references, base, Subject.isAnswer(m.subject), when)
            let to = (m.to + m.cc).map(\.title).joined(separator: ", ")
            let category = Category.of(from: m.from, subject: m.subject, heads: m.head)
            guard db.run("INSERT INTO letters(box, uid, messageid, thread, subject, base, name, email, recipients, date, size, flags, files, category) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                   [.int(box.id), .int(uid), .text(id), .int(t), .text(m.subject), .text(base), .text(m.from.name), .text(m.from.email), .text(String(to.prefix(500))), .real(when), .int(size), .int(flags.rawValue), .int(hasFiles ? 1 : 0), .int(category.rawValue)]) else { return (0, false) }
            let n = db.last
            db.run("INSERT INTO words(rowid, subject, people, body) VALUES(?,?,?,'')", [.int(n), .text(m.subject), .text(Self.people(m))])
            return (n, true)
        }
    }
    private static func people(_ m: Message) -> String { String((([m.from] + m.to + m.cc + m.bcc).map { $0.name + " " + $0.email }).joined(separator: " ").prefix(4000)) }
    /// The whole message, or the start of it.
    public func setBody(_ id: Int, _ data: Data, isWhole: Bool) {
        let m = Message(data), text = m.text, preview = m.preview, hasFiles = isWhole ? !m.files.isEmpty : nil
        if isWhole { guard write(id, data) else { return } }
        all {
            var old = -1
            db.run("SELECT body FROM letters WHERE id=?", [.int(id)]) { old = $0.int(0) }
            // It may be gone by now.
            guard old >= 0 else { try? FileManager.default.removeItem(atPath: path(id)); return }
            if old == 2, !isWhole { return }
            db.run("UPDATE letters SET preview=?, body=?, files=COALESCE(?, files) WHERE id=?", [.text(preview), .int(isWhole ? 2 : 1), hasFiles.map { .int($0 ? 1 : 0) } ?? .null, .int(id)])
            db.run("DELETE FROM words WHERE rowid=?", [.int(id)])
            db.run("INSERT INTO words(rowid, subject, people, body) VALUES(?,?,?,?)", [.int(id), .text(m.subject), .text(Self.people(m)), .text(String(text.prefix(200_000)))])
        }
    }
    private func path(_ id: Int) -> String { folder + "/messages/\(id / 1000)/\(id).eml" }
    private func write(_ id: Int, _ data: Data) -> Bool {
        let p = path(id)
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard FileManager.default.createFile(atPath: p + ".new", contents: data, attributes: [.posixPermissions: 0o600]), rename(p + ".new", p) == 0 else { unlink(p + ".new"); return false }
        return true
    }
    /// Where it lies, for programs that take messages as files.
    public func file(_ id: Int) -> String { path(id) }
    public func data(_ id: Int) -> Data? { FileManager.default.contents(atPath: path(id)) }
    public func message(_ id: Int) -> Message? { data(id).map(Message.init) }
    /// Those without everything: the newest first.
    public func missing(_ box: Int, body: Int, since: Date, upTo size: Int, limit: Int) -> [(id: Int, uid: Int)] {
        locked { var out: [(Int, Int)] = []; db.run("SELECT id, uid FROM letters WHERE box=? AND uid>0 AND body<? AND date>=? AND size<=? ORDER BY date DESC LIMIT ?", [.int(box), .int(body), .real(since.timeIntervalSince1970), .int(size), .int(limit)]) { out.append(($0.int(0), $0.int(1))) }; return out }
    }
    public func setFlags(_ id: Int, _ flags: Flags) { locked { _ = db.run("UPDATE letters SET flags=? WHERE id=? AND flags<>?", [.int(flags.rawValue), .int(id), .int(flags.rawValue)]) } }
    /// What was moved here, and came from the server by itself as well.
    func tidy(_ box: Int) { locked { var out: [Int] = []; db.run("SELECT id FROM letters WHERE box=? AND uid<0 AND id NOT IN (SELECT letter FROM jobs) AND id NOT IN (SELECT letter FROM outbox)", [.int(box)]) { out.append($0.int(0)) }; forget(out) } }
    public func setUID(_ id: Int, _ uid: Int) {
        all {
            // It came by itself in the meantime.
            db.run("SELECT id FROM letters WHERE box=(SELECT box FROM letters WHERE id=?1) AND uid=?2 AND id<>?1", [.int(id), .int(uid)]) { r in let o = r.int(0); self.forget([o]) }
            db.run("UPDATE letters SET uid=? WHERE id=?", [.int(uid), .int(id)])
        }
    }
    /// Puts it into another folder, with a number that only counts here until the server gives one.
    public func move(_ id: Int, to box: Int) { locked { _ = db.run("UPDATE letters SET box=?, uid=-id WHERE id=?", [.int(box), .int(id)]) } }
    public func forget(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        all {
            for id in ids {
                db.run("DELETE FROM words WHERE rowid=?", [.int(id)]); db.run("DELETE FROM letters WHERE id=?", [.int(id)]); db.run("DELETE FROM jobs WHERE letter=?", [.int(id)]); db.run("DELETE FROM outbox WHERE letter=?", [.int(id)])
                unlink(path(id))
            }
        }
    }
    /// For completing names: who was written to, and who wrote.
    public func people(_ begin: String, limit: Int = 8) -> [Address] {
        let b = begin.lowercased().replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "\\_")
        guard !b.isEmpty else { return [] }
        return locked {
            var out: [Address] = []
            db.run("SELECT name, email, COUNT(*) c FROM letters WHERE (email LIKE ?1 ESCAPE '\\' OR name LIKE ?1 ESCAPE '\\' OR name LIKE ?2 ESCAPE '\\') AND email NOT LIKE '%no-reply%' AND email NOT LIKE '%noreply%' GROUP BY LOWER(email) ORDER BY c DESC LIMIT ?3", [.text(b + "%"), .text("% " + b + "%"), .int(limit)]) { out.append(Address(name: $0.text(0), email: $0.text(1))) }
            return out
        }
    }

    // MARK: What the server has yet to hear

    public struct Job: Equatable, Sendable { public enum Kind: String, Sendable { case flag, unflag, move, erase, append }; public var id: Int, kind: Kind, letter: Int, value: String, tries: Int }
    public func addJob(_ account: String, _ kind: Job.Kind, _ letter: Int, _ value: String = "") { locked { _ = db.run("INSERT INTO jobs(account, kind, letter, value) VALUES(?,?,?,?)", [.text(account), .text(kind.rawValue), .int(letter), .text(value)]) } }
    public func jobs(_ account: String) -> [Job] { locked { var out: [Job] = []; db.run("SELECT id, kind, letter, value, tries FROM jobs WHERE account=? ORDER BY id LIMIT 2000", [.text(account)]) { r in if let k = Job.Kind(rawValue: r.text(1)) { out.append(Job(id: r.int(0), kind: k, letter: r.int(2), value: r.text(3), tries: r.int(4))) } }; return out } }
    /// Those that the server hears of right now can't be changed any more.
    var busy = Set<Int>()
    func begin(_ ids: [Int]) -> [Int] { locked { let there = ids.filter { i in var n = 0; db.run("SELECT COUNT(*) FROM jobs WHERE id=?", [.int(i)]) { n = $0.int(0) }; return n > 0 }; busy = Set(there); return there } }
    /// A move that the server has not heard of.
    func waitingMove(_ letter: Int) -> Job? { locked { var out: Job?; db.run("SELECT id, value FROM jobs WHERE letter=? AND kind='move' ORDER BY id DESC LIMIT 1", [.int(letter)]) { r in if !self.busy.contains(r.int(0)) { out = Job(id: r.int(0), kind: .move, letter: letter, value: r.text(1), tries: 0) } }; return out } }
    func setJob(_ id: Int, _ value: String) { locked { _ = db.run("UPDATE jobs SET value=? WHERE id=?", [.text(value), .int(id)]) } }
    public func endJobs(_ ids: [Int]) { all { for i in ids { db.run("DELETE FROM jobs WHERE id=?", [.int(i)]) } } }
    public func triedJobs(_ ids: [Int]) { all { for i in ids { db.run("UPDATE jobs SET tries=tries+1 WHERE id=?", [.int(i)]) } } }

    /// `isLater`: sent at a time that was chosen, not after the moment in which it can be taken back.
    public struct Sending: Equatable, Sendable { public var id: Int, letter: Int, sender: String, recipients: [String], answers: String, after: Date, problem: String, isFinal: Bool, isLater = false }
    public func send(_ account: String, letter: Int, from: String, to: [String], answers: String, after: Date, isLater: Bool = false) { locked { _ = db.run("INSERT INTO outbox(account, letter, sender, recipients, answers, after, later) VALUES(?,?,?,?,?,?,?)", [.text(account), .int(letter), .text(from), .text(to.joined(separator: "\n")), .text(answers), .real(after.timeIntervalSince1970), .int(isLater ? 1 : 0)]) } }
    public func sendings(_ account: String) -> [Sending] { locked { var out: [Sending] = []; db.run("SELECT id, letter, sender, recipients, answers, after, problem, final, later FROM outbox WHERE account=? ORDER BY id", [.text(account)]) { r in out.append(Sending(id: r.int(0), letter: r.int(1), sender: r.text(2), recipients: r.text(3).components(separatedBy: "\n"), answers: r.text(4), after: Date(timeIntervalSince1970: r.real(5)), problem: r.text(6), isFinal: r.int(7) == 1, isLater: r.int(8) == 1)) }; return out } }
    /// Sends one that waits for its time now.
    public func sendNow(_ id: Int) { locked { _ = db.run("UPDATE outbox SET after=?, later=0 WHERE id=?", [.real(Date().timeIntervalSince1970), .int(id)]) } }
    public func setSending(_ id: Int, problem: String, isFinal: Bool) { locked { _ = db.run("UPDATE outbox SET problem=?, final=? WHERE id=?", [.text(problem), .int(isFinal ? 1 : 0), .int(id)]) } }
    @discardableResult public func endSending(_ id: Int) -> Bool { locked { db.run("DELETE FROM outbox WHERE id=?", [.int(id)]); return db.changes > 0 } }
    public func letters(with messageID: String, _ account: String) -> [Letter] { locked { var out: [Letter] = []; db.run("SELECT \(Self.columns) FROM letters l JOIN boxes b ON b.id=l.box WHERE messageid=? AND account=?", [.text(messageID), .text(account)]) { out.append(self.letter($0)) }; return out } }
}

private extension Array {
    func indexed(by n: Int) -> [(Int, ArraySlice<Element>)] { stride(from: 0, to: count, by: n).map { ($0, self[$0..<Swift.min($0 + n, count)]) } }
}
