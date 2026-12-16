import Foundation
import LarkspurKit

/// English words with what they mean and how they belong together, from WordNet
/// of Princeton University. Its files are read where they lie, so that nothing
/// is loaded for a word but a few lines.
public final class WordNet {
    public static let shared = WordNet()
    public enum Kind: String, CaseIterable, Sendable {
        case noun, verb, adj, adv
        public var title: String { switch self { case .noun: tr("noun", context: "word"); case .verb: tr("verb", context: "word"); case .adj: tr("adjective", context: "word"); case .adv: tr("adverb", context: "word") } }
        init?(letter: Substring) { switch letter { case "n": self = .noun; case "v": self = .verb; case "a", "s": self = .adj; case "r": self = .adv; default: return nil } }
    }
    public enum Relation: CaseIterable, Sendable {
        case opposite, similar, broader, narrower, part, whole, related
        public var title: String {
            switch self {
            case .opposite: tr("Opposite")
            case .similar: tr("Similar")
            case .broader: tr("A kind of")
            case .narrower: tr("Kinds of it")
            case .part: tr("Parts")
            case .whole: tr("Part of")
            case .related: tr("Related")
            }
        }
        init?(_ sign: Substring) {
            switch sign {
            case "!": self = .opposite
            case "&", "^": self = .similar
            case "@", "@i": self = .broader
            case "~", "~i": self = .narrower
            case "%p", "%m", "%s": self = .part
            case "#p", "#m", "#s": self = .whole
            case "+", "\\": self = .related
            default: return nil
            }
        }
    }
    public struct Sense: Equatable, Sendable {
        public var definition: String, examples: [String], synonyms: [String], others: [Relation: [String]]
    }
    public struct Entry: Equatable, Sendable { public var word: String, kind: Kind, senses: [Sense] }

    private let folder: String
    private lazy var index = files { "index." + $0 }
    private lazy var data = files { "data." + $0 }
    private lazy var exceptions = files { $0 + ".exc" }
    private lazy var counts = Lines(folder + "/cntlist.rev")
    public init(_ folder: String = "/usr/share/wordnet") { self.folder = folder }
    private func files(_ name: (String) -> String) -> [Kind: Lines] {
        Dictionary(uniqueKeysWithValues: Kind.allCases.compactMap { kind in Lines(folder + "/" + name(kind.rawValue)).map { (kind, $0) } })
    }
    public var isThere: Bool { !index.isEmpty }

