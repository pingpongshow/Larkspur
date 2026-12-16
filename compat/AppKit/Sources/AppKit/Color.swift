import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// A color. The named colors of the system follow Larkspur's theme, light or dark,
/// at the moment they are used, as dynamic colors do in AppKit.
open class NSColor: NSObject, NSCopying, @unchecked Sendable {
    private enum Kind { case fixed(CGFloat, CGFloat, CGFloat, CGFloat), dynamic(String, (Bool) -> Color), provider((NSAppearance) -> NSColor), pattern(NSImage) }
    private let kind: Kind
    private init(_ kind: Kind) { self.kind = kind }

    public init(srgbRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { kind = .fixed(r, g, b, a) }
    public convenience init(red r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { self.init(srgbRed: r, green: g, blue: b, alpha: a) }
    public convenience init(calibratedRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { self.init(srgbRed: r, green: g, blue: b, alpha: a) }
    public convenience init(deviceRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { self.init(srgbRed: r, green: g, blue: b, alpha: a) }
    public convenience init(displayP3Red r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { self.init(srgbRed: r, green: g, blue: b, alpha: a) }
    public convenience init(white w: CGFloat, alpha a: CGFloat) { self.init(srgbRed: w, green: w, blue: w, alpha: a) }
    public convenience init(calibratedWhite w: CGFloat, alpha a: CGFloat) { self.init(white: w, alpha: a) }
    public convenience init(deviceWhite w: CGFloat, alpha a: CGFloat) { self.init(white: w, alpha: a) }
    public convenience init(genericGamma22White w: CGFloat, alpha a: CGFloat) { self.init(white: w, alpha: a) }
    public convenience init(hue h: CGFloat, saturation s: CGFloat, brightness v: CGFloat, alpha a: CGFloat) {
        let i = Int(h * 6) % 6, f = h * 6 - floor(h * 6)
        let (p, q, t) = (v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s))
        let (r, g, b): (CGFloat, CGFloat, CGFloat) = [(v, t, p), (q, v, p), (p, v, t), (p, q, v), (t, p, v), (v, p, q)][max(0, i)]
        self.init(srgbRed: r, green: g, blue: b, alpha: a)
    }
    public convenience init(calibratedHue h: CGFloat, saturation s: CGFloat, brightness b: CGFloat, alpha a: CGFloat) { self.init(hue: h, saturation: s, brightness: b, alpha: a) }
    public convenience init(deviceHue h: CGFloat, saturation s: CGFloat, brightness b: CGFloat, alpha a: CGFloat) { self.init(hue: h, saturation: s, brightness: b, alpha: a) }
    public convenience init(cgColor: CGColor) { self.init(srgbRed: cgColor.red, green: cgColor.green, blue: cgColor.blue, alpha: cgColor.alpha) }
    public convenience init?(_ cgColor: CGColor) { self.init(cgColor: cgColor) }
    public convenience init(name: NSColor.Name?, dynamicProvider: @escaping (NSAppearance) -> NSColor) { self.init(.provider(dynamicProvider)) }
    public convenience init(patternImage image: NSImage) { self.init(.pattern(image)) }
    /// A color from an asset catalog; apps' catalogs are read from their resources.
    public convenience init?(named name: NSColor.Name, bundle: Bundle? = nil) {
        guard let c = AssetCatalog.color(name, bundle ?? .app) else { return nil }
        self.init(.provider({ c($0.isDark) }))
    }
    public required convenience init?(coder: NSCoder) { self.init(white: 0, alpha: 1) }

    static func theme(_ name: String, _ pick: @escaping (Theme) -> Color) -> NSColor {
        NSColor(.dynamic(name, { _ in pick(Theme.current) }))
    }
    static func pair(_ name: String, _ light: UInt32, _ dark: UInt32, _ alpha: Double = 1) -> NSColor {
        NSColor(.dynamic(name, { $0 ? Color(hex: dark, alpha) : Color(hex: light, alpha) }))
    }

    /// The color now, in the current appearance.
    var resolved: Color {
        switch kind {
        case .fixed(let r, let g, let b, let a): Color(Double(r), Double(g), Double(b), Double(a))
        case .dynamic(_, let f): f(NSAppearance.currentDrawing.isDark)
        case .provider(let f): f(NSAppearance.currentDrawing).resolved
        case .pattern(let image): image.averageColor
        }
    }
    var kit: Color { resolved }
    var patternImage: NSImage? { if case .pattern(let i) = kind { i } else { nil } }

    public var cgColor: CGColor { let c = resolved; return CGColor(red: c.r, green: c.g, blue: c.b, alpha: c.a) }
    public var redComponent: CGFloat { resolved.r }
    public var greenComponent: CGFloat { resolved.g }
    public var blueComponent: CGFloat { resolved.b }
    public var alphaComponent: CGFloat { resolved.a }
    public var whiteComponent: CGFloat { let c = resolved; return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b }
    public var hueComponent: CGFloat { hsb.h }
    public var saturationComponent: CGFloat { hsb.s }
    public var brightnessComponent: CGFloat { hsb.b }
    public var numberOfComponents: Int { 4 }
    private var hsb: (h: CGFloat, s: CGFloat, b: CGFloat) {
        let c = resolved, mx = max(c.r, c.g, c.b), mn = min(c.r, c.g, c.b), d = mx - mn
        var h: Double = 0
        if d > 0 { h = mx == c.r ? (c.g - c.b) / d : mx == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d; h /= 6; if h < 0 { h += 1 } }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }
    public func getRed(_ r: UnsafeMutablePointer<CGFloat>?, green g: UnsafeMutablePointer<CGFloat>?, blue b: UnsafeMutablePointer<CGFloat>?, alpha a: UnsafeMutablePointer<CGFloat>?) {
        let c = resolved; r?.pointee = c.r; g?.pointee = c.g; b?.pointee = c.b; a?.pointee = c.a
    }
    public func getHue(_ h: UnsafeMutablePointer<CGFloat>?, saturation s: UnsafeMutablePointer<CGFloat>?, brightness b: UnsafeMutablePointer<CGFloat>?, alpha a: UnsafeMutablePointer<CGFloat>?) {
        let v = hsb; h?.pointee = v.h; s?.pointee = v.s; b?.pointee = v.b; a?.pointee = resolved.a
    }
    public func getWhite(_ w: UnsafeMutablePointer<CGFloat>?, alpha a: UnsafeMutablePointer<CGFloat>?) { w?.pointee = whiteComponent; a?.pointee = resolved.a }

    public func withAlphaComponent(_ alpha: CGFloat) -> NSColor {
        switch kind {
        case .fixed(let r, let g, let b, _): NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        default: NSColor(.provider({ appearance in
            var c = Color(0, 0, 0)
            appearance.performAsCurrentDrawingAppearance { c = self.resolved }
            return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
        }))
        }
    }
    public func blended(withFraction f: CGFloat, of other: NSColor) -> NSColor? {
        let a = resolved, b = other.resolved
        return NSColor(srgbRed: a.r + (b.r - a.r) * f, green: a.g + (b.g - a.g) * f, blue: a.b + (b.b - a.b) * f, alpha: a.a + (b.a - a.a) * f)
    }
    public func highlight(withLevel level: CGFloat) -> NSColor? { blended(withFraction: level, of: .white) }
    public func shadow(withLevel level: CGFloat) -> NSColor? { blended(withFraction: level, of: .black) }
    public func usingColorSpace(_ space: NSColorSpace) -> NSColor? { let c = resolved; return NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }
    public func usingColorSpaceName(_ name: NSColorSpaceName) -> NSColor? { usingColorSpace(.sRGB) }
    public func usingType(_ type: NSColor.ColorType) -> NSColor? { usingColorSpace(.sRGB) }
    public var colorSpace: NSColorSpace { .sRGB }
    public var type: NSColor.ColorType { if case .fixed = kind { .componentBased } else { .catalog } }
    public enum ColorType: Int, Sendable { case componentBased, pattern, catalog }

    /// Makes this the color of what is filled and stroked next.
    open func set() { setFill(); setStroke() }
    open func setFill() { NSGraphicsContext.current?.cgContext.setFillColor(cgColor) }
    open func setStroke() { NSGraphicsContext.current?.cgContext.setStrokeColor(cgColor) }
    public func copy(with zone: NSZone? = nil) -> Any { self }

    open override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? NSColor else { return false }
        if o === self { return true }
        if case .fixed = kind, case .fixed = o.kind { return resolved == o.resolved }
        // Named colors of the system are one color however often they are asked for.
        if case .dynamic(let a, _) = kind, case .dynamic(let b, _) = o.kind { return a == b }
        return false
    }
    open override var hash: Int {
        if case .fixed = kind { let c = resolved; return Int(c.r * 255) << 24 | Int(c.g * 255) << 16 | Int(c.b * 255) << 8 | Int(c.a * 255) }
        if case .dynamic(let name, _) = kind { return name.hashValue }
        return ObjectIdentifier(self).hashValue
    }
    open override var description: String {
        switch kind {
        case .dynamic(let name, _): return "Catalog color: System \(name)"
        default: let c = resolved; return "sRGB IEC61966-2.1 colorspace \(c.r) \(c.g) \(c.b) \(c.a)"
        }
    }

    public typealias Name = String

    // Plain colors.
    /// A color by the name Interface Builder gives it, such as `labelColor` or `systemBlueColor`.
    static func system(named name: String) -> NSColor? {
        switch name.hasSuffix("Color") && !NSColor.systemNames.contains(name) ? String(name.dropLast(5)) : name {
        case "alternateSelectedControlColor": return .alternateSelectedControlColor
        case "alternateSelectedControlTextColor": return .alternateSelectedControlTextColor
        case "black": return .black
        case "blue": return .blue
        case "brown": return .brown
        case "clear": return .clear
        case "controlAccentColor": return .controlAccentColor
        case "controlBackgroundColor": return .controlBackgroundColor
        case "controlColor": return .controlColor
        case "controlTextColor": return .controlTextColor
        case "cyan": return .cyan
        case "darkGray": return .darkGray
        case "disabledControlTextColor": return .disabledControlTextColor
        case "findHighlightColor": return .findHighlightColor
        case "gray": return .gray
        case "green": return .green
        case "gridColor": return .gridColor
        case "headerColor": return .headerColor
        case "headerTextColor": return .headerTextColor
        case "highlightColor": return .highlightColor
        case "keyboardFocusIndicatorColor": return .keyboardFocusIndicatorColor
        case "labelColor": return .labelColor
        case "lightGray": return .lightGray
        case "linkColor": return .linkColor
        case "magenta": return .magenta
        case "orange": return .orange
        case "placeholderTextColor": return .placeholderTextColor
        case "purple": return .purple
        case "quaternaryLabelColor": return .quaternaryLabelColor
        case "quaternarySystemFill": return .quaternarySystemFill
        case "red": return .red
        case "scrubberTexturedBackground": return .scrubberTexturedBackground
        case "secondaryLabelColor": return .secondaryLabelColor
        case "secondarySelectedControlColor": return .secondarySelectedControlColor
        case "secondarySystemFill": return .secondarySystemFill
        case "selectedContentBackgroundColor": return .selectedContentBackgroundColor
        case "selectedControlColor": return .selectedControlColor
        case "selectedControlTextColor": return .selectedControlTextColor
        case "selectedMenuItemTextColor": return .selectedMenuItemTextColor
        case "selectedTextBackgroundColor": return .selectedTextBackgroundColor
        case "selectedTextColor": return .selectedTextColor
        case "separatorColor": return .separatorColor
        case "shadowColor": return .shadowColor
        case "systemBlue": return .systemBlue
        case "systemBrown": return .systemBrown
        case "systemCyan": return .systemCyan
        case "systemFill": return .systemFill
        case "systemGray": return .systemGray
        case "systemGreen": return .systemGreen
        case "systemIndigo": return .systemIndigo
        case "systemMint": return .systemMint
        case "systemOrange": return .systemOrange
        case "systemPink": return .systemPink
        case "systemPurple": return .systemPurple
        case "systemRed": return .systemRed
        case "systemTeal": return .systemTeal
        case "systemYellow": return .systemYellow
        case "tertiaryLabelColor": return .tertiaryLabelColor
        case "tertiarySystemFill": return .tertiarySystemFill
        case "textBackgroundColor": return .textBackgroundColor
        case "textColor": return .textColor
        case "underPageBackgroundColor": return .underPageBackgroundColor
        case "unemphasizedSelectedContentBackgroundColor": return .unemphasizedSelectedContentBackgroundColor
        case "unemphasizedSelectedTextBackgroundColor": return .unemphasizedSelectedTextBackgroundColor
        case "white": return .white
        case "windowBackgroundColor": return .windowBackgroundColor
        case "windowFrameTextColor": return .windowFrameTextColor
        case "yellow": return .yellow
        default: return nil
        }
    }
    static let systemNames: Set<String> = ["alternateSelectedControlColor", "alternateSelectedControlTextColor", "black", "blue", "brown", "clear", "controlAccentColor", "controlBackgroundColor", "controlColor", "controlTextColor", "cyan", "darkGray", "disabledControlTextColor", "findHighlightColor", "gray", "green", "gridColor", "headerColor", "headerTextColor", "highlightColor", "keyboardFocusIndicatorColor", "labelColor", "lightGray", "linkColor", "magenta", "orange", "placeholderTextColor", "purple", "quaternaryLabelColor", "quaternarySystemFill", "red", "scrubberTexturedBackground", "secondaryLabelColor", "secondarySelectedControlColor", "secondarySystemFill", "selectedContentBackgroundColor", "selectedControlColor", "selectedControlTextColor", "selectedMenuItemTextColor", "selectedTextBackgroundColor", "selectedTextColor", "separatorColor", "shadowColor", "systemBlue", "systemBrown", "systemCyan", "systemFill", "systemGray", "systemGreen", "systemIndigo", "systemMint", "systemOrange", "systemPink", "systemPurple", "systemRed", "systemTeal", "systemYellow", "tertiaryLabelColor", "tertiarySystemFill", "textBackgroundColor", "textColor", "underPageBackgroundColor", "unemphasizedSelectedContentBackgroundColor", "unemphasizedSelectedTextBackgroundColor", "white", "windowBackgroundColor", "windowFrameTextColor", "yellow"]
    public static let black = NSColor(white: 0, alpha: 1), white = NSColor(white: 1, alpha: 1), clear = NSColor(white: 0, alpha: 0)
    public static let darkGray = NSColor(white: 1.0 / 3, alpha: 1), gray = NSColor(white: 0.5, alpha: 1), lightGray = NSColor(white: 2.0 / 3, alpha: 1)
    public static let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    public static let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), cyan = NSColor(srgbRed: 0, green: 1, blue: 1, alpha: 1)
    public static let yellow = NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1), magenta = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
    public static let orange = NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1), purple = NSColor(srgbRed: 0.5, green: 0, blue: 0.5, alpha: 1)
    public static let brown = NSColor(srgbRed: 0.6, green: 0.4, blue: 0.2, alpha: 1)

