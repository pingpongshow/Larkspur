import Foundation
@_spi(Shell) import LarkspurKit

/// As many equal tiles next to each other as fit.
final class TileGrid: View {
    private let least: Double, height: Double
    private static let gap = 12.0, side = 16.0
    init(least: Double, height: Double) { (self.least, self.height) = (least, height); super.init() }
    func show(_ new: [View]) {
        for view in subviews where !new.contains(where: { $0 === view }) { view.removeFromSuperview() }
        for view in new where view.superview == nil { addSubview(view) }
        arrangeSubviews(new)
        setNeedsLayout()
        setNeedsDisplay()
        accessibilityChanged()
    }
    private func columns(_ width: Double) -> Int { max(1, Int((width - 2 * Self.side + Self.gap) / (least + Self.gap))) }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let w = width ?? 600, rows = (subviews.count + columns(w) - 1) / columns(w)
        return Size(w, Double(rows) * (height + Self.gap) - Self.gap + 2 * Self.side)
    }
    override func layout() {
        let count = columns(bounds.width), w = (bounds.width - 2 * Self.side - Double(count - 1) * Self.gap) / Double(count)
        for (i, view) in subviews.enumerated() {
            let column = Double(Theme.isRightToLeft ? count - 1 - i % count : i % count)
            let x = (Self.side + column * (w + Self.gap)).rounded(), next = (Self.side + column * (w + Self.gap) + w).rounded()
            view.frame = Rect(x, Self.side + Double(i / count) * (height + Self.gap), next - x, height)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: accessibilityLabel) }
}

/// One clock, alarm or timer.
class Tile: PressControl {
    private let remove = CrossButton()
    private(set) var isPointedAt = false
    /// Nil where the tile is only looked at.
    var onPress: (() -> Void)?
    var onRemove: () -> Void = {} { didSet { remove.action = { [unowned self] in onRemove() } } }
    var contextMenu: () -> Menu? = { nil }
    var removeLabel = tr("Remove") { didSet { remove.accessibilityLabel = removeLabel } }
    enum DragPhase { case began, moved, ended }
    /// Where it can be dragged to another place: what happens, with where the pointer is across the parent.
    var onDrag: ((Tile, DragPhase, Double) -> Void)?
    private var downX: Double?, isDragging = false

    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); addSubview(remove) }
    override var ringRadius: Double { 12 }
    override func press() { onPress?() }
    override func mouseInside(_ isInside: Bool) { isPointedAt = isInside; remove.isShown = isInside || isFocused }
    override func focusChanged() { super.focusChanged(); remove.isShown = isPointedAt || isFocused }
    override func menu(for event: MouseEvent) -> Menu? { contextMenu() }
    override func mouseDown(_ event: MouseEvent) { super.mouseDown(event); downX = event.location.x }
    override func mouseDragged(_ event: MouseEvent) {
        guard let onDrag, let downX else { return super.mouseDragged(event) }
        if !isDragging, abs(event.location.x - downX) > 5 { isDragging = true; onDrag(self, .began, frame.x + downX) }
        if isDragging { onDrag(self, .moved, frame.x + event.location.x) } else { super.mouseDragged(event) }
    }
    override func mouseUp(_ event: MouseEvent) {
        downX = nil
        guard isDragging else { return super.mouseUp(event) }
        isDragging = false
        onDrag?(self, .ended, frame.x + event.location.x)
        super.mouseUp(event.moved(to: Point(-1, -1)))
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.isEmpty, event.key == .deleteBackward || event.key == .deleteForward { onRemove(); return true }
        if event.key == .space, onPress == nil { return false }
        return super.keyDown(event)
    }
    override func layout() { remove.frame = Rect(Theme.isRightToLeft ? bounds.width - 28 : 8, 8, 20, 20) }
    override func draw(_ canvas: Canvas) {
        let fill = theme.text.opacity(0.045)
        canvas.fill(bounds, radius: 12, onPress == nil ? fill : pressed(fill, 0.04))
        canvas.stroke(bounds, radius: 12, width: 1, theme.text.opacity(0.07))
        drawContent(canvas)
        drawFocusRing(canvas)
    }
    func drawContent(_ canvas: Canvas) {}
}

/// Takes a tile away. It shows itself only while one points there.
final class CrossButton: PressControl {
    var action: () -> Void = {}
    var isShown = false { didSet { if isShown != oldValue { setNeedsDisplay() } } }
    override func press() { action() }
    override var ringRadius: Double { 10 }
    override func draw(_ canvas: Canvas) {
        if isShown || isFocused {
            canvas.fill(bounds, radius: 10, pressed(theme.windowBackground.mixed(with: theme.text, 0.16)))
            canvas.draw(.cross, in: bounds, size: 12, weight: 1.6, theme.text.opacity(0.75))
        }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: accessibilityLabel); out.actions = [.press]; return out }
}

