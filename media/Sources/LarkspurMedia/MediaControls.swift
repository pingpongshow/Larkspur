import Foundation
@_spi(Shell) import LarkspurKit

extension Symbol {
    public static let back10 = Symbol(path: "M5.2 6.2 A6.6 6.6 0 1 1 3.4 10.6 M5.6 2.8 L5 6.5 L8.7 7 M7.6 9 L8.8 8.2 V12.8 M11 10.5 A1.4 2.3 0 1 0 13.8 10.5 A1.4 2.3 0 1 0 11 10.5")
    public static let forward10 = Symbol(path: "M14.8 6.2 A6.6 6.6 0 1 0 16.6 10.6 M14.4 2.8 L15 6.5 L11.3 7 M6.4 9 L7.6 8.2 V12.8 M9.8 10.5 A1.4 2.3 0 1 0 12.6 10.5 A1.4 2.3 0 1 0 9.8 10.5")
    public static let enlarge = Symbol(path: "M11.5 3.5 H16.5 V8.5 M16.2 3.8 L11.2 8.8 M8.5 16.5 H3.5 V11.5 M3.8 16.2 L8.8 11.2")
    public static let shrink = Symbol(path: "M16.5 8.8 H11.2 V3.5 M11.5 8.5 L16.5 3.5 M3.5 11.2 H8.8 V16.5 M8.5 11.5 L3.5 16.5")
    public static let captions = Symbol(path: "M4.5 4.5 H15.5 A1.5 1.5 0 0 1 17 6 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 V6 A1.5 1.5 0 0 1 4.5 4.5 Z M6 9 H8.5 M11 9 H14 M6 12.2 H11 M13.2 12.2 H14")
    public static let shuffle = Symbol(path: "M3 6 H5.4 C9.6 6 9.6 14 13.8 14 H16.6 M3 14 H5.4 C6.9 14 7.9 13 8.6 11.8 M10.8 8.2 C11.5 7 12.4 6 13.8 6 H16.6 M14.6 3.6 L17 6 L14.6 8.4 M14.6 11.6 L17 14 L14.6 16.4")
    public static let repeatAll = Symbol(path: "M4 9.4 V8.4 A2.4 2.4 0 0 1 6.4 6 H16 M13.6 3.6 L16 6 L13.6 8.4 M16 10.6 V11.6 A2.4 2.4 0 0 1 13.6 14 H4 M6.4 11.6 L4 14 L6.4 16.4")
    public static let repeatOne = Symbol(path: "M4 9.4 V8.4 A2.4 2.4 0 0 1 6.4 6 H11 M8.6 3.6 L11 6 L8.6 8.4 M16 10.6 V11.6 A2.4 2.4 0 0 1 13.6 14 H4 M6.4 11.6 L4 14 L6.4 16.4 M14 4.4 L15.6 3.4 V8.4")
    public static let film = Symbol(path: "M4.5 4 H15.5 A1.5 1.5 0 0 1 17 5.5 V14.5 A1.5 1.5 0 0 1 15.5 16 H4.5 A1.5 1.5 0 0 1 3 14.5 V5.5 A1.5 1.5 0 0 1 4.5 4 Z M6.4 4 V16 M13.6 4 V16 M6.4 10 H13.6 M3 8 H6.4 M3 12 H6.4 M13.6 8 H17 M13.6 12 H17")
}
extension Shape {
    static let play = Shape("M6.9 3.9 Q6.9 3 7.8 3.4 L16.4 9.2 Q17.3 10 16.4 10.8 L7.8 16.6 Q6.9 17 6.9 16.1 Z")
    static let pause = Shape("M5.6 4.4 Q5.6 3.6 6.4 3.6 H7.9 Q8.7 3.6 8.7 4.4 V15.6 Q8.7 16.4 7.9 16.4 H6.4 Q5.6 16.4 5.6 15.6 Z M11.3 4.4 Q11.3 3.6 12.1 3.6 H13.6 Q14.4 3.6 14.4 4.4 V15.6 Q14.4 16.4 13.6 16.4 H12.1 Q11.3 16.4 11.3 15.6 Z")
    static let next = Shape("M2.8 5.6 Q2.8 4.8 3.5 5.2 L9.6 9.3 V5.6 Q9.6 4.8 10.3 5.2 L16.8 9.5 Q17.4 10 16.8 10.5 L10.3 14.8 Q9.6 15.2 9.6 14.4 V10.7 L3.5 14.8 Q2.8 15.2 2.8 14.4 Z")
    static let previous = Shape("M17.2 5.6 Q17.2 4.8 16.5 5.2 L10.4 9.3 V5.6 Q10.4 4.8 9.7 5.2 L3.2 9.5 Q2.6 10 3.2 10.5 L9.7 14.8 Q10.4 15.2 10.4 14.4 V10.7 L16.5 14.8 Q17.2 15.2 17.2 14.4 Z")
}