    // Colors of the system, which follow light and dark. Larkspur's own where it has them.
    public static var labelColor: NSColor { theme("labelColor") { $0.text } }
    public static var secondaryLabelColor: NSColor { theme("secondaryLabelColor") { $0.secondaryText } }
    public static var tertiaryLabelColor: NSColor { theme("tertiaryLabelColor") { $0.placeholder } }
    public static var quaternaryLabelColor: NSColor { theme("quaternaryLabelColor") { $0.disabledText.opacity(0.6) } }
    public static var textColor: NSColor { theme("textColor") { $0.text } }
    public static var placeholderTextColor: NSColor { theme("placeholderTextColor") { $0.placeholder } }
    public static var disabledControlTextColor: NSColor { theme("disabledControlTextColor") { $0.disabledText } }
    public static var controlTextColor: NSColor { theme("controlTextColor") { $0.text } }
    public static var selectedTextColor: NSColor { theme("selectedTextColor") { $0.text } }
    public static var selectedControlTextColor: NSColor { theme("selectedControlTextColor") { $0.text } }
    public static var alternateSelectedControlTextColor: NSColor { theme("alternateSelectedControlTextColor") { $0.onAccent } }
    public static var selectedMenuItemTextColor: NSColor { theme("selectedMenuItemTextColor") { $0.onAccent } }
    public static var headerTextColor: NSColor { theme("headerTextColor") { $0.text } }
    public static var windowFrameTextColor: NSColor { theme("windowFrameTextColor") { $0.text } }
    public static var linkColor: NSColor { theme("linkColor") { $0.accent } }
    public static var controlAccentColor: NSColor { theme("controlAccentColor") { $0.accent } }
    public static var keyboardFocusIndicatorColor: NSColor { theme("keyboardFocusIndicatorColor") { $0.accent.opacity(0.5) } }
    public static var selectedContentBackgroundColor: NSColor { theme("selectedContentBackgroundColor") { $0.accent } }
    public static var unemphasizedSelectedContentBackgroundColor: NSColor { theme("unemphasizedSelectedContentBackgroundColor") { $0.inactiveSelection } }
    public static var selectedTextBackgroundColor: NSColor { theme("selectedTextBackgroundColor") { $0.selection } }
    public static var unemphasizedSelectedTextBackgroundColor: NSColor { theme("unemphasizedSelectedTextBackgroundColor") { $0.inactiveSelection } }
    public static var selectedControlColor: NSColor { theme("selectedControlColor") { $0.selection } }
    public static var alternateSelectedControlColor: NSColor { theme("alternateSelectedControlColor") { $0.accent } }
    public static var secondarySelectedControlColor: NSColor { theme("secondarySelectedControlColor") { $0.inactiveSelection } }
    public static var windowBackgroundColor: NSColor { theme("windowBackgroundColor") { $0.windowBackground } }
    public static var underPageBackgroundColor: NSColor { theme("underPageBackgroundColor") { $0.sidebar } }
    public static var controlBackgroundColor: NSColor { theme("controlBackgroundColor") { $0.fieldBackground } }
    public static var textBackgroundColor: NSColor { theme("textBackgroundColor") { $0.fieldBackground } }
    public static var controlColor: NSColor { theme("controlColor") { $0.controlBackground } }
    public static var gridColor: NSColor { theme("gridColor") { $0.separator } }
    public static var separatorColor: NSColor { theme("separatorColor") { $0.separator } }
    public static var headerColor: NSColor { theme("headerColor") { $0.windowBackground } }
    public static var findHighlightColor: NSColor { pair("findHighlightColor", 0xFFE14D, 0xFFD60A) }
    public static var shadowColor: NSColor { NSColor(white: 0, alpha: 1) }
    public static var highlightColor: NSColor { NSColor(white: 1, alpha: 1) }
    public static var scrubberTexturedBackground: NSColor { theme("scrubberTexturedBackground") { $0.controlBackground } }
    public static var alternatingContentBackgroundColors: [NSColor] {
        [theme("alternatingContentBackgroundColor0") { $0.fieldBackground }, pair("alternatingContentBackgroundColor1", 0xF4F5F5, 0x2A2A2C)]
    }
    public static var controlAlternatingRowBackgroundColors: [NSColor] { alternatingContentBackgroundColors }
    public static var systemFill: NSColor { pair("systemFill", 0x000000, 0xFFFFFF, 0.1) }
    public static var secondarySystemFill: NSColor { pair("secondarySystemFill", 0x000000, 0xFFFFFF, 0.08) }
    public static var tertiarySystemFill: NSColor { pair("tertiarySystemFill", 0x000000, 0xFFFFFF, 0.05) }
    public static var quaternarySystemFill: NSColor { pair("quaternarySystemFill", 0x000000, 0xFFFFFF, 0.03) }

