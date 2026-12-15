import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont")
    public static let foregroundColor = NSAttributedString.Key("NSColor")
    public static let backgroundColor = NSAttributedString.Key("NSBackgroundColor")
    public static let paragraphStyle = NSAttributedString.Key("NSParagraphStyle")
    public static let underlineStyle = NSAttributedString.Key("NSUnderline")
    public static let underlineColor = NSAttributedString.Key("NSUnderlineColor")
    public static let strikethroughStyle = NSAttributedString.Key("NSStrikethrough")
    public static let strikethroughColor = NSAttributedString.Key("NSStrikethroughColor")
    public static let kern = NSAttributedString.Key("NSKern")
    public static let tracking = NSAttributedString.Key("NSTracking")
    public static let baselineOffset = NSAttributedString.Key("NSBaselineOffset")
    public static let link = NSAttributedString.Key("NSLink")
    public static let attachment = NSAttributedString.Key("NSAttachment")
    public static let shadow = NSAttributedString.Key("NSShadow")
    public static let ligature = NSAttributedString.Key("NSLigature")
    public static let obliqueness = NSAttributedString.Key("NSObliqueness")
    public static let expansion = NSAttributedString.Key("NSExpansion")
    public static let strokeWidth = NSAttributedString.Key("NSStrokeWidth")
    public static let strokeColor = NSAttributedString.Key("NSStrokeColor")
    public static let superscript = NSAttributedString.Key("NSSuperScript")
    public static let toolTip = NSAttributedString.Key("NSToolTip")
    public static let cursor = NSAttributedString.Key("NSCursor")
    public static let markedClauseSegment = NSAttributedString.Key("NSMarkedClauseSegment")
    public static let spellingState = NSAttributedString.Key("NSSpellingState")
    public static let textEffect = NSAttributedString.Key("NSTextEffect")
    public static let writingDirection = NSAttributedString.Key("NSWritingDirection")
    public static let verticalGlyphForm = NSAttributedString.Key("CTVerticalForms")
    public static let glyphInfo = NSAttributedString.Key("NSGlyphInfo")
}

public enum NSTextAlignment: Int, Sendable {
    case left = 0, right = 2, center = 1, justified = 3, natural = 4
    var kit: TextAlignment {
        switch self {
        case .left: .left
        case .right: .trailing
        case .center: .center
        case .justified, .natural: .leading
        }
    }
}
public enum NSLineBreakMode: UInt, Sendable { case byWordWrapping, byCharWrapping, byClipping, byTruncatingHead, byTruncatingTail, byTruncatingMiddle }
public enum NSWritingDirection: Int, Sendable { case natural = -1, leftToRight = 0, rightToLeft = 1 }
public struct NSUnderlineStyle: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let single = NSUnderlineStyle(rawValue: 1), thick = NSUnderlineStyle(rawValue: 2), double = NSUnderlineStyle(rawValue: 9)
    public static let patternDot = NSUnderlineStyle(rawValue: 0x100), patternDash = NSUnderlineStyle(rawValue: 0x200), byWord = NSUnderlineStyle(rawValue: 0x8000)
}

open class NSTextTab: NSObject, NSCopying, @unchecked Sendable {
    public struct OptionKey: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }
    public let alignment: NSTextAlignment, location: CGFloat
    public init(textAlignment: NSTextAlignment, location: CGFloat, options: [OptionKey: Any] = [:]) { (alignment, self.location) = (textAlignment, location) }
    public func copy(with zone: NSZone? = nil) -> Any { self }
}