/// A symbol to press, without any frame. On films it is white whatever the look is.
public final class GlyphButton: PressControl {
    public enum Glyph: Equatable { case symbol(Symbol), play, pause, next, previous }
    public var glyph: Glyph { didSet { if glyph != oldValue { setNeedsDisplay() } } }
    public var label: String { didSet { if label != oldValue { accessibilityChanged() } } }
    public var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    /// Opens instead of `action`.
    public var menu: (() -> Menu)?
    public var action: () -> Void
    private let size: Double, isOnFilm: Bool
    private var isPointedAt = false
    public init(_ glyph: Glyph, _ label: String, size: Double = 20, isOnFilm: Bool = false, action: @escaping () -> Void = {}) {
        (self.glyph, self.label, self.size, self.isOnFilm, self.action) = (glyph, label, size, isOnFilm, action)
        super.init()
        frame = Rect(0, 0, size + 10, size + 10)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(size + 10, size + 10) }
    public override func press() { if let menu { menu().open(below: self) } else { action() } }
    public override func mouseInside(_ isInside: Bool) { isPointedAt = isInside; setNeedsDisplay() }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: label)
        (element.isEnabled, element.actions) = (isEnabled, [.press])
        if isOn { element.description = tr("On") }
        return element
    }
    public override func draw(_ canvas: Canvas) {
        let ink = isOnFilm ? Color(1, 1, 1) : theme.text
        if isPressed || isPointedAt, isEnabled { canvas.fill(bounds, radius: 8, ink.opacity(isPressed ? 0.2 : 0.1)) }
        let color = (isOn && !isOnFilm ? theme.accent : ink).opacity(!isEnabled ? 0.3 : isOn || !isOnFilm ? 1 : 0.94)
        let area = Rect((bounds.width - size) / 2, (bounds.height - size) / 2, size, size)
        switch glyph {
        case .symbol(let symbol): canvas.draw(symbol, in: area, size: size, weight: 1.5, color)
        case .play: canvas.mapped(to: area, units: 20) { canvas.fill(.play, color) }
        case .pause: canvas.mapped(to: area, units: 20) { canvas.fill(.pause, color) }
        case .next: canvas.mapped(to: area, units: 20) { canvas.fill(.next, color) }
        case .previous: canvas.mapped(to: area, units: 20) { canvas.fill(.previous, color) }
        }
        if isOn, isOnFilm { canvas.fill(Rect(bounds.width / 2 - 2, bounds.height - 3, 4, 4), radius: 2, ink) }
        drawFocusRing(canvas)
    }
}

