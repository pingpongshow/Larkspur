import Foundation
import LarkspurKit
import LarkspurSystem

/// What the user wants to find again: favorites, other bookmarks in folders, and what they
/// want to read later.
final class Bookmarks {
    struct Mark: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var title: String
        /// Nil for a folder.
        var address: String?
        var inside: [Mark]? = nil
        var isFolder: Bool { address == nil }
        static func folder(_ title: String, _ inside: [Mark] = []) -> Mark { Mark(title: title, address: nil, inside: inside) }
    }
    struct Later: Codable, Equatable {
        var address: String, title: String, text: String, added: Date
        var isRead = false
    }
    struct Contents: Codable, Equatable {
        var favorites: [Mark] = [], other: [Mark] = [], later: [Later] = []
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            favorites = try c.decodeIfPresent([Mark].self, forKey: .favorites) ?? []
            other = try c.decodeIfPresent([Mark].self, forKey: .other) ?? []
            later = try c.decodeIfPresent([Later].self, forKey: .later) ?? []
        }
    }
    static let shared = Bookmarks(BrowserFiles.folder + "/bookmarks.json")
    private(set) var now = Contents()
    private let path: String
    /// The file is there but can't be read. It must not be replaced by nothing.
    private(set) var isBroken = false
    var onChange: [() -> Void] = [], onProblem: (String) -> Void = { _ in }

    init(_ path: String) {
        self.path = path
        guard let data = FileManager.default.contents(atPath: path) else { return }
        if let found = try? JSONDecoder().decode(Contents.self, from: data) { now = found } else {
            isBroken = true
            try? FileManager.default.copyItem(atPath: path, toPath: path + ".broken-\(Int(Date().timeIntervalSince1970))")
        }
    }
    func change(_ edit: (inout Contents) -> Void) {
        var new = now
        edit(&new)
        guard new != now else { return }
        now = new
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do { try SafeFile.write(encoder.encode(now), to: path) } catch { onProblem((error as? SafeFile.Problem)?.message ?? error.localizedDescription) }
        onChange.forEach { $0() }
    }

    // MARK: Looking

    static func all(_ marks: [Mark]) -> [Mark] { marks.flatMap { [$0] + all($0.inside ?? []) } }
    private var every: [Mark] { Self.all(now.favorites) + Self.all(now.other) }
    func mark(_ id: String) -> Mark? { every.first { $0.id == id } }
    func has(_ address: String) -> Bool { every.contains { $0.address == address } }
    func isLater(_ address: String) -> Bool { now.later.contains { $0.address == address } }
    func matches(_ words: String, limit: Int) -> [Mark] {
        let parts = words.lowercased().split(whereSeparator: \.isWhitespace)
        return every.filter { m in m.address.map { a in parts.allSatisfy { m.title.lowercased().contains($0) || a.lowercased().contains($0) } } ?? false }.prefix(limit).map { $0 }
    }
    var folders: [(mark: Mark, level: Int)] {
        func walk(_ marks: [Mark], _ level: Int) -> [(Mark, Int)] { marks.filter(\.isFolder).flatMap { [($0, level)] + walk($0.inside ?? [], level + 1) } }
        return walk(now.favorites, 1) + walk(now.other, 0)
    }

    // MARK: Changing

    private static func edit(_ marks: inout [Mark], _ id: String, _ body: (inout [Mark], Int) -> Void) -> Bool {
        if let i = marks.firstIndex(where: { $0.id == id }) { body(&marks, i); return true }
        for i in marks.indices { if var inside = marks[i].inside, edit(&inside, id, body) { marks[i].inside = inside; return true } }
        return false
    }
    private static func edit(_ c: inout Contents, _ id: String, _ body: (inout [Mark], Int) -> Void) { if !edit(&c.favorites, id, body) { _ = edit(&c.other, id, body) } }
    enum Place: Equatable { case favorites, other, folder(String) }
    func add(_ mark: Mark, to place: Place) {
        change { c in
            switch place {
            case .favorites: c.favorites.append(mark)
            case .other: c.other.append(mark)
            case .folder(let id): Self.edit(&c, id) { $0[$1].inside = ($0[$1].inside ?? []) + [mark] }
            }
        }
    }
    func remove(_ id: String) { change { c in Self.edit(&c, id) { $0.remove(at: $1) } } }
    func rename(_ id: String, _ title: String, address: String? = nil) {
        change { c in Self.edit(&c, id) { $0[$1].title = title; if $0[$1].address != nil, let address { $0[$1].address = address } } }
    }
    func move(_ id: String, to place: Place) {
        guard let mark = mark(id) else { return }
        // A folder can't go into itself.
        if case .folder(let target) = place, Self.all([mark]).contains(where: { $0.id == target }) { return }
        change { c in
            Self.edit(&c, id) { $0.remove(at: $1) }
            switch place {
            case .favorites: c.favorites.append(mark)
            case .other: c.other.append(mark)
            case .folder(let target): Self.edit(&c, target) { $0[$1].inside = ($0[$1].inside ?? []) + [mark] }
            }
        }
    }
    func readLater(_ address: String, _ title: String, _ text: String) {
        change { c in
            c.later.removeAll { $0.address == address }
            c.later.insert(Later(address: address, title: title.isEmpty ? Address.short(address) : title, text: String(text.prefix(300)), added: Date()), at: 0)
        }
    }
    func setRead(_ address: String, _ isRead: Bool) { change { c in if let i = c.later.firstIndex(where: { $0.address == address }) { c.later[i].isRead = isRead } } }
    func removeLater(_ address: String) { change { $0.later.removeAll { $0.address == address } } }

    // MARK: Other browsers

    /// The file that every browser can write its bookmarks into.
    static func read(html: String) -> [Mark] {
        var stack: [Mark] = [.folder("")], name: String?, i = html.startIndex
        func words(_ s: Substring) -> String {
            s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        while let open = html[i...].firstIndex(of: "<"), let close = html[open...].firstIndex(of: ">") {
            let tag = html[html.index(after: open)..<close], kind = tag.prefix { $0.isLetter || $0.isNumber || $0 == "/" }.uppercased()
            i = html.index(after: close)
            func title() -> String { let end = html[i...].range(of: "</\(kind)", options: .caseInsensitive)?.lowerBound ?? html.endIndex; defer { i = end }; return words(html[i..<end]) }
            switch kind {
            case "H3": name = title()
            case "DL": stack.append(.folder(name ?? "")); name = nil
            case "/DL":
                guard stack.count > 1 else { continue }
                let done = stack.removeLast()
                // The outermost list has no name of its own.
                if done.title.isEmpty { stack[stack.count - 1].inside! += done.inside! } else { stack[stack.count - 1].inside!.append(done) }
            case "A":
                guard let at = tag.range(of: "HREF=\"", options: .caseInsensitive)?.upperBound, let end = tag[at...].firstIndex(of: "\"") else { continue }
                let address = words(tag[at..<end]), title = title()
                if address.hasPrefix("http") { stack[stack.count - 1].inside!.append(Mark(title: title.isEmpty ? Address.short(address) : title, address: address)) }
            default: break
            }
        }
        while stack.count > 1 { let done = stack.removeLast(); stack[stack.count - 1].inside! += done.title.isEmpty ? done.inside! : [done] }
        return stack[0].inside!
    }
    var html: String {
        func words(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
        func write(_ marks: [Mark], _ level: Int) -> String {
            let space = String(repeating: "    ", count: level)
            return marks.map { m in m.address.map { "\(space)<DT><A HREF=\"\(words($0))\">\(words(m.title))</A>\n" } ?? "\(space)<DT><H3>\(words(m.title))</H3>\n\(space)<DL><p>\n\(write(m.inside ?? [], level + 1))\(space)</DL><p>\n" }.joined()
        }
        return "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n<DL><p>\n" + write([.folder("Favorites", now.favorites)] + now.other, 1) + "</DL><p>\n"  // The usual words of this file format, never shown.
    }
}
