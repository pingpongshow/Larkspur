import Foundation
@_spi(Shell) import LarkspurKit

/// Every bit of the number, which a click turns over.
final class BitField: Control {
    var bits: UInt64 = 0 { didSet { if bits != oldValue { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } } }
    var width = 64 { didSet { if width != oldValue { setNeedsDisplay() } } }
    private let flip: (Int) -> Void
    private var chosen = 0 { didSet { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } }
    private var texts: [String: TextLayout] = [:]
    static let height = 78.0

    init(_ flip: @escaping (Int) -> Void) { self.flip = flip; super.init() }
    override func themeChanged() { texts = [:] }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, Self.height) }

    /// Bit 63 is at the top left. A little space after every four.
    private func place(_ bit: Int) -> Rect {
        let column = 31 - bit % 32, gap = 7.0, w = (bounds.width - 7 * gap) / 32
        return Rect(Double(column) * w + Double(column / 4) * gap, bit >= 32 ? 0 : 40, w, 22)
    }
    private func bit(at p: Point) -> Int? { (0..<width).first { place($0).insetBy(-1, -4).contains(p) } }
    override func mouseDown(_ event: MouseEvent) { if let bit = bit(at: event.location) { flip(bit) } }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .left: chosen = min(width - 1, chosen + 1)
        case .right: chosen = max(0, chosen - 1)
        case .up: if chosen + 32 < width { chosen += 32 }
        case .down: if chosen >= 32 { chosen -= 32 }
        case .space: flip(min(chosen, width - 1))
        default: return false
        }
        return true
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.textField, label: tr("Bits"), value: tr("Bit \(chosen) is \(bits >> UInt64(chosen) & 1)"))
        out.description = tr("Arrow keys choose a bit, the space bar turns it over.")
        out.isAnnounced = isFocused
        return out
    }
    private func text(_ s: String, _ size: Double, _ color: Color, _ key: String) -> TextLayout {
        if let known = texts[key + s] { return known }
        let new = TextLayout(s, font: Font(size: size, weight: 500), color: color)
        texts[key + s] = new
        return new
    }
    override func draw(_ canvas: Canvas) {
        for bit in 0..<64 {
            let r = place(bit), isThere = bit < width, isSet = isThere && bits >> UInt64(bit) & 1 == 1
            let digit = text(isSet ? "1" : "0", 14, !isThere ? theme.text.opacity(0.12) : isSet ? theme.text : theme.secondaryText, isSet ? "s" : isThere ? "n" : "x")
            if isFocused, bit == chosen, window?.isActive == true { canvas.fill(r.insetBy(-0.5, 0), radius: 4, theme.accent.opacity(0.3)) }
            canvas.draw(digit, at: Point(r.x + (r.width - digit.width) / 2, r.y + (r.height - digit.height) / 2))
            if bit % 32 == 31 || bit % 16 == 0 {
                let mark = text("\(bit)", 9, isThere ? theme.secondaryText : theme.text.opacity(0.12), isThere ? "m" : "o")
                canvas.draw(mark, at: Point(min(max(r.x + (r.width - mark.width) / 2, 0), bounds.width - mark.width), r.y + r.height - 1))
            }
        }
    }
}