open class NSParagraphStyle: NSObject, NSCopying, NSMutableCopying, @unchecked Sendable {
    public internal(set) var alignment = NSTextAlignment.natural
    public internal(set) var lineBreakMode = NSLineBreakMode.byWordWrapping
    public internal(set) var lineSpacing: CGFloat = 0, paragraphSpacing: CGFloat = 0, paragraphSpacingBefore: CGFloat = 0
    public internal(set) var headIndent: CGFloat = 0, tailIndent: CGFloat = 0, firstLineHeadIndent: CGFloat = 0
    public internal(set) var minimumLineHeight: CGFloat = 0, maximumLineHeight: CGFloat = 0, lineHeightMultiple: CGFloat = 0
    public internal(set) var baseWritingDirection = NSWritingDirection.natural
    public internal(set) var tabStops: [NSTextTab] = []
    public internal(set) var defaultTabInterval: CGFloat = 28
    public internal(set) var hyphenationFactor: Float = 0
    public internal(set) var allowsDefaultTighteningForTruncation = false
    public static let `default` = NSParagraphStyle()
    public override init() { super.init() }
    public class func defaultWritingDirection(forLanguage language: String?) -> NSWritingDirection { .leftToRight }
    func copyValues(from o: NSParagraphStyle) {
        (alignment, lineBreakMode, lineSpacing, paragraphSpacing, paragraphSpacingBefore) = (o.alignment, o.lineBreakMode, o.lineSpacing, o.paragraphSpacing, o.paragraphSpacingBefore)
        (headIndent, tailIndent, firstLineHeadIndent, minimumLineHeight, maximumLineHeight, lineHeightMultiple) = (o.headIndent, o.tailIndent, o.firstLineHeadIndent, o.minimumLineHeight, o.maximumLineHeight, o.lineHeightMultiple)
        (baseWritingDirection, tabStops, defaultTabInterval, hyphenationFactor) = (o.baseWritingDirection, o.tabStops, o.defaultTabInterval, o.hyphenationFactor)
    }
    public func copy(with zone: NSZone? = nil) -> Any { let c = NSParagraphStyle(); c.copyValues(from: self); return c }
    public func mutableCopy(with zone: NSZone? = nil) -> Any { let c = NSMutableParagraphStyle(); c.copyValues(from: self); return c }
}
open class NSMutableParagraphStyle: NSParagraphStyle, @unchecked Sendable {
    public override var alignment: NSTextAlignment { get { super.alignment } set { super.alignment = newValue } }
    public override var lineBreakMode: NSLineBreakMode { get { super.lineBreakMode } set { super.lineBreakMode = newValue } }
    public override var lineSpacing: CGFloat { get { super.lineSpacing } set { super.lineSpacing = newValue } }
    public override var paragraphSpacing: CGFloat { get { super.paragraphSpacing } set { super.paragraphSpacing = newValue } }
    public override var paragraphSpacingBefore: CGFloat { get { super.paragraphSpacingBefore } set { super.paragraphSpacingBefore = newValue } }
    public override var headIndent: CGFloat { get { super.headIndent } set { super.headIndent = newValue } }
    public override var tailIndent: CGFloat { get { super.tailIndent } set { super.tailIndent = newValue } }
    public override var firstLineHeadIndent: CGFloat { get { super.firstLineHeadIndent } set { super.firstLineHeadIndent = newValue } }
    public override var minimumLineHeight: CGFloat { get { super.minimumLineHeight } set { super.minimumLineHeight = newValue } }
    public override var maximumLineHeight: CGFloat { get { super.maximumLineHeight } set { super.maximumLineHeight = newValue } }
    public override var lineHeightMultiple: CGFloat { get { super.lineHeightMultiple } set { super.lineHeightMultiple = newValue } }
    public override var baseWritingDirection: NSWritingDirection { get { super.baseWritingDirection } set { super.baseWritingDirection = newValue } }
    public override var tabStops: [NSTextTab] { get { super.tabStops } set { super.tabStops = newValue } }
    public override var defaultTabInterval: CGFloat { get { super.defaultTabInterval } set { super.defaultTabInterval = newValue } }
    public override var hyphenationFactor: Float { get { super.hyphenationFactor } set { super.hyphenationFactor = newValue } }
    public override var allowsDefaultTighteningForTruncation: Bool { get { super.allowsDefaultTighteningForTruncation } set { super.allowsDefaultTighteningForTruncation = newValue } }
    public func setParagraphStyle(_ other: NSParagraphStyle) { copyValues(from: other) }
    public func addTabStop(_ tab: NSTextTab) { tabStops.append(tab) }
    public func removeTabStop(_ tab: NSTextTab) { tabStops.removeAll { $0 === tab } }
}

