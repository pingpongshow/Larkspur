import LarkspurKit

/// Paper and ink.
struct PageTheme {
    var name: String, title: String, paper: Color, ink: Color, link: Color, isDark: Bool
    static let all = [
        PageTheme(name: "white", title: tr("White"), paper: Color(1, 1, 1), ink: Color(hex: 0x1B1B1D), link: Color(hex: 0x0A60D8), isDark: false),
        PageTheme(name: "sepia", title: tr("Sepia"), paper: Color(hex: 0xF8F1E1), ink: Color(hex: 0x4A3B28), link: Color(hex: 0x9A5A1E), isDark: false),
        PageTheme(name: "grey", title: tr("Gray"), paper: Color(hex: 0x4A4A4D), ink: Color(hex: 0xE3E3E6), link: Color(hex: 0x9CC4FF), isDark: true),
        PageTheme(name: "night", title: tr("Night"), paper: Color(hex: 0x121214), ink: Color(hex: 0xB9B9BE), link: Color(hex: 0x6FA8FF), isDark: true),
    ]
    /// Those one can choose, with the one that goes with the rest of the screen.
    static let choices = [(name: "auto", title: tr("Auto"))] + all.map { (name: $0.name, title: $0.title) }
    static func named(_ n: String, isDark: Bool) -> PageTheme { all.first { $0.name == n } ?? (isDark ? all[3] : all[0]) }
    var quiet: Color { ink.mixed(with: paper, 0.42) }

    /// The colours words are marked in, and a red line under them.
    static let colors: [(name: String, title: String, light: UInt32, dark: UInt32)] = [("yellow", tr("Yellow"), 0xFFE58A, 0x7A6414), ("green", tr("Green"), 0xBFEBB0, 0x2F6A35), ("blue", tr("Blue"), 0xB5DCFF, 0x245A8C), ("pink", tr("Pink"), 0xFFC4D9, 0x8A3557), ("purple", tr("Purple"), 0xDCC8FF, 0x58407F), ("underline", tr("Underline"), 0xE5383B, 0xFF6B6B)]
    func marker(_ name: String) -> Color { let c = Self.colors.first { $0.name == name } ?? Self.colors[0]; return Color(hex: isDark ? c.dark : c.light) }
    static func isUnderline(_ name: String) -> Bool { name == "underline" }
}
/// Fonts to read with. “book” is what the book itself says.
let readingFonts: [(name: String, title: String, family: String)] = [("book", tr("As in the Book"), "Noto Serif"), ("serif", tr("Serif"), "Noto Serif"), ("sans", tr("Sans"), "Inter"), ("mono", tr("Typewriter"), "JetBrains Mono")]
