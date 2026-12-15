import Foundation
import LarkspurLanguage

/// A calendar, a list of reminders or an address book.
public struct BookInfo: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case events, tasks, people }
    public var id = UUID().uuidString, name: String, color = "#3B82F6", kinds: Set<Kind>
    /// The account it is kept with; nil for only on this computer.
    public var account: String?, address: String?
    public var isReadOnly = false, order = 0
    /// Where a calendar comes from that somebody publishes.
    public var subscription: String?
    /// It goes away once the server knows.
    public var isDeleted = false
    public init(_ name: String, _ kinds: Set<Kind>, color: String = "#3B82F6", account: String? = nil) { (self.name, self.kinds, self.color, self.account) = (name, kinds, color, account) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (id, name, kinds) = (try c.decode(String.self, forKey: .id), try c.decode(String.self, forKey: .name), try c.decode(Set<Kind>.self, forKey: .kinds))
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.color, &color); read(.isReadOnly, &isReadOnly); read(.order, &order); read(.isDeleted, &isDeleted)
        (account, address, subscription) = (try? c.decode(String.self, forKey: .account), try? c.decode(String.self, forKey: .address), try? c.decode(String.self, forKey: .subscription))
    }
}

/// Something in a book: a file of its own.
public struct Item: Equatable, Sendable {
    public enum Content: Equatable, Sendable { case entry(Entry), person(Person) }
    public var name: String, content: Content
    var stamp: Stamp
    struct Stamp: Equatable, Sendable { var time: Int64, size: Int64, file: UInt64 }
    /// One that was just made, and is read again once it is in its file.
    public init(name: String, _ content: Content) { (self.name, self.content, stamp) = (name, content, Stamp(time: 0, size: 0, file: 0)) }
    init(name: String, content: Content, stamp: Stamp) { (self.name, self.content, self.stamp) = (name, content, stamp) }
    public var entry: Entry? { if case .entry(let one) = content { one } else { nil } }
    public var person: Person? { if case .person(let one) = content { one } else { nil } }
}
public struct Book: Equatable, Identifiable, Sendable {
    public var info: BookInfo, items: [String: Item] = [:]
    public var id: String { info.id }
    public init(info: BookInfo, items: [String: Item] = [:]) { (self.info, self.items) = (info, items) }
}

/// All books, each a folder with a file for every event, reminder or person.
/// Everybody may read and write them; the files are always whole.
public struct Storage: Sendable {
    public let root: String
    /// Whether each file is on the disk for sure once it is written. Many at once are made so at their end.
    public var syncsEach = true
    public init(_ root: String) { self.root = root }
    public static func sync() {
        #if os(Linux)
        Glibc.sync()
        #else
        Darwin.sync()
        #endif
    }
    public static var standard: Storage {
        let data = ProcessInfo.processInfo.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/.local/share"
        return Storage(data + "/larkspur/books")
    }
    public func folder(_ book: String) -> String { root + "/" + book }
    static let about = "about.json"

