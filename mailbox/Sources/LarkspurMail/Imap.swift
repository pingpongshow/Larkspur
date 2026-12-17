import Foundation
import LarkspurLanguage

/// What a server says, read into pieces.
public indirect enum ImapValue: Equatable, Sendable {
    case word(String), text(Data), list([ImapValue]), none
    var string: String? { switch self { case .word(let s): s; case .text(let d): String(decoding: d, as: UTF8.self); default: nil } }
    var data: Data? { switch self { case .word(let s): Data(s.utf8); case .text(let d): d; default: nil } }
    var items: [ImapValue] { if case .list(let l) = self { l } else { [] } }
    var number: Int? { if case .word(let s) = self { Int(s) } else { nil } }
    func isWord(_ w: String) -> Bool { if case .word(let s) = self { s.uppercased() == w } else { false } }
}

/// A folder of mail on a server.
public struct ImapBox: Equatable, Sendable { public var path: String, name: String, delimiter: String, role: Role, isSelectable: Bool }
/// What a folder is for.
public enum Role: String, Codable, Sendable, CaseIterable { case inbox, drafts, sent, archive, junk, trash, all, outbox, none }

public struct Flags: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let seen = Flags(rawValue: 1), flagged = Flags(rawValue: 2), answered = Flags(rawValue: 4), draft = Flags(rawValue: 8), forwarded = Flags(rawValue: 16), deleted = Flags(rawValue: 32)
    static let names: [(Flags, String)] = [(.seen, "\\Seen"), (.flagged, "\\Flagged"), (.answered, "\\Answered"), (.draft, "\\Draft"), (.forwarded, "$Forwarded"), (.deleted, "\\Deleted")]
    init(_ list: [ImapValue]) { self = list.reduce(into: []) { out, v in if let s = v.string?.lowercased() { for (f, n) in Self.names where n.lowercased() == s { out.insert(f) } } } }
    var names: [String] { Self.names.filter { contains($0.0) }.map(\.1) }
}

/// Speaks with a server that keeps mail (RFC 3501 and what came after it).
public final class Imap {
    private let wire: Wire
    private var buffer = [UInt8](), at = 0, count = 0
    public private(set) var abilities: Set<String> = []
    public private(set) var selected: String?
    /// Nothing bigger is taken in one piece.
    static let largest = 80_000_000

    public init(_ wire: Wire) throws {
        self.wire = wire
        for line in try run("CAPABILITY").lines where line.first?.isWord("CAPABILITY") == true { abilities = Set(line.dropFirst().compactMap { $0.string?.uppercased() }) }
    }

    // MARK: Reading

    private func more(_ seconds: Double = 90) throws {
        if at > 1 << 20 { buffer.removeFirst(at); at = 0 }
        guard let d = try wire.receive(within: seconds) else { throw MailProblem(.offline, tr("The server does not answer.")) }
        buffer += d
    }
    private func line() throws -> Range<Int> {
        var from = at
        while true {
            if let end = buffer[from...].firstIndex(of: 10) { defer { at = end + 1 }; return at..<(end > at && buffer[end - 1] == 13 ? end - 1 : end) }
            from = max(at, buffer.count)
            guard buffer.count - at < Self.largest else { throw MailProblem(.other, tr("The server’s answer makes no sense.")) }
            let had = at
            try more()
            from -= had - at
        }
    }
    /// One answer, with all that was promised in it.
    private func answer() throws -> [ImapValue] {
        var stack: [[ImapValue]] = [[]]
        while true {
            let r = try line()
            var i = r.lowerBound, literal: Int?
            while i < r.upperBound {
                let c = buffer[i]
                switch c {
                case 0x20: i += 1
                case 0x28: guard stack.count < 60 else { throw MailProblem(.other, tr("The server’s answer makes no sense.")) }; stack.append([]); i += 1
                case 0x29: if stack.count > 1 { let l = stack.removeLast(); stack[stack.count - 1].append(.list(l)) }; i += 1
                case 0x22:
                    var t = Data(); i += 1
                    while i < r.upperBound, buffer[i] != 0x22 { if buffer[i] == 0x5c, i + 1 < r.upperBound { i += 1 }; t.append(buffer[i]); i += 1 }
                    i += 1
                    stack[stack.count - 1].append(.text(t))
                case 0x7b where r.upperBound > i + 2 && buffer[r.upperBound - 1] == 0x7d && Int(String(decoding: buffer[(i + 1)..<(r.upperBound - 1)], as: UTF8.self)) != nil:
                    literal = Int(String(decoding: buffer[(i + 1)..<(r.upperBound - 1)], as: UTF8.self)); i = r.upperBound
                default:
                    // Words such as BODY[HEADER.FIELDS (DATE FROM)] hold brackets and space.
                    let s = i
                    var depth = 0
                    while i < r.upperBound {
                        let b = buffer[i]
                        if b == 0x5b { depth += 1 } else if b == 0x5d { depth -= 1 } else if depth <= 0, b == 0x20 || b == 0x28 || b == 0x29 { break }
                        i += 1
                    }
                    let w = String(decoding: buffer[s..<i], as: UTF8.self)
                    stack[stack.count - 1].append(w.uppercased() == "NIL" ? .none : .word(w))
                }
            }
            guard let n = literal else { break }
            guard n >= 0, n <= Self.largest else { throw MailProblem(.other, tr("The server’s answer is too big.")) }
            while buffer.count - at < n { try more() }
            stack[stack.count - 1].append(.text(Data(buffer[at..<at + n])))
            at += n
        }
        while stack.count > 1 { let l = stack.removeLast(); stack[stack.count - 1].append(.list(l)) }
        return stack[0]
    }