/// Where one is in a film or song, with the time on both sides. The end at the
/// right counts down, or says how long all of it is.
public final class TimeLine: Control {
    public var position = 0.0 { didSet { if Int(position * 4) != Int(oldValue * 4) || abs(x(position) - x(oldValue)) >= 0.25 { setNeedsDisplay() } } }
    public var duration = 0.0 { didSet { if duration != oldValue { setNeedsDisplay() } } }
    public var marks: [Double] = [] { didSet { setNeedsDisplay() } }
    public var countsDown = true { didSet { setNeedsDisplay(); onCountsDown(countsDown) } }
    public var onCountsDown: (Bool) -> Void = { _ in }
    /// While sliding, and at its end.
    public var onSeek: (_ time: Double, _ isDone: Bool) -> Void = { _, _ in }
    /// The mouse is over a moment of it, or left.
    public var onPoint: (_ time: Double?, _ x: Double) -> Void = { _, _ in }
    private let isOnFilm: Bool
    private var isSliding = false, isPointedAt = false, texts = [CachedText(), CachedText()]
    public private(set) var slidingTo: Double?
    private static let font = Font(size: 11, weight: 500), side = 52.0

    public init(isOnFilm: Bool = false) { self.isOnFilm = isOnFilm; super.init(); accessibilityLabel = tr("Position") }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 240, 20) }
    private var side: Double { duration >= 3600 ? 60 : Self.side - 8 }
    /// Films run from left to right everywhere.
    public var track: Rect { Rect(side, bounds.height / 2 - 2, max(1, bounds.width - side * 2), 4) }
    public func x(_ time: Double) -> Double { track.x + track.width * (duration > 0 ? min(max(time / duration, 0), 1) : 0) }
    private func time(_ x: Double) -> Double { min(max((x - track.x) / track.width, 0), 1) * duration }

    public override var acceptsMouse: Bool { true }
    public override var ringRect: Rect { track.insetBy(-2) }
    public override var ringRadius: Double { 4 }
    public override func mouseDown(_ event: MouseEvent) {
        if event.location.x > track.x + track.width + 8 { countsDown.toggle(); return }
        guard isEnabled, duration > 0, event.location.x > track.x - 8 else { return }
        isSliding = true
        slide(event, isDone: false)
    }
    public override func mouseDragged(_ event: MouseEvent) { if isSliding { slide(event, isDone: false) } }
    public override func mouseUp(_ event: MouseEvent) { if isSliding { isSliding = false; slide(event, isDone: true); slidingTo = nil; setNeedsDisplay() } }
    private func slide(_ event: MouseEvent, isDone: Bool) {
        slidingTo = time(event.location.x)
        position = slidingTo!
        onPoint(slidingTo, x(position))
        onSeek(position, isDone)
        setNeedsDisplay()
    }
    public override func mouseMoved(_ event: MouseEvent) {
        let isOver = duration > 0 && event.location.x >= track.x && event.location.x <= track.x + track.width
        onPoint(isOver ? time(event.location.x) : nil, event.location.x)
    }
    public override func mouseInside(_ isInside: Bool) { isPointedAt = isInside; if !isInside, !isSliding { onPoint(nil, 0) }; setNeedsDisplay() }
    private func jump(_ by: Double) { if duration > 0, isEnabled { onSeek(min(max(position + by, 0), duration), true) } }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .right: jump(5)
        case .left: jump(-5)
        case .home: jump(-duration)
        case .end: jump(duration)
        default: return false
        }
        return true
    }
    public override func accessibilityAdjust(up: Bool) { jump(up ? 5 : -5) }
    public override func accessibilitySet(_ value: Double) { if value.isFinite { jump(value - position) } }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.slider)
        element.isEnabled = isEnabled && duration > 0
        element.number = .init(position, 0...max(duration, 0.001), step: 5)
        element.description = clockTime(position, like: duration) + " of " + clockTime(duration)
        element.actions = [.adjust]
        return element
    }
    public override func draw(_ canvas: Canvas) {
        let ink = isOnFilm ? Color(1, 1, 1) : theme.text, weak = ink.opacity(isOnFilm ? 0.85 : 0.6), line = track, end = x(position)
        texts[0].draw(clockTime(position, like: duration), in: Rect(0, 0, side - 8, bounds.height), font: Self.font, color: weak, alignment: .trailing, on: canvas)
        let last = duration <= 0 ? tr("Live") : countsDown ? "−" + clockTime(duration - position.rounded(.down), like: duration) : clockTime(duration)
        texts[1].draw(last, in: Rect(line.x + line.width + 8, 0, side - 8, bounds.height), font: Self.font, color: weak, on: canvas)
        canvas.fill(line, radius: 2, ink.opacity(0.28))
        canvas.fill(Rect(line.x, line.y, max(0, end - line.x), line.height), radius: 2, ink.opacity(0.95))
        for mark in marks where mark > 0 && mark < duration { canvas.fill(Rect(x(mark) - 1, line.y - 1, 2, 6), (isOnFilm ? Color(0, 0, 0) : theme.windowBackground).opacity(0.8)) }
        if duration > 0, isPointedAt || isSliding || isFocused {
            let knob = Rect(end - 6, bounds.height / 2 - 6, 12, 12)
            canvas.shadow(knob, radius: 6, blur: 3, Color(0, 0, 0, 0.35))
            canvas.fill(knob, radius: 6, Color(1, 1, 1))
        }
        drawFocusRing(canvas)
    }
}

