import Foundation
import LarkspurDatabase
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A note as the list shows it; what it says is read when it is opened.
struct Note: Equatable, Identifiable {
    var id = UUID().uuidString
    var folder: String
    var title = "", snippet = ""
    var created = Date(), modified = Date()
    var isPinned = false, isLocked = false
    /// In Recently Deleted since then.
    var deleted: Date? = nil
    var tags: [String] = []
    var features = Features()
    /// The first picture, for the gallery.
    var picture: String? = nil
    /// On a server: the message that holds it, and whether it changed here since.
    var remote: String? = nil, isDirty = false
    struct Features: OptionSet, Equatable { let rawValue: Int; static let checklist = Features(rawValue: 1), files = Features(rawValue: 2), pictures = Features(rawValue: 4), table = Features(rawValue: 8), done = Features(rawValue: 16) }
}

/// A folder of notes, or a smart folder that gathers them.
struct Folder: Equatable, Identifiable, Codable {
    var id = UUID().uuidString
    var name: String
    /// The account it is in; nil for this computer.
    var account: String? = nil
    var parent: String? = nil
    var order = 0.0
    var smart: Smart? = nil
    /// Its path on the mail server of its account.
    var remote: String? = nil
    var isSmart: Bool { smart != nil }
}

/// What a smart folder gathers.
struct Smart: Equatable, Codable {
    enum Match: String, Codable { case all, any }
    enum Condition: Equatable, Codable {
        case tags([String], any: Bool), anyTag, noTag
        case createdWithin(days: Int), editedWithin(days: Int)
        case hasChecklist, hasUncheckedItems, hasFiles, hasPictures, isPinned, isLocked
        case folders([String])
    }
    var match = Match.all, conditions: [Condition] = []
    func matches(_ n: Note, now: Date = Date()) -> Bool {
        guard !conditions.isEmpty else { return false }
        let results = conditions.map { c -> Bool in
            switch c {
            case .tags(let tags, let any):
                let mine = Set(n.tags.map { $0.lowercased() })
                return any ? tags.contains { mine.contains($0.lowercased()) } : tags.allSatisfy { mine.contains($0.lowercased()) }
            case .anyTag: return !n.tags.isEmpty
            case .noTag: return n.tags.isEmpty
            case .createdWithin(let d): return n.created > now.addingTimeInterval(-Double(d) * 86400)
            case .editedWithin(let d): return n.modified > now.addingTimeInterval(-Double(d) * 86400)
            case .hasChecklist: return n.features.contains(.checklist)
            case .hasUncheckedItems: return n.features.contains(.checklist) && !n.features.contains(.done)
            case .hasFiles: return n.features.contains(.files)
            case .hasPictures: return n.features.contains(.pictures)
            case .isPinned: return n.isPinned
            case .isLocked: return n.isLocked
            case .folders(let ids): return ids.contains(n.folder)
            }
        }
        return match == .all ? !results.contains(false) : results.contains(true)
    }
}

/// Something in a note that is not text.
struct Attachment: Codable, Equatable {
    enum Kind: String, Codable { case picture, file, table }
    var kind: Kind
    var name = "", type = ""
    /// The cells of a table, row by row.
    var cells: [[String]]? = nil
    /// Of a picture, in pixels.
    var width: Double? = nil, height: Double? = nil
    /// The data itself, only while the note is locked.
    var data: Data? = nil
}

/// What a note says, and what is in it.
struct NoteBody: Codable, Equatable {
    var text = RichText()
    var attachments: [String: Attachment] = [:]
    /// Lines or squares behind the text, by name.
    var paperName: String? = nil
}

/// All notes and folders, kept on this computer. Only for the main thread.
final class Library {
    static let shared = Library()
    static let folder = (ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory() + "/.local/share") + "/larkspur/notes"
    /// The folder notes on this computer start in.
    static let notesFolder = "notes"
    static let keepsDeleted = 30.0 * 86400

    private(set) var notes: [String: Note] = [:]
    private(set) var folders: [Folder] = []
    private let db: Database
    private let observers = Observers()
    func observe(_ change: @escaping () -> Void) -> Observation { observers.add(change) }
    /// Changes come in a heap: those told are told once.
    private var willTell = false
    func changed() {
        guard !willTell else { return }
        willTell = true
        Application.shared.loop.post { [weak self] in self?.willTell = false; self?.observers.tell() }
    }

