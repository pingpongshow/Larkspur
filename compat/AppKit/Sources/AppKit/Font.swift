import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// A typeface at a size. The original platform's typefaces become Larkspur's: the system font is
/// Inter, the fixed-width ones JetBrains Mono, Times Noto Serif.
open class NSFont: NSObject, NSCopying, NSSecureCoding, @unchecked Sendable {
    public static var supportsSecureCoding: Bool { true }
    public let fontName: String
    public let pointSize: CGFloat
    let family: String
    let weightNumber: Int
    let italic: Bool
    let monospaced: Bool

    init(family: String, name: String, size: CGFloat, weight: Int, italic: Bool = false, monospaced: Bool = false) {
        (self.family, fontName, pointSize, weightNumber, self.italic, self.monospaced) = (family, name, size <= 0 ? NSFont.systemFontSize : size, weight, italic, monospaced)
    }
    public required convenience init?(coder: NSCoder) { self.init(family: "Inter", name: ".AppleSystemUIFont", size: 13, weight: 400) }
    public func encode(with coder: NSCoder) {}

    /// A font by its PostScript or family name, such as "Menlo-Bold" or "Helvetica".
    public convenience init?(name: String, size: CGFloat) {
        let lower = name.lowercased()
        let weight = lower.contains("black") || lower.contains("heavy") ? 900 : lower.contains("bold") ? 700 : lower.contains("semibold") ? 600
            : lower.contains("medium") ? 500 : lower.contains("light") ? 300 : lower.contains("thin") ? 200 : 400
        let italic = lower.contains("italic") || lower.contains("oblique")
        let base = String(lower.split(separator: "-").first ?? "")
        let (family, mono) = NSFont.larkspurFamily(base)
        self.init(family: family, name: name, size: size, weight: weight, italic: italic, monospaced: mono)
    }
    public convenience init?(descriptor: NSFontDescriptor, size: CGFloat) {
        let f = descriptor.font(size: size > 0 ? size : descriptor.pointSize)
        self.init(family: f.family, name: f.fontName, size: f.pointSize, weight: f.weightNumber, italic: f.italic, monospaced: f.monospaced)
    }
    static func larkspurFamily(_ base: String) -> (String, Bool) {
        let b = base.replacingOccurrences(of: " ", with: "").lowercased()
        if ["menlo", "monaco", "sfmono", "courier", "couriernew", "andalemono", "jetbrainsmono", "monospace", ".appleSystemUIFontMonospaced".lowercased()].contains(where: { b.hasPrefix($0) }) { return ("JetBrains Mono", true) }
        if ["times", "timesnewroman", "georgia", "newyork", "palatino", "baskerville", "notoserif", "serif", "charter", "hoefler"].contains(where: { b.hasPrefix($0) }) { return ("Noto Serif", false) }
        if b.isEmpty || ["helvetica", "helveticaneue", "lucidagrande", "sfpro", "sfnsdisplay", "sfnstext", ".applesystemuifont", ".sfns", "arial", "systemfont", "inter", "avenir", "verdana"].contains(where: { b.hasPrefix($0) }) { return ("Inter", false) }
        return (base, false)
    }

    var kit: Font { Font(size: Double(pointSize), weight: weightNumber, family: family) }

    public var familyName: String? { family }
    public var displayName: String? { fontName }
    public var fontDescriptor: NSFontDescriptor { NSFontDescriptor(font: self) }
    public var isFixedPitch: Bool { monospaced }
    public var isVertical: Bool { false }
    public var textTransform: CGAffineTransform { .identity }
    public var matrix: [CGFloat] { [pointSize, 0, 0, pointSize, 0, 0] }

    private lazy var metrics: (ascender: CGFloat, descender: CGFloat, height: CGFloat, xHeight: CGFloat, capHeight: CGFloat) = {
        let layout = TextLayout("Hxg", font: kit, color: Color(0, 0, 0))
        let ascender = CGFloat(layout.baseline)
        let height = CGFloat(layout.height)
        return (ascender, -(height - ascender), height, ascender * 0.52, ascender * 0.72)
    }()
    public var ascender: CGFloat { metrics.ascender }
    public var descender: CGFloat { metrics.descender }
    public var leading: CGFloat { 0 }
    public var capHeight: CGFloat { metrics.capHeight }
    public var xHeight: CGFloat { metrics.xHeight }
    public var underlinePosition: CGFloat { -pointSize * 0.1 }
    public var underlineThickness: CGFloat { max(1, pointSize / 14) }
    public var boundingRectForFont: NSRect { NSRect(x: 0, y: descender, width: pointSize, height: metrics.height) }
    public var maximumAdvancement: NSSize { NSSize(width: pointSize, height: 0) }
    /// The width of a string in this font.
    func width(_ s: String) -> CGFloat { CGFloat(TextLayout(s, font: kit, color: Color(0, 0, 0)).width) }

