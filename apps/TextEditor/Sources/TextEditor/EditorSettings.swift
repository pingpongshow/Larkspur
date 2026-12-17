import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct EditorSettings: Codable, Equatable {
    enum Opens: String, Codable, CaseIterable {
        case windows, tabs
        var title: String { self == .windows ? tr("In a new window") : tr("In a new tab") }
    }
    var font = "JetBrains Mono", size = 13.0
    /// What new documents are, and the font of rich text: empty for that of the desktop.
    var newFormat = Document.Format.rich, richFont = "", richSize = 12.0
    var wraps = true, showsNumbers = false, showsStatus = true, indents = true
    var tabWidth = 4, usesSpaces = false
    var opens = Opens.windows
    /// The files opened last, the newest first.
    var recent: [String] = []

    static let sizes = 8.0...48.0, widths = [2, 3, 4, 6, 8]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.font, &font); get(.size, &size); get(.wraps, &wraps); get(.showsNumbers, &showsNumbers); get(.showsStatus, &showsStatus)
        get(.indents, &indents); get(.tabWidth, &tabWidth); get(.usesSpaces, &usesSpaces); get(.opens, &opens); get(.recent, &recent)
        get(.newFormat, &newFormat); get(.richFont, &richFont); get(.richSize, &richSize)
        richSize = max(Self.sizes.lowerBound, min(Self.sizes.upperBound, richSize))
        size = max(Self.sizes.lowerBound, min(Self.sizes.upperBound, size))
        tabWidth = max(1, min(16, tabWidth))
    }
    static let store = SettingsStore("text-editor", initial: EditorSettings())
    static var now: EditorSettings { store.settings }
    static func change(_ edit: (inout EditorSettings) -> Void) { store.change(edit) }
    static func opened(_ path: String) { change { $0.recent = Array(([path] + $0.recent.filter { $0 != path }).prefix(15)) } }

    /// The families to choose from: letters of one width, and that of the desktop.
    static var families: [String] {
        let fixed = GridFont.families(), plain = Font(size: 13).family
        return [plain] + fixed.filter { $0 != plain }
    }
}