/// A thin line for how loud it is.
public final class VolumeLine: Control {
    public var value: Double { didSet { if value != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private let isOnFilm: Bool, onChange: (Double) -> Void
    public init(_ value: Double, isOnFilm: Bool = false, onChange: @escaping (Double) -> Void) {
        (self.value, self.isOnFilm, self.onChange) = (value, isOnFilm, onChange)
        super.init()
        accessibilityLabel = tr("Volume")
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 80, 20) }
    private func set(_ new: Double) { let v = min(max(new, 0), 1); if v != value { value = v; onChange(v) } }
    private func slide(_ event: MouseEvent) {
        let part = (event.location.x - 6) / max(1, bounds.width - 12)
        set(Theme.isRightToLeft ? 1 - part : part)
    }
    public override func mouseDown(_ event: MouseEvent) { if isEnabled { slide(event) } }
    public override func mouseDragged(_ event: MouseEvent) { if isEnabled { slide(event) } }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .right, .up: set(value + (Theme.isRightToLeft && event.key == .right ? -0.05 : 0.05))
        case .left, .down: set(value - (Theme.isRightToLeft && event.key == .left ? -0.05 : 0.05))
        default: return false
        }
        return true
    }
    public override func accessibilityAdjust(up: Bool) { set(value + (up ? 0.05 : -0.05)) }
    public override func accessibilitySet(_ value: Double) { if value.isFinite { set(value) } }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.slider)
        (element.isEnabled, element.number, element.actions) = (isEnabled, .init(value, 0...1, step: 0.05), [.adjust])
        return element
    }
    public override func draw(_ canvas: Canvas) {
        let ink = isOnFilm ? Color(1, 1, 1) : theme.text, line = Rect(6, bounds.height / 2 - 2, bounds.width - 12, 4), w = line.width * value
        canvas.fill(line, radius: 2, ink.opacity(0.28))
        canvas.fill(Rect(Theme.isRightToLeft ? line.x + line.width - w : line.x, line.y, w, 4), radius: 2, ink.opacity(0.95))
        let at = Theme.isRightToLeft ? line.x + line.width - w : line.x + w
        canvas.shadow(Rect(at - 5, bounds.height / 2 - 5, 10, 10), radius: 5, blur: 3, Color(0, 0, 0, 0.35))
        canvas.fill(Rect(at - 5, bounds.height / 2 - 5, 10, 10), radius: 5, Color(1, 1, 1))
        drawFocusRing(canvas)
    }
}

/// Glass over a film that is itself drawn in the window.
open class FilmGlass: View {
    public var cornerRadius = 18.0
    public override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame) }
    open override var acceptsMouse: Bool { true }
    open override func draw(_ canvas: Canvas) {
        canvas.blur(bounds, radius: cornerRadius, by: 24)
        canvas.fill(bounds, radius: cornerRadius, Color(0.09, 0.09, 0.1, 0.5))
        canvas.stroke(bounds.insetBy(0.5), radius: cornerRadius - 0.5, width: 1, Color(1, 1, 1, 0.16))
    }
}
