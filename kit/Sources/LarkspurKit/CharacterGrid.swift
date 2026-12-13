import CGraphics

/// Letters that all take the same room, as in a terminal. Their cells are whole
/// pixels, so lines drawn with characters meet without gaps.
public final class GridFont {
    public let family: String, size: Double, scale: Double
    /// Of a cell, and where letters stand in it, from its top.
    public let cell: Size, baseline: Double
    /// The top of a line below the letters, and how thick it is.
    public let underline: Double, lineWidth: Double
    fileprivate let handle: OpaquePointer

    /// `scale` is that of the screen it is for. Nil if there are no fonts at all.
    public init?(family: String, size: Double, scale: Double) {
        guard let handle = mg_grid_font_create(family, Float(size), Float(scale)) else { return nil }
        (self.family, self.size, self.scale, self.handle) = (family, size, scale, handle)
        let m = mg_grid_font_get_metrics(handle)
        cell = Size(Double(m.width), Double(m.height))
        baseline = Double(m.baseline)
        (underline, lineWidth) = (Double(m.underline), Double(m.line_width))
    }
    deinit { mg_grid_font_destroy(handle) }

    /// The families that are made for this, by name.
    public static func families() -> [String] {
        guard let text = mg_fixed_font_families() else { return [] }
        defer { mg_free_string(text) }
        return String(cString: text).split(separator: "\n").map(String.init)
    }
}

/// A character in a grid.
public struct GridGlyph {
    public var character: UInt32, column: Int, color: Color
    public var isBold = false, isItalic = false
    /// It takes two cells.
    public var isWide = false
    /// Accents and other parts that join it.
    public var extra: [UInt32] = []
    public init(_ character: UInt32, column: Int, color: Color) { self.character = character; self.column = column; self.color = color }
}

extension Canvas {
    /// Draws a line of characters, with the top left corner of column 0 at `p`.
    public func draw(_ glyphs: [GridGlyph], font: GridFont, at p: Point) {
        guard !glyphs.isEmpty else { return }
        // The parts of all of them one after another, as they are only lent.
        let extras = glyphs.flatMap(\.extra)
        extras.withUnsafeBufferPointer { parts in
            var next = 0
            let list = glyphs.map { glyph in
                let count = glyph.extra.count
                defer { next += count }
                return mg_grid_glyph(character: glyph.character, column: Int32(glyph.column), bold: glyph.isBold, italic: glyph.isItalic, wide: glyph.isWide,
                                     color: glyph.color.c, extra: count == 0 ? nil : parts.baseAddress! + next, extra_count: Int32(count))
            }
            mg_canvas_draw_grid(handle, font.handle, list, list.count, Float(p.x), Float(p.y))
        }
    }
}
