import Foundation

/// A dictionary in the format of dictd, of which there are hundreds, such as
/// those of FreeDict for translating: `NAME.index` beside `NAME.dict.dz`.
public final class DictionaryFile: @unchecked Sendable {
    public let name: String, id: String
    private let source: String, cache: String
    private let lock = NSLock()
    private var lines: WordNet.Lines?, text: Data?

    /// Where those of the user are.
    public static var folder: String { home("XDG_DATA_HOME", ".local/share") + "/dictd" }
    private static func home(_ name: String, _ usual: String) -> String { ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory() + "/" + usual }
    /// All there are; the user's own ones come first.
    public static func all(_ folders: [String] = [folder, "/usr/local/share/dictd", "/usr/share/dictd"], cache: String? = nil) -> [DictionaryFile] {
        var seen = Set<String>()
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".index") }.sorted().compactMap { file in
                let id = String(file.dropLast(6))
                guard !seen.contains(id), packed(folder + "/" + id) != nil else { return nil }
                seen.insert(id)
                return DictionaryFile(folder + "/" + id, cache: cache ?? home("XDG_CACHE_HOME", ".cache") + "/larkspur/dictionaries")
            }
        }
    }
    private static func packed(_ path: String) -> String? { [".dict.dz", ".dict"].map { path + $0 }.first { FileManager.default.fileExists(atPath: $0) } }

    init(_ path: String, cache: String) {
        source = path
        id = (path as NSString).lastPathComponent
        self.cache = cache + "/" + id
        name = Self.name(id)
    }
    /// "freedict-deu-eng" is "German – English".
    static func name(_ id: String) -> String {
        let parts = id.split(separator: "-").map(String.init)
        let languages = parts.suffix(2).compactMap { $0.count == 3 ? Locale(identifier: "en").localizedString(forLanguageCode: $0) : nil }
        if parts.count >= 3, languages.count == 2 { return languages.joined(separator: " – ") }
        return parts.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    static func key(_ word: String) -> String {
        word.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en")).split(whereSeparator: \.isWhitespace).joined(separator: "_")
    }
    /// Numbers are written with 64 digits.
    static func number(_ text: Substring) -> Int? {
        var out = 0
        for c in text.utf8 {
            let digit: UInt8
            switch c {
            case 65...90: digit = c - 65
            case 97...122: digit = c - 71
            case 48...57: digit = c + 4
            case 43: digit = 62
            case 47: digit = 63
            default: return nil
            }
            out = out << 6 | Int(digit)
        }
        return text.isEmpty ? nil : out
    }

    /// Makes it ready, which takes a moment the first time. Call it away from
    /// the main thread; false if its files cannot be read.
    @discardableResult public func prepare() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if lines != nil { return true }
        guard let packed = Self.packed(source) else { return false }
        let files = FileManager.default, stamp = [packed, source + ".index"].map { path in "\((try? files.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast)" }.joined(separator: "\n") + "\n2"
        if (try? String(contentsOfFile: cache + "/stamp", encoding: .utf8)) != stamp {
            try? files.createDirectory(atPath: cache, withIntermediateDirectories: true)
            guard let index = try? String(decoding: Data(contentsOf: URL(fileURLWithPath: source + ".index")), as: UTF8.self) else { return false }
            var all: [(key: String, rest: String)] = []
            for line in index.split(separator: "\n") {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                // Those with 00 tell about the dictionary itself.
                guard fields.count >= 3, !fields[0].hasPrefix("00"), let offset = Self.number(fields[1]), let length = Self.number(fields[2]) else { continue }
                let key = Self.key(String(fields[0]))
                if !key.isEmpty { all.append((key, "\(fields.count > 3 ? fields[3] : fields[0])\t\(offset)\t\(length)")) }
            }
            // In the order of their bytes, as they are looked for so.
            let sorted = all.map { "\($0.key) \($0.rest)" }.map { Array($0.utf8) }.sorted { $0.lexicographicallyPrecedes($1) }
            guard (try? Data(sorted.joined(separator: [10])).write(to: URL(fileURLWithPath: cache + "/index"))) != nil else { return false }
            let unpacked = cache + "/text"
            try? files.removeItem(atPath: unpacked)
            if packed.hasSuffix(".dz") {
                guard files.createFile(atPath: unpacked, contents: nil), let out = FileHandle(forWritingAtPath: unpacked) else { return false }
                let process = Process()
                (process.executableURL, process.arguments, process.standardOutput, process.standardError) = (URL(fileURLWithPath: "/usr/bin/gzip"), ["-dc", packed], out, FileHandle.nullDevice)
                guard (try? process.run()) != nil else { return false }
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return false }
            } else if (try? files.copyItem(atPath: packed, toPath: unpacked)) == nil { return false }
            try? stamp.write(toFile: cache + "/stamp", atomically: true, encoding: .utf8)
        }
        (lines, text) = (WordNet.Lines(cache + "/index"), try? Data(contentsOf: URL(fileURLWithPath: cache + "/text"), options: .alwaysMapped))
        return lines != nil && text != nil
    }

    public var prepared: Bool { lock.lock(); defer { lock.unlock() }; return lines != nil && text != nil }

    /// What it says, as it is written there. Nothing before `prepare`.
    public func entries(_ word: String) -> [String] {
        guard let lines, let text else { return [] }
        let key = Self.key(word)
        guard !key.isEmpty else { return [] }
        var out: [String] = []
        lines.each(from: key + " ") { line in
            guard line.hasPrefix(key + " "), out.count < 20 else { return false }
            let fields = line.split(separator: "\t")
            if fields.count >= 3, let offset = Int(fields[fields.count - 2]), let length = Int(fields[fields.count - 1]), offset >= 0, length > 0, offset + length <= text.count {
                let entry = String(decoding: text[(text.startIndex + offset)..<(text.startIndex + offset + length)], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !out.contains(entry) { out.append(entry) }
            }
            return true
        }
        return out
    }
    public func words(startingWith text: String, most: Int = 300) -> [String] {
        let key = Self.key(text)
        guard let lines, !key.isEmpty else { return [] }
        var out: [String] = []
        lines.each(from: key) { line in
            guard line.hasPrefix(key), out.count < most else { return false }
            let word = String(line.drop { $0 != " " }.dropFirst().prefix { $0 != "\t" }).trimmingCharacters(in: .whitespaces)
            if out.last != word { out.append(word) }
            return true
        }
        return out
    }
}
