import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct CalculatorSettings: Codable, Equatable {
    struct Pair: Codable, Equatable { var from: String, to: String }
    var mode = Mode.basic
    var usesDegrees = true, groupsDigits = true, showsHistory = false
    /// Digits after the point; −1 for as many as there are.
    var places = -1
    var base = 10, width = 64, isSigned = true
    /// What is converted, by the name of the kind, and between what.
    var kind = "length", pairs: [String: Pair] = [:]
    var history: [Entry] = []

    static let store = SettingsStore<CalculatorSettings>("calculator", initial: .init())
    static var now: CalculatorSettings { store.settings }
    static let mostEntries = 200

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        read(.mode, &mode); read(.usesDegrees, &usesDegrees); read(.groupsDigits, &groupsDigits); read(.showsHistory, &showsHistory)
        read(.base, &base); read(.width, &width); read(.isSigned, &isSigned); read(.kind, &kind); read(.pairs, &pairs); read(.history, &history); read(.places, &places)
        if !(-1...15).contains(places) { places = -1 }
        if ![2, 8, 10, 16].contains(base) { base = 10 }
        if ![8, 16, 32, 64].contains(width) { width = 64 }
        history = Array(history.prefix(Self.mostEntries))
    }
}
