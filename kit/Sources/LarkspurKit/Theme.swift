import Foundation

public enum Appearance: Sendable { case light, dark }

/// The colour of what is chosen or switched on. In the order of the protocol.
public enum AccentColor: String, CaseIterable, Sendable {
    case blue, teal, green, yellow, orange, red, pink, purple, slate

    public var title: String {
        switch self {
        case .blue: tr("Blue")
        case .teal: tr("Teal")
        case .green: tr("Green")
        case .yellow: tr("Yellow")
        case .orange: tr("Orange")
        case .red: tr("Red")
        case .pink: tr("Pink")
        case .purple: tr("Purple")
        case .slate: tr("Slate")
        }
    }
    /// Deep enough for white text on it, and to be seen on a window.
    var light: UInt32 {
        switch self {
        case .blue: 0x3566DB
        case .teal: 0x0E7C86
        case .green: 0x2E7D46
        case .yellow: 0x9C7000
        case .orange: 0xBC540C
        case .red: 0xC93333
        case .pink: 0xC23A78
        case .purple: 0x7B4BC4
        case .slate: 0x5B6675
        }
    }
    var dark: UInt32 {
        switch self {
        case .blue: 0x4C7DF0
        case .teal: 0x21909B
        case .green: 0x3B9357
        case .yellow: 0xE3B341
        case .orange: 0xD2691E
        case .red: 0xE0524A
        case .pink: 0xD95693
        case .purple: 0x9468DC
        case .slate: 0x76839A
        }
    }
    public func color(in appearance: Appearance = Theme.appearance) -> Color { Color(hex: appearance == .dark ? dark : light) }
}

/// Colours and metrics shared by every control.
public struct Theme: Sendable {
    public let text, secondaryText, placeholder, disabledText: Color
    public let accent, onAccent, selection, inactiveSelection: Color
    public let windowBackground, titleBar, sidebar, separator, windowEdge: Color
    public let fieldBackground, fieldBorder: Color
    public let inactiveButton: Color
    /// Buttons, and the empty part of sliders and switches.
    public let controlBackground, track, destructive, disabledKnob: Color

    public static let titleBarHeight = 38.0
    public static let toolbarHeight = 52.0
    public static let panelTitleBarHeight = 26.0
    public static let cornerRadius = 12.0

    /// As the user wants it. The window server says when that changes, and every
    /// window is drawn again.
    public private(set) static var appearance: Appearance = .light
    public private(set) static var accentColor: AccentColor = .blue
    /// Nothing moves that does not have to.
    public private(set) static var reducesMotion = false
    /// Runs after any of these changed.
    @_spi(Shell) public static var onChange: () -> Void = {}

    /// For what lies on a picture and not on windows: it looks the same at any
    /// time of the day. Set before the app starts.
    @_spi(Shell) public nonisolated(unsafe) static var fixedAppearance: Appearance?
    /// An app's own colour, such as the orange of Clock. It shows while the user keeps the
    /// system's blue, as apps on a Mac keep theirs with Multicolor. Set before the app starts.
    public nonisolated(unsafe) static var ownAccent: AccentColor? { didSet { current = make(appearance, accentColor) } }
    private static func make(_ appearance: Appearance, _ accent: AccentColor) -> Theme {
        let shown = accent == .blue ? ownAccent ?? .blue : accent
        return appearance == .dark ? .dark(shown) : .light(shown)
    }

    /// The app is passed on because this may come while it is still being made,
    /// when `Application.shared` would wait for itself.
    static func set(_ appearance: Appearance, _ accent: AccentColor, reducesMotion: Bool, in app: Application) {
        let appearance = fixedAppearance ?? appearance
        guard (appearance, accent, reducesMotion) != (self.appearance, accentColor, self.reducesMotion) else { return }
        (self.appearance, accentColor, self.reducesMotion) = (appearance, accent, reducesMotion)
        current = make(appearance, accent)
        app.themeChanged()
        onChange()
    }

    /// Text and controls start at the right, as in Arabic and Hebrew.
    public static let isRightToLeft: Bool = {
        let environment = ProcessInfo.processInfo.environment
        if let direction = environment["LARKSPUR_DIRECTION"] { return direction == "rtl" }
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        return ["ar", "he", "fa", "ur", "yi", "ps", "sd", "ug", "dv", "ckb"].contains(locale.prefix { $0 != "_" && $0 != "." })
    }()

    public private(set) static var current = light(.blue)

    /// Draws in the colours of the light look, as on paper, and then goes back.
    static func onPaper<T>(_ body: () throws -> T) rethrows -> T {
        let before = current
        current = light(.blue)
        defer { current = before }
        return try body()
    }

    private static func light(_ accent: AccentColor) -> Theme { Theme(
        text: Color(hex: 0x1F2328), secondaryText: Color(hex: 0x646B76),
        placeholder: Color(hex: 0x1F2328, 0.42), disabledText: Color(hex: 0x1F2328, 0.35),
        accent: Color(hex: accent.light), onAccent: Color(hex: 0xFFFFFF),
        selection: Color(hex: accent.light, 0.26), inactiveSelection: Color(hex: 0x000000, 0.12),
        windowBackground: Color(hex: 0xF6F6F8), titleBar: Color(hex: 0xEAEAEE), sidebar: Color(hex: 0xEDEDF1),
        separator: Color(0, 0, 0, 0.10), windowEdge: Color(0, 0, 0, 0.14),
        fieldBackground: Color(hex: 0xFFFFFF), fieldBorder: Color(0, 0, 0, 0.16),
        inactiveButton: Color(hex: 0xCDCDD2),
        controlBackground: Color(hex: 0xFFFFFF), track: Color(hex: 0xDCDCE1), destructive: Color(hex: 0xD0342C), disabledKnob: Color(hex: 0xF0F0F2)) }

    private static func dark(_ accent: AccentColor) -> Theme { Theme(
        text: Color(hex: 0xEDEEF1), secondaryText: Color(hex: 0xA3A9B4),
        placeholder: Color(hex: 0xEDEEF1, 0.40), disabledText: Color(hex: 0xEDEEF1, 0.35),
        accent: Color(hex: accent.dark), onAccent: Color(hex: accent == .yellow ? 0x241C00 : 0xFFFFFF),
        selection: Color(hex: accent.dark, accent == .yellow ? 0.34 : 0.45), inactiveSelection: Color(hex: 0xFFFFFF, 0.16),
        windowBackground: Color(hex: 0x24262B), titleBar: Color(hex: 0x2F3137), sidebar: Color(hex: 0x292B31),
        separator: Color(0, 0, 0, 0.35), windowEdge: Color(1, 1, 1, 0.16),
        fieldBackground: Color(hex: 0x1B1D21), fieldBorder: Color(1, 1, 1, 0.18),
        inactiveButton: Color(hex: 0x55585F),
        controlBackground: Color(hex: 0x3D4047), track: Color(hex: 0x4A4D55), destructive: Color(hex: 0xFF6B61), disabledKnob: Color(hex: 0x8D9098)) }
}