    public func withSize(_ size: CGFloat) -> NSFont { NSFont(family: family, name: fontName, size: size, weight: weightNumber, italic: italic, monospaced: monospaced) }
    func with(weight: Int? = nil, italic: Bool? = nil) -> NSFont {
        NSFont(family: family, name: fontName, size: pointSize, weight: weight ?? weightNumber, italic: italic ?? self.italic, monospaced: monospaced)
    }

    public func copy(with zone: NSZone? = nil) -> Any { self }
    open override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? NSFont else { return false }
        return o.family == family && o.pointSize == pointSize && o.weightNumber == weightNumber && o.italic == italic
    }
    open override var hash: Int { family.hashValue ^ Int(pointSize * 10) ^ weightNumber }
    open override var description: String { "\"\(fontName) \(pointSize)pt.\" P [] fn" }

    public struct Weight: RawRepresentable, Hashable, Sendable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        public static let ultraLight = Weight(rawValue: -0.8), thin = Weight(rawValue: -0.6), light = Weight(rawValue: -0.4)
        public static let regular = Weight(rawValue: 0), medium = Weight(rawValue: 0.23), semibold = Weight(rawValue: 0.3)
        public static let bold = Weight(rawValue: 0.4), heavy = Weight(rawValue: 0.56), black = Weight(rawValue: 0.62)
        var css: Int {
            switch rawValue {
            case ..<(-0.7): 100
            case ..<(-0.5): 200
            case ..<(-0.2): 300
            case ..<0.1: 400
            case ..<0.27: 500
            case ..<0.35: 600
            case ..<0.5: 700
            case ..<0.6: 800
            default: 900
            }
        }
    }
    public struct Width: RawRepresentable, Hashable, Sendable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        public static let compressed = Width(rawValue: -0.3), condensed = Width(rawValue: -0.2), standard = Width(rawValue: 0), expanded = Width(rawValue: 0.2)
    }
    public enum TextStyle: String, Sendable {
        case largeTitle, title1, title2, title3, headline, subheadline, body, callout, footnote, caption1, caption2
        var size: (CGFloat, Int) {
            switch self {
            case .largeTitle: (26, 400)
            case .title1: (22, 400)
            case .title2: (17, 400)
            case .title3: (15, 400)
            case .headline: (13, 700)
            case .subheadline: (11, 400)
            case .body: (13, 400)
            case .callout: (12, 400)
            case .footnote: (10, 400)
            case .caption1: (10, 400)
            case .caption2: (10, 500)
            }
        }
    }

    public class var systemFontSize: CGFloat { 13 }
    public class var smallSystemFontSize: CGFloat { 11 }
    public class var labelFontSize: CGFloat { 10 }
    public class func systemFontSize(for size: NSControl.ControlSize) -> CGFloat {
        switch size {
        case .mini: 9
        case .small: 11
        case .large: 15
        default: 13
        }
    }
    public class func systemFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size, weight: .regular) }
    public class func systemFont(ofSize size: CGFloat, weight: Weight) -> NSFont { NSFont(family: "Inter", name: ".AppleSystemUIFont", size: size, weight: weight.css) }
    public class func systemFont(ofSize size: CGFloat, weight: Weight, width: Width) -> NSFont { systemFont(ofSize: size, weight: weight) }
    public class func boldSystemFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size, weight: .bold) }
    public class func monospacedDigitSystemFont(ofSize size: CGFloat, weight: Weight) -> NSFont {
        // Inter has digits of equal width already.
        NSFont(family: "Inter", name: ".AppleSystemUIFont", size: size, weight: weight.css)
    }
    public class func monospacedSystemFont(ofSize size: CGFloat, weight: Weight) -> NSFont {
        NSFont(family: "JetBrains Mono", name: ".AppleSystemUIFontMonospaced", size: size, weight: weight.css, monospaced: true)
    }
    public class func userFixedPitchFont(ofSize size: CGFloat) -> NSFont? { monospacedSystemFont(ofSize: size > 0 ? size : 11, weight: .regular) }
    public class func userFont(ofSize size: CGFloat) -> NSFont? { systemFont(ofSize: size > 0 ? size : 13) }
    public class func labelFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    public class func messageFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    public class func menuFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size > 0 ? size : 13) }
    public class func menuBarFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size > 0 ? size : 13) }
    public class func controlContentFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    public class func titleBarFont(ofSize size: CGFloat) -> NSFont { boldSystemFont(ofSize: size) }
    public class func paletteFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size) }
    public class func toolTipsFont(ofSize size: CGFloat) -> NSFont { systemFont(ofSize: size > 0 ? size : 11) }
    public class func preferredFont(forTextStyle style: TextStyle, options: [String: Any] = [:]) -> NSFont {
        let (size, weight) = style.size
        return NSFont(family: "Inter", name: ".AppleSystemUIFont", size: size, weight: weight)
    }
}

