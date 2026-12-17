import CTerminal
import Foundation
import LarkspurKit
import LarkspurSystem

struct ColorTheme {
    /// Kept in the settings.
    var name: String
    /// As the settings show it.
    var title: String {
        switch name {
        case "Basic": tr("Basic", context: "theme")
        case "Midnight": tr("Midnight", context: "theme")
        case "Ocean": tr("Ocean", context: "theme")
        case "Meadow": tr("Meadow", context: "theme")
        case "Paper": tr("Paper", context: "theme")
        case "Contrast": tr("Contrast", context: "theme")
        default: name
        }
    }
    var text, background, cursor, selection: UInt32
    /// Black, red, green, yellow, blue, magenta, cyan, white, and the same brighter.
    var colors: [UInt32]
    var isDark: Bool { (background >> 16 & 255) + (background >> 8 & 255) + (background & 255) < 384 }
    /// As the engine wants them.
    var palette: [UInt32] { (colors + [text, background, cursor]).map { 0xff00_0000 | $0 } }

    private static let onLight: [UInt32] = [0x1d1d1f, 0xc4261d, 0x1e7a27, 0x8f6400, 0x1f5fd0, 0xa035a3, 0x0f7681, 0x8e8e93,
                                            0x5e5e63, 0xde3b30, 0x2f9a38, 0xab7a00, 0x3d7bf0, 0xc04fc3, 0x178f9c, 0xb4b4ba]
    private static let onDark: [UInt32] = [0x4a4b51, 0xff6b60, 0x63d06a, 0xe5c04b, 0x66a3ff, 0xdd7fe0, 0x55cfdb, 0xc9cace,
                                           0x7d7e85, 0xff8f86, 0x86e38b, 0xf3d774, 0x8dbbff, 0xeba3ee, 0x84e3ec, 0xffffff]
    static let light = ColorTheme(name: "Basic", text: 0x1d1d1f, background: 0xffffff, cursor: 0x7a7a80, selection: 0xb4d3fb, colors: onLight)
    static let dark = ColorTheme(name: "Basic", text: 0xe6e6e8, background: 0x1e1f22, cursor: 0xb4b4ba, selection: 0x3d5a86, colors: onDark)
    /// The first one follows the light and dark look.
    static let all = [
        light,
        ColorTheme(name: "Larkspur", text: 0xece6fa, background: 0x2a2142, cursor: 0xb79cf5, selection: 0x57469a, colors: onDark),
        ColorTheme(name: "Midnight", text: 0xd6dff2, background: 0x0f1a30, cursor: 0x7fa6f0, selection: 0x2d4a80, colors: onDark),
        ColorTheme(name: "Ocean", text: 0xffffff, background: 0x1c4f86, cursor: 0xbfe0ff, selection: 0x3a73ad,
                   colors: [0x0f2f52, 0xffa99f, 0x93eb97, 0xffdf7a, 0xa9ceff, 0xf3b4f5, 0x8eecf3, 0xe4ecf5, 0x9ab6d4, 0xffb5ad, 0xb2f3b5, 0xffe99f, 0xc6deff, 0xf8cdf9, 0xb3f3f8, 0xffffff]),
        ColorTheme(name: "Meadow", text: 0x7be889, background: 0x0c140d, cursor: 0x4fd160, selection: 0x24582c, colors: onDark),
        ColorTheme(name: "Paper", text: 0x4a3f35, background: 0xf7f1e1, cursor: 0xa08c70, selection: 0xe3d2a6, colors: onLight),
        ColorTheme(name: "Contrast", text: 0xffffff, background: 0x000000, cursor: 0xffffff, selection: 0x2a62c9, colors: onDark),
    ]
}

struct TerminalSettings: Codable, Equatable {
    enum Cursor: String, Codable, CaseIterable {
        case block, bar, underline
        var title: String { switch self { case .block: tr("Block"); case .bar: tr("Vertical Bar"); case .underline: tr("Underline", context: "cursor") } }
        var shape: lt_cursor_shape { switch self { case .block: LT_CURSOR_BLOCK; case .bar: LT_CURSOR_BAR; case .underline: LT_CURSOR_UNDERLINE } }
    }
    enum AtEnd: String, Codable, CaseIterable {
        case close, closeIfClean, stay
        var title: String { switch self { case .close: tr("Close the window"); case .closeIfClean: tr("Close if the shell ended without an error"); case .stay: tr("Don’t close the window") } }
    }
    var theme = "Basic", font = "JetBrains Mono", size = 12.0
    var cursor = Cursor.block, blinks = true
    var columns = 80, lines = 24
    /// Lines kept above the window.
    var history = 10_000
    var atEnd = AtEnd.closeIfClean
    var rings = true
    /// New windows and tabs start where the one in front is.
    var keepsFolder = true
    /// What was last run with New Command.
    var lastCommand = ""

    static let sizes = 8.0...40.0, histories = [1_000, 10_000, 100_000]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.theme, &theme); get(.font, &font); get(.size, &size); get(.cursor, &cursor); get(.blinks, &blinks)
        get(.columns, &columns); get(.lines, &lines); get(.history, &history); get(.atEnd, &atEnd); get(.rings, &rings); get(.keepsFolder, &keepsFolder); get(.lastCommand, &lastCommand)
        size = max(Self.sizes.lowerBound, min(Self.sizes.upperBound, size))
        (columns, lines, history) = (max(20, min(400, columns)), max(4, min(200, lines)), max(0, min(1_000_000, history)))
    }
    var colors: ColorTheme {
        let chosen = ColorTheme.all.first { $0.name == theme } ?? .light
        return chosen.name == ColorTheme.light.name && Theme.appearance == .dark ? .dark : chosen
    }

    static let store = SettingsStore("terminal", initial: TerminalSettings())
    static var now: TerminalSettings { store.settings }
    static func change(_ edit: (inout TerminalSettings) -> Void) { store.change(edit) }
}