    public static var systemRed: NSColor { pair("systemRed", 0xFF3B30, 0xFF453A) }
    public static var systemOrange: NSColor { pair("systemOrange", 0xFF9500, 0xFF9F0A) }
    public static var systemYellow: NSColor { pair("systemYellow", 0xFFCC00, 0xFFD60A) }
    public static var systemGreen: NSColor { pair("systemGreen", 0x28CD41, 0x32D74B) }
    public static var systemMint: NSColor { pair("systemMint", 0x00C7BE, 0x66D4CF) }
    public static var systemTeal: NSColor { pair("systemTeal", 0x59ADC4, 0x6AC4DC) }
    public static var systemCyan: NSColor { pair("systemCyan", 0x55BEF0, 0x5AC8F5) }
    public static var systemBlue: NSColor { pair("systemBlue", 0x007AFF, 0x0A84FF) }
    public static var systemIndigo: NSColor { pair("systemIndigo", 0x5856D6, 0x5E5CE6) }
    public static var systemPurple: NSColor { pair("systemPurple", 0xAF52DE, 0xBF5AF2) }
    public static var systemPink: NSColor { pair("systemPink", 0xFF2D55, 0xFF375F) }
    public static var systemBrown: NSColor { pair("systemBrown", 0xA2845E, 0xAC8E68) }
    public static var systemGray: NSColor { pair("systemGray", 0x8E8E93, 0x98989D) }
}