extension NSFont {
    /// The height of a line, as the old text system set it.
    func lineHeight() -> CGFloat { ceil(ascender - descender) }
}

public struct NSFontTraitMask: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let italicFontMask = NSFontTraitMask(rawValue: 1), boldFontMask = NSFontTraitMask(rawValue: 2)
    public static let unboldFontMask = NSFontTraitMask(rawValue: 4), fixedPitchFontMask = NSFontTraitMask(rawValue: 0x400)
    public static let unitalicFontMask = NSFontTraitMask(rawValue: 0x1000000)
}

/// Converts fonts between weights and styles.
open class NSFontManager: NSObject, @unchecked Sendable {
    public static let shared = NSFontManager()
    public func convert(_ font: NSFont, toHaveTrait trait: NSFontTraitMask) -> NSFont {
        var f = font
        if trait.contains(.boldFontMask) { f = f.with(weight: 700) }
        if trait.contains(.unboldFontMask) { f = f.with(weight: 400) }
        if trait.contains(.italicFontMask) { f = f.with(italic: true) }
        if trait.contains(.unitalicFontMask) { f = f.with(italic: false) }
        return f
    }
    public func convert(_ font: NSFont, toNotHaveTrait trait: NSFontTraitMask) -> NSFont {
        var f = font
        if trait.contains(.boldFontMask) { f = f.with(weight: 400) }
        if trait.contains(.italicFontMask) { f = f.with(italic: false) }
        return f
    }
    public func convert(_ font: NSFont, toSize size: CGFloat) -> NSFont { font.withSize(size) }
    public func convert(_ font: NSFont, toFamily family: String) -> NSFont { NSFont(name: family, size: font.pointSize) ?? font }
    public func traits(of font: NSFont) -> NSFontTraitMask {
        var t: NSFontTraitMask = []
        if font.weightNumber >= 600 { t.insert(.boldFontMask) }
        if font.italic { t.insert(.italicFontMask) }
        if font.monospaced { t.insert(.fixedPitchFontMask) }
        return t
    }
    public func weight(of font: NSFont) -> Int { max(0, min(15, font.weightNumber / 70)) }
    public func font(withFamily family: String, traits: NSFontTraitMask, weight: Int, size: CGFloat) -> NSFont? {
        NSFont(name: family, size: size).map { convert($0.with(weight: max(100, min(900, weight * 70))), toHaveTrait: traits) }
    }
    public var availableFontFamilies: [String] {
        let out = Process.output("/usr/bin/fc-list", [":", "family"]) ?? ""
        return Set(out.split(separator: "\n").map { String($0.split(separator: ",").first ?? "") }.filter { !$0.isEmpty }).sorted()
    }
    public var availableFonts: [String] { availableFontFamilies }
    public private(set) var selectedFont: NSFont? = nil
    public private(set) var isMultiple = false
    public weak var target: AnyObject?
    public var action: Selector = Selector("changeFont:")
    public func setSelectedFont(_ font: NSFont, isMultiple: Bool) { (selectedFont, self.isMultiple) = (font, isMultiple) }

    /// What the last font command asked for, which `convert(_:)` applies for the responder that answers `changeFont:`.
    private enum Pending { case none, add(NSFontTraitMask), remove(NSFontTraitMask), size(CGFloat), bigger, smaller, family(String), font(NSFont) }
    private var pending = Pending.none
    public func convert(_ font: NSFont) -> NSFont {
        switch pending {
        case .none: return font
        case .add(let t): return convert(font, toHaveTrait: t)
        case .remove(let t): return convert(font, toNotHaveTrait: t)
        case .size(let s): return font.withSize(s)
        case .bigger: return font.withSize(font.pointSize + 1)
        case .smaller: return font.withSize(max(4, font.pointSize - 1))
        case .family(let f): return convert(font, toFamily: f)
        case .font(let f): return f
        }
    }
    private func send(_ p: Pending) {
        pending = p
        NSApp.sendAction(action, to: target, from: self)
        pending = .none
    }
    /// Bold and Italic menu items: their tag is the trait; on items that turn a trait off it is removed.
    public func addFontTrait(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSControl)?.tag ?? 0
        var t = NSFontTraitMask(rawValue: UInt(tag))
        if let f = selectedFont, traits(of: f).contains(t), t == .boldFontMask || t == .italicFontMask {
            send(.remove(t)); return
        }
        if t.isEmpty { t = .boldFontMask }
        send(.add(t))
    }
    public func removeFontTrait(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSControl)?.tag ?? 0
        send(.remove(NSFontTraitMask(rawValue: UInt(tag))))
    }
    /// Bigger (tag 3) and Smaller (tag 4), as AppKit's Font menu has them.
    public func modifyFont(_ sender: Any?) {
        let tag = (sender as? NSMenuItem)?.tag ?? (sender as? NSControl)?.tag ?? 0
        send(tag == 4 ? .smaller : tag == 3 ? .bigger : .none)
    }
    public func modifyFontViaPanel(_ sender: Any?) { if let f = NSFontPanel.shared.chosen { send(.font(f)) } }
    public func orderFrontFontPanel(_ sender: Any?) { NSFontPanel.shared.show(for: self) }
    func panelChose(_ font: NSFont) { send(.font(font)) }
}