    // MARK: Asking

    enum Piece { case plain(String), text(String), data(Data) }
    struct Answer { var lines: [[ImapValue]] = [], status = "" }
    @discardableResult func run(_ words: String, _ each: (([ImapValue]) throws -> Void)? = nil) throws -> Answer { try run([.plain(words)], each) }
    @discardableResult func run(_ pieces: [Piece], _ each: (([ImapValue]) throws -> Void)? = nil) throws -> Answer {
        count += 1
        let tag = "L\(count)"
        var out = Data((tag + " ").utf8), result = Answer()
        func take(_ a: [ImapValue]) throws -> Bool {
            guard let first = a.first?.string else { return false }
            if first == "*" {
                let rest = Array(a.dropFirst())
                if rest.first?.isWord("BYE") == true { throw MailProblem(.offline, tr("The server ended the connection.")) }
                note(rest)
                if let each { try each(rest) } else { result.lines.append(rest) }
                return false
            }
            guard first == tag else { return false }
            let words = a.dropFirst(2).compactMap(\.string).joined(separator: " ")
            guard a.count > 1, a[1].isWord("OK") else {
                let said = words.hasPrefix("[") ? words.split(separator: "]", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? words : words
                throw MailProblem(words.uppercased().hasPrefix("[AUTH") ? .password : .refused, tr("The server says: \(said)"))
            }
            result.status = words
            return true
        }
        for p in pieces {
            switch p {
            case .plain(let s): out += Data(s.utf8)
            case .text(let s) where s.utf8.allSatisfy { $0 >= 0x20 && $0 < 0x7f }: out += Data(("\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"").utf8)
            case .text, .data:
                let d: Data = { if case .data(let d) = p { return d }; if case .text(let s) = p { return Data(s.utf8) }; return Data() }()
                out += Data("{\(d.count)}\r\n".utf8)
                try wire.send(out)
                // It says when it is ready for the rest.
                while true { let a = try answer(); if a.first?.string == "+" { break }; if try take(a) { throw MailProblem(.refused, tr("The server’s answer makes no sense.")) } }
                out = d
            }
        }
        out += Data("\r\n".utf8)
        try wire.send(out)
        while try !take(answer()) {}
        return result
    }
    /// Told between other things.
    public private(set) var exists = 0
    private func note(_ a: [ImapValue]) { if a.count == 2, a[1].isWord("EXISTS"), let n = a[0].number { exists = n } }

    // MARK: Folders

    public func boxes() throws -> [ImapBox] {
        var out: [ImapBox] = []
        let isGmail = abilities.contains("X-GM-EXT-1")
        try run(abilities.contains("SPECIAL-USE") && !isGmail ? "LIST \"\" \"*\" RETURN (SPECIAL-USE)" : "LIST \"\" \"*\"") { a in
            guard a.count >= 4, a[0].isWord("LIST"), let raw = a[3].string else { return }
            let marks = Set(a[1].items.compactMap { $0.string?.lowercased() }), d = a[2].string ?? ""
            let path = raw.uppercased() == "INBOX" ? "INBOX" : raw, parts = d.isEmpty ? [path] : path.components(separatedBy: d)
            let role: Role = path == "INBOX" ? .inbox : marks.contains("\\drafts") ? .drafts : marks.contains("\\sent") ? .sent : marks.contains("\\trash") ? .trash : marks.contains("\\junk") ? .junk : marks.contains("\\archive") ? .archive : marks.contains("\\all") ? .all : .none
            out.append(ImapBox(path: path, name: UTF7.decode(parts.last ?? path), delimiter: d, role: role, isSelectable: !marks.contains("\\noselect") && !marks.contains("\\nonexistent")))
        }
        // Servers that do not say what is what are known by the names.
        let names: [(Role, Set<String>)] = [(.drafts, ["drafts", "draft", "entwürfe", "brouillons", "borradores", "bozze", "concepten"]), (.sent, ["sent", "sent items", "sent messages", "sent mail", "gesendet", "gesendete objekte", "envoyés", "enviados", "inviata", "verzonden"]),
            (.trash, ["trash", "deleted items", "deleted messages", "bin", "papierkorb", "gelöscht", "gelöschte objekte", "corbeille", "papelera", "cestino", "prullenbak"]), (.junk, ["junk", "spam", "junk e-mail", "junk email", "bulk mail", "unerwünscht", "pourriel", "correo no deseado"]), (.archive, ["archive", "archives", "archiv", "archivio", "archief"])]
        for (role, all) in names where !out.contains(where: { $0.role == role }) {
            if let i = out.firstIndex(where: { $0.role == .none && $0.isSelectable && all.contains($0.name.lowercased()) && $0.path.components(separatedBy: $0.delimiter).count <= 2 }) { out[i].role = role }
        }
        return out
    }
    public struct State: Equatable, Sendable { public var validity = 0, next = 0, messages = 0, modified = 0 }
    public func state(_ path: String) throws -> State {
        var s = State()
        try run([.plain("STATUS "), .text(path), .plain(" (MESSAGES UIDNEXT UIDVALIDITY\(abilities.contains("CONDSTORE") ? " HIGHESTMODSEQ" : ""))")]) { a in
            guard a.first?.isWord("STATUS") == true, let l = a.last?.items else { return }
            for i in stride(from: 0, to: l.count - 1, by: 2) {
                let n = l[i + 1].number ?? 0
                switch l[i].string?.uppercased() { case "MESSAGES": s.messages = n; case "UIDNEXT": s.next = n; case "UIDVALIDITY": s.validity = n; case "HIGHESTMODSEQ": s.modified = n; default: break }
            }
        }
        return s
    }
    @discardableResult public func select(_ path: String) throws -> State {
        var s = State()
        selected = nil
        try run([.plain("SELECT "), .text(path), .plain(abilities.contains("CONDSTORE") ? " (CONDSTORE)" : "")]) { a in
            if a.count >= 2, a[1].isWord("EXISTS") { s.messages = a[0].number ?? 0 }
            guard a.first?.isWord("OK") == true, let w = a.dropFirst().first?.string?.uppercased(), w.hasPrefix("[") else { return }
            let parts = w.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: " ")
            guard parts.count >= 2, let n = Int(parts[1]) else { return }
            switch parts[0] { case "UIDVALIDITY": s.validity = n; case "UIDNEXT": s.next = n; case "HIGHESTMODSEQ": s.modified = n; default: break }
        }
        selected = path
        return s
    }
    public func create(_ path: String) throws { try run([.plain("CREATE "), .text(path)]); _ = try? run([.plain("SUBSCRIBE "), .text(path)]) }
    public func rename(_ path: String, to new: String) throws { try run([.plain("RENAME "), .text(path), .plain(" "), .text(new)]); if selected == path { selected = nil } }
    public func remove(_ path: String) throws { if selected == path { selected = nil; _ = try? run("UNSELECT") }; try run([.plain("DELETE "), .text(path)]) }

    // MARK: Messages of the folder that is selected

    public func ids() throws -> [Int] {
        var out: [Int] = []
        try run("UID SEARCH ALL") { a in if a.first?.isWord("SEARCH") == true { out += a.dropFirst().compactMap(\.number) } }
        return out
    }
    public struct Item: Sendable { public var uid = 0, flags: Flags?, date: Date?, size = 0, data: Data?, hasFiles = false, modified = 0 }
    /// Several numbers as short as they can be said.
    static func set(_ ids: [Int]) -> String {
        var out: [String] = [], s = ids.sorted()[...]
        while let a = s.popFirst() { var b = a; while let n = s.first, n <= b + 1 { b = n; s.removeFirst() }; out.append(a == b ? "\(a)" : "\(a):\(b)") }
        return out.joined(separator: ",")
    }
    private func fetch(_ ids: String, _ what: String, since: Int? = nil, _ each: @escaping (Item) throws -> Void) throws {
        try run("UID FETCH \(ids) \(what)\(since.map { " (CHANGEDSINCE \($0))" } ?? "")") { a in
            guard a.count >= 3, a[1].isWord("FETCH") else { return }
            let l = a[2].items
            var item = Item()
            for i in stride(from: 0, to: l.count - 1, by: 2) {
                guard let name = l[i].string?.uppercased() else { continue }
                switch name {
                case "UID": item.uid = l[i + 1].number ?? 0
                case "FLAGS": item.flags = Flags(l[i + 1].items)
                case "INTERNALDATE": item.date = l[i + 1].string.flatMap(MailDate.read)
                case "RFC822.SIZE": item.size = l[i + 1].number ?? 0
                case "MODSEQ": item.modified = l[i + 1].items.first?.number ?? 0
                case "BODYSTRUCTURE": item.hasFiles = Self.hasFiles(l[i + 1])
                case _ where name.hasPrefix("BODY["): item.data = l[i + 1].data
                default: break
                }
            }
            if item.uid > 0 { try each(item) }
        }
    }
    static func hasFiles(_ v: ImapValue) -> Bool {
        let l = v.items
        if case .list = l.first { return l.contains { if case .list = $0 { hasFiles($0) } else { false } } }
        // ("ATTACHMENT" ("FILENAME" "x.pdf"))
        if l.contains(where: { $0.items.first?.string?.uppercased() == "ATTACHMENT" }) { return !(l.first?.string?.uppercased() == "APPLICATION" && l.count > 1 && (l[1].string ?? "").uppercased().hasSuffix("SIGNATURE")) }
        return false
    }
    static let heads = "DATE FROM SENDER TO CC SUBJECT MESSAGE-ID IN-REPLY-TO REFERENCES LIST-UNSUBSCRIBE LIST-ID PRECEDENCE AUTO-SUBMITTED"  // never shown
    public func heads(_ ids: [Int], _ each: @escaping (Item) throws -> Void) throws {
        guard !ids.isEmpty else { return }
        try fetch(Self.set(ids), "(UID FLAGS INTERNALDATE RFC822.SIZE BODYSTRUCTURE BODY.PEEK[HEADER.FIELDS (\(Self.heads))])", each)
    }
    public func flags(_ ids: [Int], _ each: @escaping (Item) throws -> Void) throws { guard !ids.isEmpty else { return }; try fetch(Self.set(ids), "(UID FLAGS)", each) }
    public func flags(since: Int, _ each: @escaping (Item) throws -> Void) throws { try fetch("1:*", "(UID FLAGS)", since: since, each) }
    /// The whole message, or the start of it.
    public func messages(_ ids: [Int], first: Int? = nil, _ each: @escaping (Item) throws -> Void) throws { guard !ids.isEmpty else { return }; try fetch(Self.set(ids), "(UID BODY.PEEK[]\(first.map { "<0.\($0)>" } ?? ""))", each) }

    public func store(_ ids: [Int], _ flags: Flags, isOn: Bool) throws {
        guard !ids.isEmpty else { return }
        try run("UID STORE \(Self.set(ids)) \(isOn ? "+" : "-")FLAGS.SILENT (\(flags.names.joined(separator: " ")))") { _ in }
    }
    /// The numbers that they have there, if the server says so.
    @discardableResult public func move(_ ids: [Int], to path: String) throws -> [Int: Int] {
        guard !ids.isEmpty else { return [:] }
        var out: [Int: Int] = [:]
        func look(_ s: String) {
            guard let r = s.range(of: "COPYUID ", options: .caseInsensitive) else { return }
            let w = s[r.upperBound...].prefix { $0 != "]" }.split(separator: " ")
            guard w.count == 3 else { return }
            for (a, b) in zip(Self.numbers(String(w[1])), Self.numbers(String(w[2]))) { out[a] = b }
        }
        func line(_ a: [ImapValue]) { if a.first?.isWord("OK") == true { look(a.compactMap(\.string).joined(separator: " ")) } }
        let set = Self.set(ids)
        if abilities.contains("MOVE") { look(try run([.plain("UID MOVE \(set) "), .text(path)]) { line($0) }.status); return out }
        look(try run([.plain("UID COPY \(set) "), .text(path)]) { line($0) }.status)
        try erase(ids)
        return out
    }
    static func numbers(_ set: String) -> [Int] {
        set.split(separator: ",").flatMap { p -> [Int] in let e = p.split(separator: ":").compactMap { Int($0) }; return e.count == 2 && abs(e[1] - e[0]) < 100_000 ? Array(min(e[0], e[1])...max(e[0], e[1])) : e.count == 1 ? e : [] }
    }
    /// For good.
    public func erase(_ ids: [Int]) throws {
        guard !ids.isEmpty else { return }
        try store(ids, .deleted, isOn: true)
        // Without this ability, others that are marked would go too; they stay until somebody tidies up there.
        if abilities.contains("UIDPLUS") || abilities.contains("IMAP4REV2") { try run("UID EXPUNGE \(Self.set(ids))") { _ in } }
    }
    @discardableResult public func append(_ data: Data, to path: String, flags: Flags) throws -> Int? {
        let s = try run([.plain("APPEND "), .text(path), .plain(" (\(flags.names.joined(separator: " "))) "), .data(data)]).status
        guard let r = s.range(of: "APPENDUID ", options: .caseInsensitive) else { return nil }
        return s[r.upperBound...].prefix { $0 != "]" }.split(separator: " ").last.flatMap { Int($0) }
    }
    /// Waits until something happens in the folder that is selected, or until woken. Returns whether the server had news.
    public func idle(_ seconds: Double) throws -> Bool {
        count += 1
        let tag = "L\(count)"
        try wire.send(Data("\(tag) IDLE\r\n".utf8))
        var hasNews = false, isOver = false, end = Date().addingTimeInterval(seconds)
        (wire as? CurlWire)?.hearsAlarm = true
        defer { (wire as? CurlWire)?.hearsAlarm = false }
        while true {
            while let nl = buffer[at...].firstIndex(of: 10) {
                _ = nl
                let a = try answer()
                if a.first?.string == tag { return hasNews }
                if a.count > 1, a[1].isWord("BYE") { throw MailProblem(.offline, tr("The server ended the connection.")) }
                note(Array(a.dropFirst()))
                if a.count > 2, a[0].string == "*", ["EXISTS", "EXPUNGE", "FETCH", "VANISHED"].contains(where: { a[2].isWord($0) }) || a[1].isWord("VANISHED") { hasNews = true }
            }
            let left = end.timeIntervalSinceNow
            if !isOver, hasNews || left <= 0 { isOver = true; try wire.send(Data("DONE\r\n".utf8)); end = Date().addingTimeInterval(60) }
            else if isOver, left <= 0 { throw MailProblem(.offline, tr("The server does not answer.")) }
            guard let d = try wire.receive(within: max(0.1, end.timeIntervalSinceNow)) else { continue }
            if d.isEmpty, !isOver { isOver = true; try wire.send(Data("DONE\r\n".utf8)); end = Date().addingTimeInterval(60) }
            buffer += d
        }
    }
    public func rest() throws { try run("NOOP") }
    public func close() { try? wire.send(Data("L0 LOGOUT\r\n".utf8)); wire.close() }
}

/// Names of folders, as servers write them (RFC 3501, 5.1.3).
public enum UTF7 {
    public static func decode(_ s: String) -> String {
        var out = "", rest = Substring(s)
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]
            guard let b = rest[a...].firstIndex(of: "-") else { return out + rest[a...] }
            let code = rest[rest.index(after: a)..<b]
            if code.isEmpty { out += "&" } else {
                let d = [UInt8](Coding.base64(Array(code.replacingOccurrences(of: ",", with: "/").utf8)))
                out += String(decoding: stride(from: 0, to: d.count - 1, by: 2).map { UInt16(d[$0]) << 8 | UInt16(d[$0 + 1]) }, as: UTF16.self)
            }
            rest = rest[rest.index(after: b)...]
        }
        return out + rest
    }
    public static func encode(_ s: String) -> String {
        var out = "", wide: [UInt16] = []
        func flush() {
            guard !wide.isEmpty else { return }
            out += "&" + Data(wide.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] }).base64EncodedString().replacingOccurrences(of: "/", with: ",").replacingOccurrences(of: "=", with: "") + "-"
            wide = []
        }
        for c in s.unicodeScalars {
            if c.value >= 0x20, c.value < 0x7f { flush(); out += c == "&" ? "&-" : String(c) } else { wide += Array(String(c).utf16) }
        }
        flush()
        return out
    }
}
