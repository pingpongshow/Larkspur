import Foundation
@_spi(Shell) import LarkspurKit

/// Arcs, as many as the network is strong.
public enum WiFiGlyph {
    private static let dot = Symbol(path: "M10 15.9 H10.1")
    private static let arcs = [Symbol(path: "M7.8 13.4 A3.2 3.2 0 0 1 12.2 13.4"), Symbol(path: "M5.2 10.8 A6.9 6.9 0 0 1 14.8 10.8"), Symbol(path: "M2.6 8 A10.6 10.6 0 0 1 17.4 8")]
    public static func bars(_ strength: Double) -> Int { strength > 0.7 ? 3 : strength > 0.45 ? 2 : strength > 0.2 ? 1 : 0 }
    public static func draw(_ canvas: Canvas, _ r: Rect, strength: Double, size: Double = 17, _ color: Color) {
        canvas.draw(dot, in: r, size: size, weight: size / 9, color)
        for (i, arc) in arcs.enumerated() { canvas.draw(arc, in: r, size: size, weight: size / 11, i < bars(strength) ? color : color.opacity(0.28)) }
    }
}