    /// Reads what has changed since `old`. It may take a moment the first time.
    public func read(_ old: [Book] = []) -> [Book] {
        let known = Dictionary(old.map { ($0.id, $0) }) { a, _ in a }
        return ids().compactMap { id in
            guard let info = info(id) else { return nil }
            var book = Book(info: info)
            let before = known[id]?.items ?? [:]
            for name in names(id) {
                guard let stamp = Self.stamp(folder(id) + "/" + name) else { continue }
                if let same = before[name], same.stamp == stamp { book.items[name] = same; continue }
                guard let text = text(name, in: id), let content = Self.content(name, text) else { continue }
                book.items[name] = Item(name: name, content: content, stamp: stamp)
            }
            return book
        }.sorted { ($0.info.order, $0.info.name, $0.id) < ($1.info.order, $1.info.name, $1.id) }
    }
    func ids() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { !$0.hasPrefix(".") } }
    public func info(_ id: String) -> BookInfo? {
        guard var out = FileManager.default.contents(atPath: folder(id) + "/" + Self.about).flatMap({ try? JSONDecoder().decode(BookInfo.self, from: $0) }) else { return nil }
        out.id = id
        return out
    }
    func names(_ id: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder(id))) ?? []).filter { !$0.hasPrefix(".") && ($0.hasSuffix(".ics") || $0.hasSuffix(".vcf")) } }
    func text(_ name: String, in id: String) -> String? { FileManager.default.contents(atPath: folder(id) + "/" + name).map { String(decoding: $0, as: UTF8.self) } }
    static func content(_ name: String, _ text: String) -> Item.Content? {
        name.hasSuffix(".vcf") ? Person.all(in: text).first.map { .person($0) } : Entry(text: text).map { .entry($0) }
    }
    private static func stamp(_ path: String) -> Item.Stamp? {
        var s = stat()
        guard stat(path, &s) == 0 else { return nil }
        #if os(Linux)
        return .init(time: Int64(s.st_mtim.tv_sec) * 1_000_000_000 + Int64(s.st_mtim.tv_nsec), size: Int64(s.st_size), file: UInt64(s.st_ino))
        #else
        return .init(time: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec), size: Int64(s.st_size), file: UInt64(s.st_ino))
        #endif
    }

    // MARK: Writing

    public func save(_ info: BookInfo) throws {
        try FileManager.default.createDirectory(atPath: folder(info.id), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try write(encoder.encode(info), Self.about, in: info.id)
    }
    /// The server has to know about those that it has.
    public func delete(_ book: BookInfo) throws {
        if book.account != nil, book.address != nil { var gone = book; gone.isDeleted = true; try save(gone) } else { try erase(book.id) }
    }
    func erase(_ id: String) throws { try FileManager.default.removeItem(atPath: folder(id)) }

    /// The name of the file for something new. Names come from others, so they
    /// may not lead anywhere else.
    public static func name(_ uid: String, _ ending: String) -> String {
        let isPlain = !uid.isEmpty && uid.utf8.count < 120 && !uid.hasPrefix(".") && uid.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || "-_.@".utf8.contains($0) }
        return (isPlain ? uid : String(hash(Data(uid.utf8)), radix: 16)) + ending
    }
    static func hash(_ data: Data) -> UInt64 { data.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 } }
    @discardableResult
    public func save(_ entry: Entry, as name: String? = nil, in book: String) throws -> String {
        let name = name ?? Self.name(entry.uid, ".ics")
        try write(Data(entry.written.utf8), name, in: book)
        return name
    }
    @discardableResult
    public func save(_ person: Person, as name: String? = nil, in book: String) throws -> String {
        let name = name ?? Self.name(person.uid, ".vcf")
        try write(Data(person.written.utf8), name, in: book)
        return name
    }
    public func remove(_ name: String, in book: String) throws {
        if unlink(folder(book) + "/" + name) != 0, errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
    }
    func write(_ data: Data, _ name: String, in book: String) throws {
        // Only for the user: these are private. Readers see the old file or the new one.
        let temporary = folder(book) + "/.\(name.prefix(80)).\(UInt32.random(in: 0 ... .max))"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        var at = 0, isFine = true
        data.withUnsafeBytes { bytes in
            while at < bytes.count {
                #if os(Linux)
                let n = Glibc.write(fd, bytes.baseAddress! + at, bytes.count - at)
                #else
                let n = Darwin.write(fd, bytes.baseAddress! + at, bytes.count - at)
                #endif
                if n < 0 { if errno == EINTR { continue }; isFine = false; return }
                at += n
            }
        }
        isFine = isFine && (!syncsEach || fsync(fd) == 0)
        close(fd)
        guard isFine, rename(temporary, folder(book) + "/" + name) == 0 else { unlink(temporary); throw CocoaError(.fileWriteOutOfSpace) }
    }

    /// What a new user starts with.
    public func prepare() throws {
        guard ids().isEmpty else { return }
        try save(BookInfo(tr("Home", context: "calendar"), [.events], color: "#3B82F6"))
        try save(BookInfo(tr("Reminders"), [.tasks], color: "#F59E0B"))
        try save(BookInfo(tr("Contacts"), [.people], color: "#8B5CF6"))
    }
}
