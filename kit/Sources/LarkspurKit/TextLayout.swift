import CGraphics
import Foundation

public struct Font: Equatable, Sendable {
    public var size: Double
    public var weight: Int
    public var family: String
    /// In place of the family, straight from its file.
    public var file: FontFile?
    public init(size: Double = 13, weight: Int = 400, family: String = "Inter") {
        self.size = size; self.weight = weight; self.family = family
    }
    public init(_ file: FontFile, size: Double) { self.init(size: size); self.file = file }
}

public enum TextAlignment: Sendable {
    case leading, center, trailing
    /// At the left in every language.
    case left

    /// Text in a control starts on the side where the interface does, whatever
    /// language it is in.
    fileprivate var inControls: mg_align {
        switch self {
        case .center: MG_ALIGN_CENTER
        case .left: MG_ALIGN_LEFT
        case .leading: Theme.isRightToLeft ? MG_ALIGN_RIGHT : MG_ALIGN_LEFT
        case .trailing: Theme.isRightToLeft ? MG_ALIGN_LEFT : MG_ALIGN_RIGHT
        }
    }
    /// Running text follows its own language.
    fileprivate var inText: mg_align {
        switch self {
        case .leading: MG_ALIGN_LEADING
        case .center: MG_ALIGN_CENTER
        case .trailing: MG_ALIGN_TRAILING
        case .left: MG_ALIGN_LEFT
        }
    }
}

/// Shaped text, ready to draw and measure. Offsets count UTF-16 units.
/// Shaping is the costly part, so keep a layout while its inputs stay the same.
public final class TextLayout {
    let handle: OpaquePointer
    public private(set) var width, height, baseline: Double
    public private(set) var lineCount: Int
    public let isTruncated: Bool

    public convenience init(_ string: String, font: Font, color: Color, alignment: TextAlignment = .leading,
                            maxLines: Int = 1, maxWidth: Double = 1e6, underline: Range<Int>? = nil, tabWidth: Double = 28) {
        self.init(string, font, color, alignment.inText, maxLines, maxWidth, underline, tabWidth)
    }
    /// For a title or label in a control.
    public convenience init(control string: String, font: Font, color: Color, alignment: TextAlignment = .leading, maxLines: Int = 1, maxWidth: Double = 1e6) {
        self.init(string, font, color, alignment.inControls, maxLines, maxWidth, nil)
    }

    private init(_ string: String, _ font: Font, _ color: Color, _ align: mg_align, _ maxLines: Int, _ maxWidth: Double, _ underline: Range<Int>?, _ tabWidth: Double = 28) {
        let units = Array(string.utf16)
        handle = font.family.withCString { family in
            var style = mg_text_style(
                family: family, size: Float(font.size), weight: Int32(font.weight), color: color.c,
                align: align,
                max_lines: Int32(maxLines), tab_width: Float(tabWidth), font: font.file?.handle)
            return mg_text_create(units, units.count, &style, underline?.lowerBound ?? 0, underline?.upperBound ?? 0,
                                  Float(maxWidth))
        }
        let m = mg_text_get_metrics(handle)
        width = Double(m.width); height = Double(m.height); baseline = Double(m.baseline)
        lineCount = Int(m.lines); isTruncated = m.truncated
    }

    /// A part of a text in several styles.
    public struct Run: Equatable {
        public var range: Range<Int>, font: Font, color: Color
        public var isItalic = false, isUnderlined = false, isStruck = false
        public var background: Color?
        /// Above the line, or below it if it is negative.
        public var raise = 0.0, spacing = 0.0
        /// Compared with the size of the font; 0 for what the font wants.
        public var lineHeight = 0.0
        /// Room for something else, in place of one character. `below` is how much of it is below the line.
        public var box: (size: Size, below: Double)? { get { hasBox ? (boxSize, boxBelow) : nil } set { hasBox = newValue != nil; boxSize = newValue?.size ?? Size(0, 0); boxBelow = newValue?.below ?? 0 } }
        private var hasBox = false, boxSize = Size(0, 0), boxBelow = 0.0
        public init(_ range: Range<Int>, _ font: Font, _ color: Color) { (self.range, self.font, self.color) = (range, font, color) }
    }
    public struct Line { public var range: Range<Int>, top, height, baseline, left, width: Double }