public struct NSColorSpaceName: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let calibratedRGB = NSColorSpaceName(rawValue: "NSCalibratedRGBColorSpace"), deviceRGB = NSColorSpaceName(rawValue: "NSDeviceRGBColorSpace")
    public static let calibratedWhite = NSColorSpaceName(rawValue: "NSCalibratedWhiteColorSpace"), deviceWhite = NSColorSpaceName(rawValue: "NSDeviceWhiteColorSpace")
}
open class NSColorSpace: NSObject, @unchecked Sendable {
    public static let sRGB = NSColorSpace(), genericRGB = NSColorSpace(), deviceRGB = NSColorSpace(), displayP3 = NSColorSpace(), extendedSRGB = NSColorSpace()
    public static let genericGray = NSColorSpace(), deviceGray = NSColorSpace()
    public var cgColorSpace: CGColorSpace? { CGColorSpaceCreateDeviceRGB() }
}

/// Colors and pictures from the asset catalogs (`.xcassets`) that apps bring among their resources.
enum AssetCatalog {
    static func folders(_ bundle: Bundle) -> [URL] {
        guard let resources = bundle.resourceURL, let items = try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil) else { return [] }
        return items.filter { $0.pathExtension == "xcassets" }
    }
    static func find(_ name: String, _ ext: String, _ bundle: Bundle) -> URL? {
        for catalog in folders(bundle) {
            guard let e = FileManager.default.enumerator(at: catalog, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension == ext && url.deletingPathExtension().lastPathComponent == name { return url }
        }
        return nil
    }
    static func color(_ name: String, _ bundle: Bundle) -> ((Bool) -> NSColor)? {
        guard let set = find(name, "colorset", bundle),
              let data = try? Data(contentsOf: set.appendingPathComponent("Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let colors = json["colors"] as? [[String: Any]] else { return nil }
        func parse(_ entry: [String: Any]) -> NSColor? {
            guard let c = (entry["color"] as? [String: Any])?["components"] as? [String: Any] else { return nil }
            func v(_ k: String) -> CGFloat {
                guard let s = c[k] as? String ?? (c[k] as? NSNumber)?.stringValue else { return k == "alpha" ? 1 : 0 }
                if s.hasPrefix("0x"), let n = Int(s.dropFirst(2), radix: 16) { return CGFloat(n) / 255 }
                let d = Double(s) ?? 0
                return CGFloat(d > 1 ? d / 255 : d)
            }
            if c["white"] != nil { return NSColor(white: v("white"), alpha: v("alpha")) }
            return NSColor(srgbRed: v("red"), green: v("green"), blue: v("blue"), alpha: v("alpha"))
        }
        let isDark: ([String: Any]) -> Bool = { (($0["appearances"] as? [[String: Any]]) ?? []).contains { ($0["value"] as? String) == "dark" } }
        let light = colors.first { !isDark($0) }.flatMap(parse), dark = colors.first(where: isDark).flatMap(parse)
        guard let any = light ?? dark else { return nil }
        return { ($0 ? dark : light) ?? any }
    }
}