    private init() {
        try? FileManager.default.createDirectory(atPath: Self.folder + "/files", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        db = Database(Self.folder + "/notes.db") ?? Database(":memory:")!
        _ = db.script("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, folder TEXT, title TEXT, snippet TEXT, created REAL, modified REAL, pinned INT, locked INT, deleted REAL, tags TEXT, features INT, picture TEXT, remote TEXT, dirty INT, body BLOB, plain TEXT);
            CREATE TABLE IF NOT EXISTS folders(id TEXT PRIMARY KEY, name TEXT, account TEXT, parent TEXT, ord REAL, smart TEXT, remote TEXT);
            CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
            """) // never shown
        load()
        if !folders.contains(where: { $0.id == Self.notesFolder }) { put(Folder(id: Self.notesFolder, name: tr("Notes"))) }
        forgetOldDeleted()
    }

    private func load() {
        db.run("SELECT id, folder, title, snippet, created, modified, pinned, locked, deleted, tags, features, picture, remote, dirty FROM notes") { r in // never shown
            var n = Note(id: r.text(0), folder: r.text(1))
            (n.title, n.snippet) = (r.text(2), r.text(3))
            (n.created, n.modified) = (Date(timeIntervalSince1970: r.real(4)), Date(timeIntervalSince1970: r.real(5)))
            (n.isPinned, n.isLocked) = (r.int(6) != 0, r.int(7) != 0)
            n.deleted = r.isNull(8) ? nil : Date(timeIntervalSince1970: r.real(8))
            n.tags = r.text(9).split(separator: " ").map(String.init)
            n.features = Note.Features(rawValue: r.int(10))
            n.picture = r.isNull(11) ? nil : r.text(11)
            n.remote = r.isNull(12) ? nil : r.text(12)
            n.isDirty = r.int(13) != 0
            self.notes[n.id] = n
        }
        db.run("SELECT id, name, account, parent, ord, smart, remote FROM folders") { r in // never shown
            var f = Folder(id: r.text(0), name: r.text(1))
            f.account = r.isNull(2) ? nil : r.text(2)
            f.parent = r.isNull(3) ? nil : r.text(3)
            f.order = r.real(4)
            f.smart = r.isNull(5) ? nil : try? JSONDecoder().decode(Smart.self, from: Data(r.text(5).utf8))
            f.remote = r.isNull(6) ? nil : r.text(6)
            self.folders.append(f)
        }
        folders.sort { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    // MARK: Folders

    func folder(_ id: String) -> Folder? { folders.first { $0.id == id } }
    /// Those of an account, in order, each followed by those inside it.
    func folders(of account: String?) -> [(folder: Folder, depth: Int)] {
        let mine = folders.filter { $0.account == account && !$0.isSmart }
        var out: [(Folder, Int)] = []
        func add(_ parent: String?, _ depth: Int) {
            for f in mine where f.parent == parent { out.append((f, depth)); if depth < 6 { add(f.id, depth + 1) } }
        }
        add(nil, 0)
        // Those whose parent is gone stand at the top.
        for f in mine where !out.contains(where: { $0.0.id == f.id }) { out.append((f, 0)) }
        return out
    }
    var smartFolders: [Folder] { folders.filter(\.isSmart) }
    func put(_ f: Folder) {
        var f = f
        if f.order == 0 { f.order = (folders.map(\.order).max() ?? 0) + 1 }
        if let i = folders.firstIndex(where: { $0.id == f.id }) { folders[i] = f } else { folders.append(f) }
        if f.account != nil, f.remote == nil, !f.isSmart { Sync.shared.changed() }
        let smart = f.smart.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        db.run("INSERT OR REPLACE INTO folders(id, name, account, parent, ord, smart, remote) VALUES(?,?,?,?,?,?,?)", // never shown
               [.text(f.id), .text(f.name), f.account.map { .text($0) } ?? .null, f.parent.map { .text($0) } ?? .null, .real(f.order), smart.map { .text($0) } ?? .null, f.remote.map { .text($0) } ?? .null])
        changed()
    }
    /// Removes a folder and those in it; their notes go to Recently Deleted.
    func remove(_ id: String) {
        let inside = Set(descendants(of: id) + [id])
        for n in notes.values where inside.contains(n.folder) && n.deleted == nil { delete(n.id) }
        for f in inside {
            folders.removeAll { $0.id == f }
            db.run("DELETE FROM folders WHERE id=?", [.text(f)]) // never shown
        }
        changed()
    }
    func descendants(of id: String) -> [String] {
        let direct = folders.filter { $0.parent == id }.map(\.id)
        return direct + direct.flatMap { descendants(of: $0) }
    }
    /// The folder of an account where new notes go.
    func home(of account: String?) -> String {
        if account == nil { return Self.notesFolder }
        return folders.first { $0.account == account && $0.parent == nil && !$0.isSmart }?.id ?? Self.notesFolder
    }

    // MARK: Notes

    /// Those that are not deleted, in a folder or as a smart folder gathers them.
    func notes(in place: Place) -> [Note] {
        switch place {
        case .all(let a): return notes.values.filter { $0.deleted == nil && self.account(of: $0) == a }
        case .folder(let id):
            // Smart folders gather from this computer.
            if let f = folder(id), let smart = f.smart { return notes.values.filter { $0.deleted == nil && self.account(of: $0) == nil && smart.matches($0) } }
            return notes.values.filter { $0.deleted == nil && $0.folder == id }
        case .deleted(let a): return notes.values.filter { $0.deleted != nil && self.account(of: $0) == a }
        case .tag(let t): return notes.values.filter { $0.deleted == nil && $0.tags.contains { $0.caseInsensitiveCompare(t) == .orderedSame } }
        case .tags: return notes.values.filter { $0.deleted == nil && !$0.tags.isEmpty }
        }
    }
    func account(of n: Note) -> String? { folder(n.folder)?.account }
    /// All tags, each once, as first written.
    var tags: [String] {
        var seen: [String: String] = [:]
        for n in notes.values where n.deleted == nil { for t in n.tags where seen[t.lowercased()] == nil { seen[t.lowercased()] = t } }
        return seen.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Notes that have all the words, in their title or text; locked ones by their title only.
    func search(_ words: String) -> [Note] {
        let all = words.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !all.isEmpty else { return [] }
        var hits = Set<String>()
        var sql = "SELECT id FROM notes WHERE deleted IS NULL", values: [Database.Value] = []
        for w in all {
            sql += " AND (title LIKE ? ESCAPE '\\' OR (locked = 0 AND plain LIKE ? ESCAPE '\\'))"  // never shown
            let like = "%" + w.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%"
            values += [.text(like), .text(like)]
        }
        db.run(sql, values) { hits.insert($0.text(0)) } // never shown
        // Tags are found as words too, with or without #.
        return hits.compactMap { notes[$0] }
    }

    func body(_ id: String) -> NoteBody? {
        var out: NoteBody?
        db.run("SELECT body FROM notes WHERE id=?", [.text(id)]) { r in out = try? JSONDecoder().decode(NoteBody.self, from: Data(r.text(0).utf8)) } // never shown
        return out
    }
    /// The sealed body of a locked note.
    func sealed(_ id: String) -> String? {
        var out: String?
        db.run("SELECT body FROM notes WHERE id=?", [.text(id)]) { r in out = r.text(0) } // never shown
        return out
    }

    /// Keeps a note; what it says is kept too if given, and its title and the rest follow from it.
    func save(_ n: Note, body: NoteBody? = nil, sealed: String? = nil, touches: Bool = true) {
        var n = n
        if let body {
            Self.describe(&n, body)
            if touches { n.modified = Date() }
        }
        if touches, body != nil || sealed != nil, n.remote != nil { n.isDirty = true }
        if touches, account(of: n) != nil { Sync.shared.changed() }
        notes[n.id] = n
        var values: [Database.Value] = [.text(n.id), .text(n.folder), .text(n.title), .text(n.snippet), .real(n.created.timeIntervalSince1970), .real(n.modified.timeIntervalSince1970),
                                        .int(n.isPinned ? 1 : 0), .int(n.isLocked ? 1 : 0), n.deleted.map { .real($0.timeIntervalSince1970) } ?? .null, .text(n.tags.joined(separator: " ")),
                                        .int(n.features.rawValue), n.picture.map { .text($0) } ?? .null, n.remote.map { .text($0) } ?? .null, .int(n.isDirty ? 1 : 0)]
        if let text = sealed ?? body.flatMap({ try? JSONEncoder().encode($0) }).map({ String(decoding: $0, as: UTF8.self) }) {
            values.append(.text(text))
            // What it says, for searching; nothing of a locked note.
            values.append(.text(body.map { $0.text.string.replacingOccurrences(of: "\u{FFFC}", with: " ") + " " + $0.attachments.values.flatMap { ($0.cells ?? []).joined() + [$0.name] }.joined(separator: " ") } ?? ""))
            db.run("INSERT OR REPLACE INTO notes(id, folder, title, snippet, created, modified, pinned, locked, deleted, tags, features, picture, remote, dirty, body, plain) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", values) // never shown
        } else {
            db.run("INSERT INTO notes(id, folder, title, snippet, created, modified, pinned, locked, deleted, tags, features, picture, remote, dirty, body) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,'{}') ON CONFLICT(id) DO UPDATE SET folder=excluded.folder, title=excluded.title, snippet=excluded.snippet, created=excluded.created, modified=excluded.modified, pinned=excluded.pinned, locked=excluded.locked, deleted=excluded.deleted, tags=excluded.tags, features=excluded.features, picture=excluded.picture, remote=excluded.remote, dirty=excluded.dirty", values) // never shown
        }
        changed()
    }
    /// Title, preview, tags and what it has, from what it says.
    static func describe(_ n: inout Note, _ body: NoteBody) {
        let t = body.text, ranges = t.paragraphRanges, units = Array(t.string.utf16)
        func text(_ r: Range<Int>) -> String { String(utf16CodeUnits: Array(units[r]), count: r.count).replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespaces) }
        let lines = ranges.map(text).filter { !$0.isEmpty }
        n.title = String((lines.first ?? "").prefix(200))
        n.snippet = String(lines.dropFirst().joined(separator: " ").prefix(240))
        n.tags = Tags.find(t.string)
        var f = Note.Features()
        let checks = t.paragraphs.filter { $0.kind == .checklist }
        if !checks.isEmpty { f.insert(.checklist); if checks.allSatisfy(\.isChecked) { f.insert(.done) } }
        n.picture = nil
        for r in t.runs { if let id = r.style.attachment, let a = body.attachments[id] {
            switch a.kind {
            case .picture: f.insert(.pictures); if n.picture == nil { n.picture = id }
            case .file: f.insert(.files)
            case .table: f.insert(.table)
            }
        } }
        n.features = f
    }

    func new(in folder: String, body: NoteBody = NoteBody()) -> Note {
        let n = Note(folder: folder)
        save(n, body: body)
        return notes[n.id]!
    }
    func set(_ id: String, _ change: (inout Note) -> Void) {
        guard var n = notes[id] else { return }
        change(&n)
        save(n, touches: false)
    }
    /// To Recently Deleted, or for good from there.
    func delete(_ id: String) {
        guard let n = notes[id] else { return }
        if n.deleted != nil { return erase(id) }
        set(id) { $0.deleted = Date(); $0.isPinned = false }
        if n.remote != nil { Sync.shared.changed() }
    }
    func restore(_ id: String) {
        guard let n = notes[id] else { return }
        // Its folder may have gone meanwhile.
        let target = folder(n.folder) != nil ? n.folder : home(of: account(of: n))
        set(id) { $0.deleted = nil; $0.folder = target }
    }
    func erase(_ id: String) {
        guard let n = notes[id] else { return }
        if let body = body(id) { for (a, _) in body.attachments { try? FileManager.default.removeItem(atPath: Self.file(a)) } }
        notes[id] = nil
        db.run("DELETE FROM notes WHERE id=?", [.text(id)]) // never shown
        if let remote = n.remote, let account = account(of: n) { Erased.add(remote, account: account); Sync.shared.changed() }
        changed()
    }
    private func forgetOldDeleted() {
        let limit = Date().addingTimeInterval(-Self.keepsDeleted)
        for n in notes.values where n.deleted.map({ $0 < limit }) == true { erase(n.id) }
    }

    // MARK: Files

    static func file(_ id: String) -> String { folder + "/files/" + id }
    /// Keeps the data of a picture or file, under a new name.
    func keep(_ data: Data) -> String {
        let id = UUID().uuidString
        _ = FileManager.default.createFile(atPath: Self.file(id), contents: data, attributes: [.posixPermissions: 0o600])
        return id
    }
    func data(_ id: String) -> Data? { FileManager.default.contents(atPath: Self.file(id)) }

    // MARK: Small values

    func value(_ key: String) -> String? {
        var out: String?
        db.run("SELECT value FROM meta WHERE key=?", [.text(key)]) { out = $0.text(0) } // never shown
        return out
    }
    func setValue(_ key: String, _ value: String?) {
        if let value { db.run("INSERT OR REPLACE INTO meta(key, value) VALUES(?,?)", [.text(key), .text(value)]) } // never shown
        else { db.run("DELETE FROM meta WHERE key=?", [.text(key)]) } // never shown
    }
}

/// What can be looked at.
enum Place: Hashable, Codable {
    case all(String?), folder(String), deleted(String?), tag(String), tags
    var account: String? {
        switch self {
        case .all(let a), .deleted(let a): return a
        case .folder(let id): return Library.shared.folder(id)?.account
        case .tag, .tags: return nil
        }
    }
    var title: String {
        switch self {
        case .all(nil): return tr("All on My Computer")
        case .all(let a?): return Sync.shared.account(a).map { tr("All in \($0.title)") } ?? tr("All Notes", context: "notes")
        case .folder(let id): return Library.shared.folder(id)?.name ?? tr("Notes")
        case .deleted: return tr("Recently Deleted")
        case .tag(let t): return "#" + t
        case .tags: return tr("All Tags")
        }
    }
    var isDeleted: Bool { if case .deleted = self { true } else { false } }
    /// Where a new note goes from here.
    var target: String {
        switch self {
        case .folder(let id) where !(Library.shared.folder(id)?.isSmart ?? true): return id
        default: return Library.shared.home(of: account)
        }
    }
}

/// Words that begin with #, such as #recipes.
enum Tags {
    static func find(_ text: String) -> [String] {
        var out: [String] = [], seen = Set<String>()
        for r in ranges(text) {
            let t = String(text.utf16.dropFirst(r.lowerBound + 1).prefix(r.count - 1)) ?? ""
            if seen.insert(t.lowercased()).inserted { out.append(t) }
        }
        return out
    }
    /// Where they are, # and all, in UTF-16 units.
    static func ranges(_ text: String) -> [Range<Int>] {
        var out: [Range<Int>] = [], i = 0
        let units = Array(text.utf16)
        func isWord(_ u: UInt16) -> Bool {
            guard let s = Unicode.Scalar(u) else { return u >= 0xD800 }
            return s.properties.isAlphabetic || s.properties.numericType != nil || s == "_" || s == "-"
        }
        while i < units.count {
            if units[i] == 35, i == 0 || !isWord(units[i - 1]) && units[i - 1] != 35 && units[i - 1] != 38, i + 1 < units.count, isWord(units[i + 1]) {
                var j = i + 1
                while j < units.count, isWord(units[j]) { j += 1 }
                let word = String(utf16CodeUnits: Array(units[(i + 1)..<j]), count: j - i - 1)
                // A number alone, as in “#1”, is no tag.
                if !word.allSatisfy(\.isNumber) { out.append(i..<j) }
                i = j
            } else { i += 1 }
        }
        return out
    }
}

/// Notes deleted for good whose messages are still to be removed from their server.
enum Erased {
    static func add(_ remote: String, account: String) {
        var all = list
        all.append(account + " " + remote)
        Library.shared.setValue("erased", all.joined(separator: "\n"))
    }
    static var list: [String] { (Library.shared.value("erased") ?? "").split(separator: "\n").map(String.init) }
    static func done(_ entries: [String]) { Library.shared.setValue("erased", list.filter { !entries.contains($0) }.joined(separator: "\n")) }
}