open class NSShadow: NSObject, NSCopying, @unchecked Sendable {
    open var shadowOffset = NSSize.zero
    open var shadowBlurRadius: CGFloat = 0
    open var shadowColor: NSColor? = NSColor(white: 0, alpha: 1.0 / 3)
    public override init() { super.init() }
    public func copy(with zone: NSZone? = nil) -> Any { let s = NSShadow(); (s.shadowOffset, s.shadowBlurRadius, s.shadowColor) = (shadowOffset, shadowBlurRadius, shadowColor); return s }
    open func set() { NSGraphicsContext.current?.cgContext.setShadow(offset: shadowOffset, blur: shadowBlurRadius, color: shadowColor?.cgColor) }
}

open class NSTextAttachment: NSObject, @unchecked Sendable {
    open var image: NSImage?
    open var bounds = CGRect.zero
    open var contents: Data?
    open var fileType: String?
    public override init() { super.init() }
    public init(data: Data?, ofType uti: String?) { (contents, fileType) = (data, uti); super.init(); if let data { image = NSImage(data: data) } }
    public static let character: Character = "\u{FFFC}"
}

/// Turns attributed text into a layout that Larkspur's drawing shapes.
enum AttributedLayout {
    static let defaultFont = NSFont.systemFont(ofSize: 12)

    /// `defaults` are used where the text says nothing, as a control's font and color.
    static func make(_ text: NSAttributedString, width: CGFloat?, defaultFont: NSFont? = nil, defaultColor: NSColor? = nil,
                     alignment: NSTextAlignment? = nil, wraps: Bool = true) -> TextLayout {
        let string = text.string
        let units = Array(string.utf16)
        var runs: [TextLayout.Run] = []
        var paragraphAlignment = alignment ?? .natural
        let whole = NSRange(location: 0, length: (string as NSString).length)
        text.enumerateAttributes(in: whole, options: []) { attrs, range, _ in
            let font = attrs[.font] as? NSFont ?? defaultFont ?? Self.defaultFont
            let color = (attrs[.foregroundColor] as? NSColor ?? defaultColor ?? .labelColor).kit
            var run = TextLayout.Run(range.location..<(range.location + range.length), font.kit, color)
            run.isItalic = font.italic
            if let u = attrs[.underlineStyle] as? Int, u != 0 { run.isUnderlined = true }
            if let u = attrs[.underlineStyle] as? NSUnderlineStyle, !u.isEmpty { run.isUnderlined = true }
            if let s = attrs[.strikethroughStyle] as? Int, s != 0 { run.isStruck = true }
            if attrs[.link] != nil, attrs[.foregroundColor] == nil { run.color = NSColor.linkColor.kit; run.isUnderlined = attrs[.underlineStyle] == nil ? false : run.isUnderlined }
            if let bg = attrs[.backgroundColor] as? NSColor { run.background = bg.kit }
            if let o = attrs[.baselineOffset] as? CGFloat { run.raise = Double(o) } else if let o = attrs[.baselineOffset] as? NSNumber { run.raise = o.doubleValue }
            if let k = attrs[.kern] as? CGFloat { run.spacing = Double(k) } else if let k = attrs[.kern] as? NSNumber { run.spacing = k.doubleValue }
            if let p = attrs[.paragraphStyle] as? NSParagraphStyle {
                if alignment == nil { paragraphAlignment = p.alignment }
                if p.lineHeightMultiple > 0 { run.lineHeight = Double(p.lineHeightMultiple) * 1.2 }
                else if p.minimumLineHeight > 0, font.pointSize > 0 { run.lineHeight = Double(p.minimumLineHeight / font.pointSize) }
            }
            if let a = attrs[.attachment] as? NSTextAttachment {
                let size = a.bounds.size == .zero ? (a.image?.size ?? .zero) : a.bounds.size
                run.box = (Size(Double(size.width), Double(size.height)), Double(max(0, -a.bounds.origin.y)))
            }
            runs.append(run)
        }
        if runs.isEmpty {
            runs = [TextLayout.Run(0..<units.count, (defaultFont ?? Self.defaultFont).kit, (defaultColor ?? .labelColor).kit)]
        }
        return TextLayout(units, runs, alignment: paragraphAlignment.kit, isJustified: paragraphAlignment == .justified,
                          isRight: paragraphAlignment == .right, wraps: wraps && width != nil, maxWidth: Double(width ?? 1e6))
    }

