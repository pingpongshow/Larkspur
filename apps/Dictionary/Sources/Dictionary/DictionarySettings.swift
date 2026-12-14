import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct DictionarySettings: Codable, Equatable {
    /// The latest first.
    var recent: [String] = [], size = 15.0
    static let store = SettingsStore<DictionarySettings>("dictionary", initial: .init())
    static let sizes = 11.0...24.0
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recent = (try? c.decode([String].self, forKey: .recent)) ?? []
        size = min(max((try? c.decode(Double.self, forKey: .size)) ?? 15, Self.sizes.lowerBound), Self.sizes.upperBound)
    }
    mutating func saw(_ word: String) {
        recent.removeAll { $0 == word }
        recent.insert(word, at: 0)
        recent = Array(recent.prefix(40))
    }
}

/// A word that another program asks about: "dict:word", or as RFC 2229 has it
/// "dict://server/d:word".
func word(ofAddress address: String) -> String? {
    guard address.lowercased().hasPrefix("dict:") else { return nil }
    var rest = Substring(address.dropFirst(5))
    if rest.hasPrefix("//") { rest = rest.dropFirst(2).drop { $0 != "/" }.dropFirst() }
    while rest.hasPrefix("/") { rest = rest.dropFirst() }
    if rest.hasPrefix("d:") || rest.hasPrefix("m:") { rest = rest.dropFirst(2).prefix { $0 != ":" } }
    let word = (rest.removingPercentEncoding ?? String(rest)).trimmingCharacters(in: .whitespacesAndNewlines)
    return word.isEmpty || word.count > 100 ? nil : word
}
