import Foundation

public enum Appearance: Sendable { case light, dark }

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

    /// Changing this redraws every window.
    public static var appearance: Appearance = {
        // Until the settings service exists, tests choose with this variable.
        ProcessInfo.processInfo.environment["LARKSPUR_APPEARANCE"] == "dark" ? .dark : .light
    }() {
        didSet { if appearance != oldValue { Application.shared.redrawAllWindows() } }
    }

    /// Nothing moves that does not have to.
    public static let reducesMotion = ProcessInfo.processInfo.environment["LARKSPUR_REDUCE_MOTION"] == "1"

    /// Text and controls start at the right, as in Arabic and Hebrew.
    public static let isRightToLeft: Bool = {
        let environment = ProcessInfo.processInfo.environment
        if let direction = environment["LARKSPUR_DIRECTION"] { return direction == "rtl" }
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        return ["ar", "he", "fa", "ur", "yi", "ps", "sd", "ug", "dv", "ckb"].contains(locale.prefix { $0 != "_" && $0 != "." })
    }()

    public static var current: Theme { appearance == .dark ? dark : light }

    public static let light = Theme(
        text: Color(hex: 0x1F2328), secondaryText: Color(hex: 0x646B76),
        placeholder: Color(hex: 0x1F2328, 0.42), disabledText: Color(hex: 0x1F2328, 0.35),
        accent: Color(hex: 0x3566DB), onAccent: Color(hex: 0xFFFFFF),
        selection: Color(hex: 0x3566DB, 0.26), inactiveSelection: Color(hex: 0x000000, 0.12),
        windowBackground: Color(hex: 0xF6F6F8), titleBar: Color(hex: 0xEAEAEE), sidebar: Color(hex: 0xEDEDF1),
        separator: Color(0, 0, 0, 0.10), windowEdge: Color(0, 0, 0, 0.14),
        fieldBackground: Color(hex: 0xFFFFFF), fieldBorder: Color(0, 0, 0, 0.16),
        inactiveButton: Color(hex: 0xCDCDD2),
        controlBackground: Color(hex: 0xFFFFFF), track: Color(hex: 0xDCDCE1), destructive: Color(hex: 0xD0342C), disabledKnob: Color(hex: 0xF0F0F2))

    public static let dark = Theme(
        text: Color(hex: 0xEDEEF1), secondaryText: Color(hex: 0xA3A9B4),
        placeholder: Color(hex: 0xEDEEF1, 0.40), disabledText: Color(hex: 0xEDEEF1, 0.35),
        accent: Color(hex: 0x4C7DF0), onAccent: Color(hex: 0xFFFFFF),
        selection: Color(hex: 0x4C7DF0, 0.45), inactiveSelection: Color(hex: 0xFFFFFF, 0.16),
        windowBackground: Color(hex: 0x24262B), titleBar: Color(hex: 0x2F3137), sidebar: Color(hex: 0x292B31),
        separator: Color(0, 0, 0, 0.35), windowEdge: Color(1, 1, 1, 0.16),
        fieldBackground: Color(hex: 0x1B1D21), fieldBorder: Color(1, 1, 1, 0.18),
        inactiveButton: Color(hex: 0x55585F),
        controlBackground: Color(hex: 0x3D4047), track: Color(hex: 0x4A4D55), destructive: Color(hex: 0xFF6B61), disabledKnob: Color(hex: 0x8D9098))
}
