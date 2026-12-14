import CGraphics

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
    public let width, height, baseline: Double
    public let lineCount: Int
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