open class NSFontDescriptor: NSObject, NSCopying, @unchecked Sendable {
    public struct SymbolicTraits: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let italic = SymbolicTraits(rawValue: 1), bold = SymbolicTraits(rawValue: 2), monoSpace = SymbolicTraits(rawValue: 1 << 10)
        public static let condensed = SymbolicTraits(rawValue: 1 << 6), expanded = SymbolicTraits(rawValue: 1 << 5)
    }
    public enum SystemDesign: String, Sendable { case `default`, serif, rounded, monospaced }
    public struct AttributeName: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let family = AttributeName(rawValue: "NSFontFamilyAttribute"), name = AttributeName(rawValue: "NSFontNameAttribute")
        public static let size = AttributeName(rawValue: "NSFontSizeAttribute"), traits = AttributeName(rawValue: "NSCTFontTraitsAttribute")
        public static let featureSettings = AttributeName(rawValue: "NSCTFontFeatureSettingsAttribute")
    }
    public struct TraitKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let weight = TraitKey(rawValue: "NSCTFontWeightTrait"), symbolic = TraitKey(rawValue: "NSCTFontSymbolicTrait")
    }
    public struct FeatureKey: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let typeIdentifier = FeatureKey(rawValue: "CTFeatureTypeIdentifier"), selectorIdentifier = FeatureKey(rawValue: "CTFeatureSelectorIdentifier")
    }
    private var base: NSFont
    public private(set) var fontAttributes: [AttributeName: Any] = [:]
    init(font: NSFont) { base = font }
    public init(name: String, size: CGFloat) { base = NSFont(name: name, size: size) ?? .systemFont(ofSize: size) }
    public init(fontAttributes attributes: [AttributeName: Any]? = nil) {
        let family = attributes?[.family] as? String ?? attributes?[.name] as? String ?? "Inter"
        base = NSFont(name: family, size: attributes?[.size] as? CGFloat ?? 0) ?? .systemFont(ofSize: 0)
        fontAttributes = attributes ?? [:]
    }
    public var pointSize: CGFloat { base.pointSize }
    public var postscriptName: String? { base.fontName }
    public var symbolicTraits: SymbolicTraits {
        var t: SymbolicTraits = []
        if base.weightNumber >= 600 { t.insert(.bold) }
        if base.italic { t.insert(.italic) }
        if base.monospaced { t.insert(.monoSpace) }
        return t
    }
    func font(size: CGFloat) -> NSFont { base.withSize(size) }
    public func withSymbolicTraits(_ traits: SymbolicTraits) -> NSFontDescriptor {
        NSFontDescriptor(font: base.with(weight: traits.contains(.bold) ? 700 : base.weightNumber, italic: traits.contains(.italic)))
    }
    public func withDesign(_ design: SystemDesign) -> NSFontDescriptor? {
        switch design {
        case .monospaced: NSFontDescriptor(font: .monospacedSystemFont(ofSize: base.pointSize, weight: .regular))
        case .serif: NSFontDescriptor(font: NSFont(family: "Noto Serif", name: "Noto Serif", size: base.pointSize, weight: base.weightNumber))
        default: self
        }
    }
    public func withSize(_ size: CGFloat) -> NSFontDescriptor { NSFontDescriptor(font: base.withSize(size)) }
    public func addingAttributes(_ attributes: [AttributeName: Any]) -> NSFontDescriptor {
        let d = NSFontDescriptor(font: base)
        d.fontAttributes = fontAttributes.merging(attributes) { $1 }
        return d
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
    public class func preferredFontDescriptor(forTextStyle style: NSFont.TextStyle, options: [String: Any] = [:]) -> NSFontDescriptor {
        NSFontDescriptor(font: .preferredFont(forTextStyle: style))
    }
}

extension Process {
    /// What a program writes, or nil if it could not run.
    static func output(_ path: String, _ arguments: [String]) -> String? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
