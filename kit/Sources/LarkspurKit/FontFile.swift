import CGraphics
import Foundation

/// A typeface straight from its file, installed or not.
public final class FontFile: @unchecked Sendable, Equatable {
    let handle: OpaquePointer
    public let path: String
    /// Which one in the file; the upper half counts the named styles of a variable one.
    public let index: Int
    /// Nil if the file is none, or damaged.
    public init?(_ path: String, index: Int = 0) {
        guard let handle = mg_font_open(path, Int32(truncatingIfNeeded: index)) else { return nil }
        (self.handle, self.path, self.index) = (handle, path, index)
    }
    deinit { mg_font_destroy(handle) }
    public static func == (a: FontFile, b: FontFile) -> Bool { a === b || a.path == b.path && a.index == b.index }

    public var glyphCount: Int { Int(mg_font_glyph_count(handle)) }
    public func has(_ character: UInt32) -> Bool { mg_font_has(handle, character) }
    /// All it has, in the order of Unicode. Finding them takes a moment.
    public var characters: [UInt32] { lock.withLock { if known == nil { known = find() }; return known! } }
    private let lock = NSLock()
    private var known: [UInt32]?
    private func find() -> [UInt32] {
        var out = [UInt32](repeating: 0, count: mg_font_characters(handle, nullptr, 0))
        let count = out.count
        _ = mg_font_characters(handle, &out, count)
        return out
    }
    private var nullptr: UnsafeMutablePointer<UInt32>? { nil }
    /// One of its tables, such as "name", as it is in the file.
    public func table(_ tag: String) -> [UInt8] {
        let number = tag.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var out = [UInt8](repeating: 0, count: mg_font_table(handle, number, nil, 0))
        let count = out.count
        _ = mg_font_table(handle, number, &out, count)
        return out
    }
}
extension Canvas {
    /// One character in the middle of a rectangle, on a baseline that all of the font share.
    public func draw(_ character: UInt32, of font: FontFile, size: Double, in r: Rect, _ color: Color) { mg_canvas_draw_character(handle, font.handle, character, Float(size), r.c, color.c) }
}