/// Figures that all take the same room, so that a running time stands still.
struct Figures {
    private var key = "", glyphs: [Character: TextLayout] = [:], digit = 0.0
    private mutating func prepare(_ font: Font, _ color: Color) {
        let new = "\(font.size) \(font.weight) \(color)"
        guard new != key else { return }
        key = new
        glyphs = [:]
        for c in "0123456789" { glyphs[c] = TextLayout(String(c), font: font, color: color) }
        digit = glyphs.values.map(\.width).max()!
    }
    private func width(_ c: Character) -> Double { c.isNumber ? digit : glyphs[c]!.width }
    /// In the middle of `rect`.
    mutating func draw(_ text: String, in rect: Rect, font: Font, color: Color, on canvas: Canvas) {
        prepare(font, color)
        for c in text where glyphs[c] == nil { glyphs[c] = TextLayout(String(c), font: font, color: color) }
        var x = rect.x + (rect.width - text.reduce(0) { $0 + width($1) }) / 2
        for c in text {
            let glyph = glyphs[c]!
            canvas.draw(glyph, at: Point(x + (width(c) - glyph.width) / 2, rect.y + (rect.height - glyph.height) / 2))
            x += width(c)
        }
    }
}

/// A large round button with a word, as on a stopwatch.
final class RoundButton: PressControl {
    var title: String { didSet { if title != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    var color: Color? { didSet { if color != oldValue { setNeedsDisplay() } } }
    var action: () -> Void
    private let size: Double
    private var text = CachedText()
    init(_ title: String, size: Double = 76, color: Color? = nil, _ action: @escaping () -> Void) { (self.title, self.size, self.color, self.action) = (title, size, color, action); super.init() }
    override func press() { action() }
    override var ringRadius: Double { bounds.width / 2 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(size, size) }
    override func draw(_ canvas: Canvas) {
        let base = color ?? theme.text, strong = Theme.appearance == .dark ? base.mixed(with: Color(1, 1, 1), color == nil ? 0 : 0.25) : base.mixed(with: Color(0, 0, 0), color == nil ? 0 : 0.22)
        canvas.fill(bounds, radius: bounds.width / 2, base.opacity((color == nil ? 0.09 : 0.2) * (isPressed ? 1.8 : 1)))
        text.draw(title, in: bounds, font: Font(size: size > 60 ? 15 : 13, weight: 500), color: isEnabled ? strong : theme.disabledText, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: title); (out.isEnabled, out.actions) = (isEnabled, [.press]); return out }
}

enum Colors {
    static let go = Color(hex: 0x34B759), stop = Color(hex: 0xF0483E), hand = Color(hex: 0xFF8A1F)
}
extension Symbol {
    static let pencil = Symbol(path: "M4 16 L4.8 12.6 L13.4 4 L16 6.6 L7.4 15.2 Z M11.6 5.8 L14.2 8.4")
}

/// A wide rounded button, as at the bottom of the stopwatch and the timer: grey, or in a colour.
final class PillButton: PressControl {
    var title: String { didSet { if title != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    var color: Color? { didSet { if color != oldValue { setNeedsDisplay() } } }
    var action: () -> Void
    private var text = CachedText()
    init(_ title: String, color: Color? = nil, _ action: @escaping () -> Void) { (self.title, self.color, self.action) = (title, color, action); super.init() }
    override func press() { action() }
    override var ringRadius: Double { bounds.height / 2 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(max(110, TextLayout(title, font: Font(size: 13, weight: 500), color: theme.text).width + 40), 30) }
    override func draw(_ canvas: Canvas) {
        let dark = Theme.appearance == .dark
        if let color {
            canvas.fill(bounds, radius: bounds.height / 2, isEnabled ? pressed(color, 0.18) : color.opacity(0.4))
            text.draw(title, in: bounds, font: Font(size: 13, weight: 600), color: Color(1, 1, 1, isEnabled ? 1 : 0.7), alignment: .center, on: canvas)
        } else {
            canvas.fill(bounds, radius: bounds.height / 2, pressed(theme.text.opacity(dark ? 0.14 : 0.08)))
            text.draw(title, in: bounds, font: Font(size: 13, weight: 500), color: isEnabled ? theme.text : theme.disabledText, alignment: .center, on: canvas)
        }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: title); (out.isEnabled, out.actions) = (isEnabled, [.press]); return out }
}