    /// Text in several styles, which follow each other without gaps.
    /// A font's family can be several, with commas between them.
    public init(_ text: [UInt16], _ runs: [Run], alignment: TextAlignment = .leading, isJustified: Bool = false, isRightToLeft: Bool = false, isRight: Bool = false, wraps: Bool = true, maxWidth: Double) {
        let names = runs.map { strdup($0.font.family) }
        defer { names.forEach { free($0) } }
        let all = zip(runs, names).map { r, name in
            mg_text_run(start: r.range.lowerBound, end: r.range.upperBound, families: name, size: Float(r.font.size), weight: Int32(r.font.weight), italic: r.isItalic, underline: r.isUnderlined, strike: r.isStruck,
                        color: r.color.c, background: (r.background ?? Color(0, 0, 0, 0)).c, raise: Float(r.raise), spacing: Float(r.spacing), line_height: Float(r.lineHeight),
                        is_box: r.box != nil, box_width: Float(r.box?.size.width ?? 0), box_height: Float(r.box?.size.height ?? 0), box_below: Float(r.box?.below ?? 0))
        }
        var style = mg_paragraph_style(align: isRight ? MG_ALIGN_RIGHT : alignment.inText, justified: isJustified, rtl: isRightToLeft, no_wrap: !wraps)
        handle = mg_text_create_runs(text, text.count, all, all.count, &style, Float(maxWidth))
        let m = mg_text_get_metrics(handle)
        width = Double(m.width); height = Double(m.height); baseline = Double(m.baseline)
        lineCount = Int(m.lines); isTruncated = false
    }
    /// Breaks its lines again for another width.
    public func setWidth(_ w: Double) {
        mg_text_set_width(handle, Float(w))
        let m = mg_text_get_metrics(handle)
        (width, height, baseline, lineCount) = (Double(m.width), Double(m.height), Double(m.baseline), Int(m.lines))
    }
    /// How wide it is in one line, and how narrow it can get without breaking a word.
    public var widths: (longest: Double, narrowest: Double) { var a: Float = 0, b: Float = 0; mg_text_widths(handle, &a, &b); return (Double(a), Double(b)) }
    public var lines: [Line] {
        var out = [mg_text_line](repeating: mg_text_line(), count: lineCount + 1)
        let count = min(mg_text_lines(handle, &out, out.count), out.count)
        return out.prefix(count).map { Line(range: $0.start..<max($0.start, $0.end), top: Double($0.top), height: Double($0.height), baseline: Double($0.baseline), left: Double($0.left), width: Double($0.width)) }
    }

    deinit { mg_text_destroy(handle) }

    public func caret(at offset: Int) -> Rect { Rect(mg_text_caret(handle, offset)) }
    public func offset(at p: Point) -> Int { mg_text_offset_at(handle, Float(p.x), Float(p.y)) }
    public func isRightToLeft(at offset: Int) -> Bool { mg_text_is_rtl_at(handle, offset) }

    public func rects(for range: Range<Int>) -> [Rect] {
        guard !range.isEmpty else { return [] }
        var out = [mg_rect](repeating: mg_rect(), count: 8)
        var count = mg_text_range_rects(handle, range.lowerBound, range.upperBound, &out, out.count)
        if count > out.count {
            out = [mg_rect](repeating: mg_rect(), count: count)
            count = mg_text_range_rects(handle, range.lowerBound, range.upperBound, &out, out.count)
        }
        return out.prefix(count).map { Rect($0) }
    }
}

/// One line of text that reshapes only when something about it changes.
public struct CachedText {
    private struct Key: Equatable {
        var string: String, font: Font, color: Color, alignment: TextAlignment, width: Double
    }
    private var key: Key?
    private var layout: TextLayout?

    public init() {}

    /// Draws vertically centred in `rect`.
    public mutating func draw(_ string: String, in rect: Rect, font: Font, color: Color,
                              alignment: TextAlignment = .leading, on canvas: Canvas) {
        guard rect.width > 0 else { return }
        let new = Key(string: string, font: font, color: color, alignment: alignment, width: rect.width)
        if new != key {
            layout = TextLayout(control: string, font: font, color: color, alignment: alignment, maxWidth: rect.width)
            key = new
        }
        let layout = layout!
        canvas.draw(layout, at: Point(rect.x, rect.y + (rect.height - layout.height) / 2))
    }
}
