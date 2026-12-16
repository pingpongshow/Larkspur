import Foundation
@_spi(Shell) import LarkspurKit

/// The number, and above it what it came from. What is too long gets smaller, and
/// then runs out at the left, where one can scroll to it.
final class Display: View {
    var main = "0" { didSet { if main != oldValue { offset = 0; changed() } } }
    var above = "" { didSet { if above != oldValue { changed() } } }
    /// Parentheses that are still open, shown faintly.
    var missing = 0 { didSet { if missing != oldValue { changed() } } }
    /// Such as "M" while there is something in the memory.
    var signs = "" { didSet { if signs != oldValue { changed() } } }
    var isTrouble = false { didSet { if isTrouble != oldValue { changed() } } }
    var contextMenu: () -> Menu? = { nil }
    private static let sizes = [42.0, 36, 31, 27, 24, 21, 19]
    private var offset = 0.0, reach = 0.0
    private var layouts: (key: String, main: TextLayout, rest: TextLayout, above: TextLayout, signs: TextLayout)?

    private func changed() { layouts = nil; setNeedsDisplay(); window?.accessibilityNeedsUpdate() }
    override func themeChanged() { layouts = nil }
    override var acceptsMouse: Bool { true }
    override func menu(for event: MouseEvent) -> Menu? { contextMenu() }
    override func scroll(_ event: ScrollEvent) -> Bool {
        guard reach > 0 else { return false }
        let delta = abs(event.delta.x) > abs(event.delta.y) ? event.delta.x : event.delta.y
        let new = min(max(offset - delta * (event.phase == .wheel ? 40 : 1), 0), reach)
        if new != offset { offset = new; setNeedsDisplay() }
        return true
    }
    private func make(_ width: Double) -> (main: TextLayout, rest: TextLayout, above: TextLayout, signs: TextLayout) {
        let key = "\(width)"
        if let layouts, layouts.key == key { return (layouts.main, layouts.rest, layouts.above, layouts.signs) }
        let closing = String(repeating: ")", count: missing), color = isTrouble ? theme.secondaryText : theme.text
        var font = Font(size: isTrouble ? 24 : Self.sizes[0], weight: isTrouble ? 400 : 300), text = TextLayout(main, font: font, color: color)
        var rest = TextLayout(closing, font: font, color: theme.placeholder)
        for size in Self.sizes.dropFirst() where text.width + rest.width > width && size < font.size {
            font = Font(size: size, weight: size < 30 ? 400 : 300)
            (text, rest) = (TextLayout(main, font: font, color: color), TextLayout(closing, font: font, color: theme.placeholder))
        }
        let out = (text, rest, TextLayout(above, font: Font(size: 14), color: theme.secondaryText), TextLayout(signs, font: Font(size: 11, weight: 500), color: theme.secondaryText))
        layouts = (key, out.0, out.1, out.2, out.3)
        return out
    }
    override func draw(_ canvas: Canvas) {
        let side = 16.0, width = bounds.width - 2 * side, text = make(width), whole = text.main.width + text.rest.width
        reach = max(0, whole - width)
        let base = bounds.height - 10
        canvas.clipped(to: Rect(side - 4, 0, width + 8, bounds.height)) {
            let x = side + width - whole + offset, y = base - 42 + (42 - text.main.height) / 2
            canvas.draw(text.main, at: Point(x, y))
            canvas.draw(text.rest, at: Point(x + text.main.width, y))
            canvas.draw(text.above, at: Point(side + width - text.above.width, base - 42 - text.above.height - 2))
        }
        // More at the left than fits.
        if reach - offset > 0.5 { canvas.fill(Rect(0, base - 46, side, 46), theme.windowBackground); canvas.draw(.chevronLeft, in: Rect(1, base - 46, 14, 46), size: 12, theme.placeholder) }
        canvas.draw(text.signs, at: Point(side, base - 42 - text.signs.height - 3))
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.label, value: isTrouble ? main : spoken(main))
        out.description = tr("Result")
        out.isAnnounced = true
        return out
    }
    /// Screen readers leave out signs that they do not know.
    private func spoken(_ text: String) -> String { text.replacingOccurrences(of: "−", with: "-") }
}