    /// The same for plain text in one font.
    static func make(_ string: String, attributes: [NSAttributedString.Key: Any]?, width: CGFloat?) -> TextLayout {
        make(NSAttributedString(string: string, attributes: attributes), width: width)
    }
}

/// Drawing and measuring strings, as `NSStringDrawing` does.
public struct NSStringDrawingOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let usesLineFragmentOrigin = NSStringDrawingOptions(rawValue: 1), usesFontLeading = NSStringDrawingOptions(rawValue: 2)
    public static let usesDeviceMetrics = NSStringDrawingOptions(rawValue: 8), truncatesLastVisibleLine = NSStringDrawingOptions(rawValue: 32)
}

extension NSAttributedString {
    public func size() -> NSSize { let l = AttributedLayout.make(self, width: nil); return NSSize(width: ceil(l.width), height: ceil(l.height)) }
    public func draw(at point: NSPoint) {
        Drawing.text(AttributedLayout.make(self, width: nil), at: point)
    }
    public func draw(in rect: NSRect) { draw(with: rect, options: .usesLineFragmentOrigin, context: nil) }
    public func draw(with rect: NSRect, options: NSStringDrawingOptions = [], context: Any? = nil) {
        let layout = AttributedLayout.make(self, width: options.contains(.usesLineFragmentOrigin) ? rect.width : nil)
        Drawing.text(layout, in: rect)
    }
    public func boundingRect(with size: NSSize, options: NSStringDrawingOptions = [], context: Any? = nil) -> NSRect {
        let wraps = options.contains(.usesLineFragmentOrigin) && size.width > 0
        let l = AttributedLayout.make(self, width: wraps ? size.width : nil)
        return NSRect(x: 0, y: 0, width: ceil(l.width), height: ceil(l.height))
    }
    public convenience init(attachment: NSTextAttachment) {
        self.init(string: String(NSTextAttachment.character), attributes: [.attachment: attachment])
    }
    public func containsAttachments(in range: NSRange) -> Bool {
        var found = false
        enumerateAttribute(.attachment, in: range, options: []) { v, _, stop in if v != nil { found = true; stop.pointee = true } }
        return found
    }
    public var containsAttachments: Bool { containsAttachments(in: NSRange(location: 0, length: length)) }
}

extension NSString {
    public func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> NSSize {
        NSAttributedString(string: self as String, attributes: attributes).size()
    }
    public func draw(at point: NSPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        NSAttributedString(string: self as String, attributes: attributes).draw(at: point)
    }
    public func draw(in rect: NSRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) {
        NSAttributedString(string: self as String, attributes: attributes).draw(in: rect)
    }
    public func draw(with rect: NSRect, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: Any? = nil) {
        NSAttributedString(string: self as String, attributes: attributes).draw(with: rect, options: options, context: context)
    }
    public func boundingRect(with size: NSSize, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: Any? = nil) -> NSRect {
        NSAttributedString(string: self as String, attributes: attributes).boundingRect(with: size, options: options, context: context)
    }
}
extension String {
    public func size(withAttributes attributes: [NSAttributedString.Key: Any]? = nil) -> NSSize { (self as NSString).size(withAttributes: attributes) }
    public func draw(at point: NSPoint, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { (self as NSString).draw(at: point, withAttributes: attributes) }
    public func draw(in rect: NSRect, withAttributes attributes: [NSAttributedString.Key: Any]? = nil) { (self as NSString).draw(in: rect, withAttributes: attributes) }
    public func draw(with rect: NSRect, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: Any? = nil) {
        (self as NSString).draw(with: rect, options: options, attributes: attributes, context: context)
    }
    public func boundingRect(with size: NSSize, options: NSStringDrawingOptions = [], attributes: [NSAttributedString.Key: Any]? = nil, context: Any? = nil) -> NSRect {
        (self as NSString).boundingRect(with: size, options: options, attributes: attributes, context: context)
    }
}