    /// A file of sorted lines.
    final class Lines {
        private let bytes: Data
        init?(_ path: String) {
            guard let bytes = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped), !bytes.isEmpty else { return nil }
            self.bytes = bytes
        }
        /// The line that has the byte at `at`, with where the next one starts.
        func line(at: Int) -> (text: String, next: Int) {
            bytes.withUnsafeBytes { b in
                var end = at
                while end < b.count, b[end] != 10 { end += 1 }
                return (String(decoding: b[at..<end], as: UTF8.self), end + 1)
            }
        }
        /// Where the first line starts that is not before `key`.
        func start(of key: String) -> Int {
            let key = Array(key.utf8)
            return bytes.withUnsafeBytes { b in
                var low = 0, high = b.count
                while low < high {
                    let middle = (low + high) / 2
                    var start = middle
                    while start > low, b[start - 1] != 10 { start -= 1 }
                    var i = 0
                    while i < key.count, start + i < b.count, b[start + i] == key[i] { i += 1 }
                    let isBefore = i < key.count && (start + i >= b.count || b[start + i] < key[i])
                    if isBefore {
                        low = middle
                        while low < b.count, b[low] != 10 { low += 1 }
                        low = min(low + 1, b.count)
                        if low > high { low = high }
                    } else { high = start }
                }
                return low
            }
        }
        func line(_ word: String) -> String? {
            let at = start(of: word + " ")
            guard at < bytes.count else { return nil }
            let text = line(at: at).text
            return text.hasPrefix(word + " ") ? text : nil
        }
        /// As long as `body` wants more.
        func each(from key: String, _ body: (String) -> Bool) {
            var at = start(of: key)
            while at < bytes.count { let (text, next) = line(at: at); if !body(text) { return }; at = next }
        }
    }

    /// As it is in the files.
    static func key(_ word: String) -> String {
        word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace).joined(separator: "_")
    }
    static func shown(_ word: some StringProtocol) -> String {
        // "galore(ip)" tells where an adjective may stand.
        (word.hasSuffix(")") ? String(word.prefix { $0 != "(" }) : String(word)).replacingOccurrences(of: "_", with: " ")
    }

    /// What is known about a word, or about the one that it is a form of.
    public func entries(_ word: String) -> [Entry] {
        let key = Self.key(word)
        guard !key.isEmpty else { return [] }
        var out: [(Entry, Int)] = []
        for kind in Kind.allCases {
            for base in bases(key, kind) {
                guard let entry = entry(base, kind), !out.contains(where: { $0.0 == entry }) else { continue }
                // The word itself comes before others that it is a form of.
                out.append((entry, use(base, kind) + (base == key ? 1_000_000 : 0)))
            }
        }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }
    public func knows(_ word: String) -> Bool { let key = Self.key(word); return !key.isEmpty && Kind.allCases.contains { index[$0]?.line(key) != nil } }

    private func entry(_ key: String, _ kind: Kind) -> Entry? {
        guard let fields = index[kind]?.line(key)?.split(separator: " "), fields.count > 4, let count = Int(fields[2]) else { return nil }
        let synsets = fields.suffix(count).compactMap { Int($0) }.compactMap { synset($0, kind) }
        let senses = synsets.map { sense($0, of: key) }
        // With its capital letters if it always has them.
        let written = synsets.compactMap { s in s.words.first { $0.lowercased() == key } }
        let word = written.first.map { first in written.allSatisfy { $0 == first } ? first : key } ?? key
        return Entry(word: Self.shown(word), kind: kind, senses: senses)
    }

    private struct Synset { var words: [String], pointers: [(Relation, offset: Int, kind: Kind, from: Int, to: Int)], gloss: String }
    private func synset(_ offset: Int, _ kind: Kind) -> Synset? {
        guard let line = data[kind]?.line(at: offset).text, let bar = line.range(of: " | ") else { return nil }
        let fields = line[..<bar.lowerBound].split(separator: " ")
        guard fields.count > 4, let count = Int(fields[3], radix: 16), fields.count > 4 + 2 * count, let pointers = Int(fields[4 + 2 * count]) else { return nil }
        let words = (0..<count).map { i in let w = fields[4 + 2 * i]; return w.hasSuffix(")") ? String(w.prefix { $0 != "(" }) : String(w) }
        let first = 5 + 2 * count
        let links = (0..<pointers).compactMap { i -> (Relation, offset: Int, kind: Kind, from: Int, to: Int)? in
            let at = first + 4 * i
            guard at + 3 < fields.count, let relation = Relation(fields[at]), let offset = Int(fields[at + 1]), let kind = Kind(letter: fields[at + 2]), let ends = Int(fields[at + 3], radix: 16) else { return nil }
            return (relation, offset, kind, ends >> 8, ends & 255)
        }
        return Synset(words: words, pointers: links, gloss: String(line[bar.upperBound...]))
    }
    private func sense(_ synset: Synset, of key: String) -> Sense {
        let own = (synset.words.firstIndex { $0.lowercased() == key } ?? -1) + 1
        var others: [Relation: [String]] = [:]
        for (relation, offset, kind, from, to) in synset.pointers {
            // Some hold for one word only, the rest for all of them.
            guard from == 0 || from == own, others[relation, default: []].count < 24, let other = self.synset(offset, kind) else { continue }
            let word = Self.shown(to > 0 && to <= other.words.count ? other.words[to - 1] : other.words[0])
            if word.lowercased() != Self.shown(key), !others[relation, default: []].contains(word) { others[relation, default: []].append(word) }
        }
        let (definition, examples) = Self.parts(synset.gloss)
        return Sense(definition: definition, examples: examples, synonyms: synset.words.filter { $0.lowercased() != key }.map(Self.shown), others: others)
    }
    /// What it means, and the examples in quotation marks.
    static func parts(_ gloss: String) -> (String, [String]) {
        let gloss = gloss.trimmingCharacters(in: .whitespaces)
        var definition = gloss, examples: [String] = []
        if let quote = gloss.range(of: "; \"") ?? (gloss.hasPrefix("\"") ? nil : gloss.range(of: ": \"")) {
            definition = String(gloss[..<quote.lowerBound])
            for part in gloss[gloss.index(quote.lowerBound, offsetBy: 2)...].components(separatedBy: "; \"") {
                let text = part.trimmingCharacters(in: CharacterSet(charactersIn: "\" ;"))
                if !text.isEmpty { examples.append(text.replacingOccurrences(of: "\"", with: "")) }
            }
        }
        // Typewriter signs become those of print.
        func printed(_ text: String) -> String { text.replacingOccurrences(of: "`", with: "‘").replacingOccurrences(of: "'", with: "’").replacingOccurrences(of: "--", with: "—") }
        return (printed(definition), examples.map(printed))
    }

    /// How often it was found in texts as this kind of word.
    private func use(_ key: String, _ kind: Kind) -> Int {
        let number = switch kind { case .noun: "1"; case .verb: "2"; case .adj: "35"; case .adv: "4" }
        var most = 0
        counts?.each(from: key + "%") { line in
            guard line.hasPrefix(key + "%") else { return false }
            let after = line.dropFirst(key.utf8.count + 1)
            if let first = after.first, number.contains(first), let count = line.split(separator: " ").last.flatMap({ Int($0) }) { most += count }
            return true
        }
        return most
    }

    private static let endings: [Kind: [(String, String)]] = [
        .noun: [("s", ""), ("ses", "s"), ("xes", "x"), ("zes", "z"), ("ches", "ch"), ("shes", "sh"), ("men", "man"), ("ies", "y")],
        .verb: [("s", ""), ("ies", "y"), ("es", "e"), ("es", ""), ("ed", "e"), ("ed", ""), ("ing", "e"), ("ing", "")],
        .adj: [("er", ""), ("est", ""), ("er", "e"), ("est", "e")], .adv: []]
    /// The word, and what it may be a form of: "geese", "running".
    private func bases(_ key: String, _ kind: Kind) -> [String] {
        var out = [key]
        if let line = exceptions[kind]?.line(key) { return out + line.split(separator: " ").dropFirst().map(String.init) }
        for (ending, new) in Self.endings[kind]! where key.hasSuffix(ending) && key.count > ending.count + 1 {
            let base = key.dropLast(ending.count) + new
            if index[kind]?.line(String(base)) != nil { out.append(String(base)) }
            // "stopped"
            if new.isEmpty, ending != "s", let last = base.last, base.dropLast().last == last, index[kind]?.line(String(base.dropLast())) != nil { out.append(String(base.dropLast())) }
        }
        return out
    }

    /// Words that start so, in their order.
    public func words(startingWith text: String, most: Int = 300) -> [String] {
        let key = Self.key(text)
        guard !key.isEmpty else { return [] }
        var all = Set<String>()
        for kind in Kind.allCases {
            var count = 0
            index[kind]?.each(from: key) { line in
                guard line.hasPrefix(key), count < most else { return false }
                all.insert(String(line.prefix { $0 != " " }))
                count += 1
                return true
            }
        }
        return all.sorted().prefix(most).map(Self.shown)
    }
    /// Words that are one slip away from it, the most used ones first.
    public func near(_ text: String, most: Int = 12) -> [String] {
        let key = Array(Self.key(text)), letters = Array("abcdefghijklmnopqrstuvwxyz")
        guard key.count > 2, key.count < 30 else { return [] }
        var tries = Set<String>()
        for i in 0...key.count {
            let head = key[..<i], tail = key[i...]
            for c in letters { tries.insert(String(head + [c] + tail)); if i < key.count { tries.insert(String(head + [c] + tail.dropFirst())) } }
            if i < key.count { tries.insert(String(head + tail.dropFirst())) }
            if i + 1 < key.count { tries.insert(String(head + [key[i + 1], key[i]] + key[(i + 2)...])) }
        }
        tries.remove(String(key))
        return tries.filter { word in Kind.allCases.contains { index[$0]?.line(word) != nil } }
            .map { word in (word, Kind.allCases.reduce(0) { $0 + use(word, $1) }) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(most).map { Self.shown($0.0) }
    }
}
