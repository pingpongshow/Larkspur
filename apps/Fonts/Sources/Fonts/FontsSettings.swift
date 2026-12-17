import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct FontsSettings: Codable, Equatable {
    /// Fonts that the user puts together, by the names of their families, as collections on the Mac.
    struct Collection: Codable, Equatable {
        var id = UUID().uuidString
        var name: String
        var families: [String] = []
    }
    /// Without one of the user, it is a sentence in a language that the font has.
    var sample = "", size = 36.0
    var collections: [Collection] = []
    static let store = SettingsStore<FontsSettings>("fonts", initial: .init())
    static let sizes = 10.0...160.0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sample = (try? c.decode(String.self, forKey: .sample)) ?? ""
        size = min(max((try? c.decode(Double.self, forKey: .size)) ?? 36, Self.sizes.lowerBound), Self.sizes.upperBound)
        collections = (try? c.decode([Collection].self, forKey: .collections)) ?? []
    }
    /// "Collection", or with a number if there is one already.
    func freeName(_ base: String) -> String {
        let names = Set(collections.map { $0.name.lowercased() })
        var name = base, n = 2
        while names.contains(name.lowercased()) { name = "\(base) \(n)"; n += 1 }
        return name
    }
}

/// Opened font files, as long as they are in use.
enum Files {
    private static var all: [String: FontFile] = [:], order: [String] = []
    private static let lock = NSLock()
    /// For any thread.
    static func file(_ face: Face) -> FontFile? {
        let key = "\(face.path)#\(face.index)"
        lock.lock()
        defer { lock.unlock() }
        if let file = all[key] { return file }
        guard let file = FontFile(face.path, index: face.index) else { return nil }
        (all[key], order) = (file, order + [key])
        if order.count > 160 { all[order.removeFirst()] = nil }
        return file
    }
    /// What can be written with it.
    static func sample(_ face: Face, letters: Bool = false, in wanted: Script? = nil) -> String {
        guard let file = file(face) else { return "" }
        func has(_ text: String) -> Bool { text.unicodeScalars.allSatisfy { $0 == " " || file.has($0.value) } }
        for script in (wanted.map { [$0] } ?? []) + Script.allCases where face.languages.contains(script.rawValue) || script == .latin {
            let sample = letters ? script.sample.letters : script.sample.sentence
            if has(sample) { return sample }
        }
        if has("😀🌸🍋") { return letters ? "😀🌸" : "😀🌸🍋🚲🎈" }
        // Signs, or a script that is not known here.
        let own = file.characters.filter { c in c > 0xA0 && Unicode.Scalar(c).map { s in !s.properties.isWhitespace && s.properties.generalCategory != .control && s.properties.generalCategory != .format && s.properties.generalCategory != .nonspacingMark && s.properties.generalCategory != .spacingMark } ?? false }
        let better = own.filter { Unicode.Scalar($0)!.properties.isAlphabetic }
        return String(String.UnicodeScalarView((better.count > 1 ? better : own).prefix(letters ? 2 : 24).compactMap(Unicode.Scalar.init)))
    }
}
