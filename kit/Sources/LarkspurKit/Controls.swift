import Foundation

/// Anything that is clicked, or pressed with the space bar. Releasing outside
/// cancels, as on every desktop.
open class PressControl: Control {
    public private(set) var isPressed = false { didSet { if isPressed != oldValue { setNeedsDisplay() } } }

    /// What pressing does.
    open func press() {}

    open override func mouseDown(_ event: MouseEvent) { isPressed = true }
    open override func mouseDragged(_ event: MouseEvent) { isPressed = bounds.contains(event.location) }
    open override func mouseUp(_ event: MouseEvent) {
        let hit = isPressed && bounds.contains(event.location)
        isPressed = false
        if hit, isEnabled { press() }
    }
    open override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.key == .space, event.modifiers.isEmpty else { return false }
        if !event.isRepeat, isEnabled { press() }
        return true
    }
    open override func accessibilityPress() { if isEnabled { press() } }

    /// Darker in the light look and lighter in the dark one while pressed.
    public func pressed(_ color: Color, _ amount: Double = 0.14) -> Color {
        isPressed ? color.mixed(with: Theme.appearance == .dark ? Color(1, 1, 1, color.a) : Color(0, 0, 0, color.a), amount) : color
    }
    /// The colour of what is on, which is grey while the window is not in use.
    var onColor: Color { base?.isActive == true ? theme.accent : theme.inactiveButton }
}

public final class Button: PressControl {
    public enum Style: Sendable { case prominent, standard, destructive }
    public var title: String { didSet { if title != oldValue { setNeedsDisplay(); setNeedsLayout() } } }
    public var symbol: Symbol? { didSet { setNeedsDisplay(); setNeedsLayout() } }
    public var style: Style { didSet { setNeedsDisplay() } }
    /// Return presses this button from anywhere in the window.
    public var isDefault = false
    /// Escape does.
    public var isCancel = false
    public var action: () -> Void
    private var cache = CachedText()
    private static let font = Font(size: 13, weight: 500)

    public init(_ title: String, frame: Rect = Rect(0, 0, 0, 0), symbol: Symbol? = nil, style: Style = .standard, action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.style = style; self.action = action
        super.init(frame: frame)
    }

    public override func press() { if isEnabled { action() } }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let text = title.isEmpty ? 0 : TextLayout(title, font: Self.font, color: theme.text).width.rounded(.up) + 1
        return Size(max(title.isEmpty ? 32 : 64, text + (symbol == nil ? 0 : title.isEmpty ? 18 : 24) + 28), 28)
    }

    public override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: title)
        element.isEnabled = isEnabled
        element.actions = [.press]
        return element
    }

    public override var ringRadius: Double { bounds.height / 2 }
    public override func draw(_ canvas: Canvas) {
        let prominent = style == .prominent && base?.isActive == true
        let fill = pressed(prominent ? theme.accent : theme.controlBackground)
        canvas.bezel(bounds, isEnabled ? fill : fill.opacity(0.5), isFlat: prominent)
        let color = !isEnabled ? theme.disabledText : prominent ? theme.onAccent : style == .destructive ? theme.destructive : theme.text
        var inner = bounds.insetBy(10, 0)
        if let symbol {
            let text = title.isEmpty ? 0 : min(inner.width - 22, TextLayout(title, font: Self.font, color: color).width + 1)
            let whole = text + (title.isEmpty ? 18 : 22), left = (bounds.width - whole) / 2
            let rtl = Theme.isRightToLeft
            canvas.draw(symbol, in: Rect(rtl ? bounds.width - left - 18 : left, 0, 18, bounds.height), size: 17, color)
            inner = Rect(rtl ? left : left + 22, 0, text, bounds.height)
        }
        cache.draw(title, in: inner, font: Self.font, color: color, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
}

/// A title with a mark before it, as check boxes and radio buttons have.
public class MarkControl: PressControl {
    public let title: String
    private var cache = CachedText()
    static let mark = 15.0
    public override var ringRadius: Double { 4 }

    init(_ title: String) { self.title = title; super.init() }

    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(title.isEmpty ? Self.mark : Self.mark + 8 + TextLayout(title, font: Font(), color: theme.text).width.rounded(.up) + 1, 20)
    }
    var markRect: Rect {
        Rect(Theme.isRightToLeft ? bounds.width - Self.mark : 0, ((bounds.height - Self.mark) / 2).rounded(), Self.mark, Self.mark)
    }
    public override var ringRect: Rect { markRect }
    func drawTitle(_ canvas: Canvas) {
        let gap = Self.mark + 8
        cache.draw(title, in: Rect(Theme.isRightToLeft ? 0 : gap, 0, bounds.width - gap, bounds.height), font: Font(),
                   color: isEnabled ? theme.text : theme.disabledText, on: canvas)
    }
}

public final class Checkbox: MarkControl {
    public enum State: Sendable { case off, on, mixed }
    /// Mixed stands for several things of which some are on. A click never sets it.
    public var state: State { didSet { if state != oldValue { amount.target = state == .off ? 0 : 1; setNeedsDisplay(); accessibilityChanged() } } }
    public var onChange: (Bool) -> Void
    private var amount: Spring

    public init(_ title: String, state: State = .off, onChange: @escaping (Bool) -> Void = { _ in }) {
        self.state = state; self.onChange = onChange
        amount = Spring(state == .off ? 0 : 1, response: 0.22, damping: 0.8)
        super.init(title)
    }
    public override func press() {
        state = state == .on ? .off : .on
        onChange(state == .on)
    }
    public override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !amount.isSettled else { return ring }
        amount.advance(by: dt)
        setNeedsDisplay()
        return ring || !amount.isSettled
    }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.checkBox, label: title)
        element.isEnabled = isEnabled
        element.actions = [.press]
        element.toggle = state == .on ? .on : state == .off ? .off : .mixed
        return element
    }
    public override func draw(_ canvas: Canvas) {
        let box = markRect, shown = max(0, min(1, amount.value)), fade = isEnabled ? 1 : 0.5
        canvas.fill(box, radius: 4, pressed(theme.controlBackground).opacity(fade))
        canvas.stroke(box, radius: 4, width: 1, theme.fieldBorder.opacity(1.4))
        if shown > 0 {
            canvas.fill(box, radius: 4, pressed(onColor).opacity(shown * fade))
            let ink = base?.isActive == true ? theme.onAccent : theme.text
            canvas.draw(state == .mixed ? .dash : .check, in: box, size: 15 * (0.5 + 0.5 * amount.value), weight: 1.9, ink.opacity(shown * fade))
        }
        drawTitle(canvas)
        drawFocusRing(canvas)
    }
}

/// Choices of which one is taken. The arrow keys move between them.
public final class RadioGroup: View {
    public private(set) var buttons: [RadioButton] = []
    public var selected: Int? {
        didSet {
            guard selected != oldValue else { return }
            for (i, button) in buttons.enumerated() { button.isOn = i == selected }
        }
    }
    public var onChange: (Int) -> Void
    public var isEnabled = true { didSet { for button in buttons { button.isEnabled = isEnabled } } }
    private static let spacing = 6.0

    public init(_ titles: [String], selected: Int? = 0, onChange: @escaping (Int) -> Void = { _ in }) {
        self.onChange = onChange
        super.init()
        setTitles(titles, selected: selected)
    }
    /// Other choices. `onChange` is not called.
    public func setTitles(_ titles: [String], selected: Int?) {
        if titles != buttons.map(\.title) {
            buttons.forEach { $0.removeFromSuperview() }
            buttons = titles.enumerated().map { RadioButton($1, $0, self) }
            for button in buttons { button.isEnabled = isEnabled; addSubview(button) }
            setNeedsLayout()
        }
        self.selected = selected
        for (i, button) in buttons.enumerated() { button.isOn = i == selected }
    }
    fileprivate func choose(_ i: Int) {
        guard i != selected else { return }
        selected = i
        onChange(i)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(buttons.map { $0.naturalSize().width }.max() ?? 0, Double(buttons.count) * (20 + Self.spacing) - Self.spacing)
    }
    public override func layout() {
        for (i, button) in buttons.enumerated() {
            let width = min(bounds.width, button.naturalSize().width)
            button.frame = Rect(Theme.isRightToLeft ? bounds.width - width : 0, Double(i) * (20 + Self.spacing), width, 20)
        }
    }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, let i = buttons.firstIndex(where: { $0.isFocused }) else { return false }
        let step: Int
        switch event.key {
        case .down: step = 1
        case .up: step = -1
        case .right: step = Theme.isRightToLeft ? -1 : 1
        case .left: step = Theme.isRightToLeft ? 1 : -1
        default: return false
        }
        let next = (i + step + buttons.count) % buttons.count
        choose(next)
        base?.focus(buttons[next])
        return true
    }
    public override var accessibility: Accessibility? { Accessibility(.radioGroup) }
}

public final class RadioButton: MarkControl {
    public internal(set) var isOn = false { didSet { if isOn != oldValue { amount.target = isOn ? 1 : 0; setNeedsDisplay() } } }
    private let index: Int
    private unowned let group: RadioGroup
    private var amount = Spring(0, response: 0.22, damping: 0.8)
    public override var ringRadius: Double { Self.mark / 2 }

    fileprivate init(_ title: String, _ index: Int, _ group: RadioGroup) { self.index = index; self.group = group; super.init(title) }

    public override func press() { group.choose(index) }
    /// Tab reaches only the chosen one; the arrows go on from there.
    public override var acceptsFocus: Bool { isEnabled && (isOn || group.selected == nil && index == 0) }
    public override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !amount.isSettled else { return ring }
        amount.advance(by: dt)
        setNeedsDisplay()
        return ring || !amount.isSettled
    }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.radioButton, label: title)
        element.isEnabled = isEnabled
        element.actions = [.press]
        element.toggle = isOn ? .on : .off
        element.position = .init(index, group.buttons.count)
        return element
    }
    public override func draw(_ canvas: Canvas) {
        let ring = markRect, shown = max(0, min(1, amount.value)), fade = isEnabled ? 1 : 0.5
        canvas.fill(ring, radius: 8, pressed(theme.controlBackground).opacity(fade))
        canvas.stroke(ring, radius: 8, width: 1, theme.fieldBorder.opacity(1.4))
        if shown > 0 {
            canvas.fill(ring, radius: 8, pressed(onColor).opacity(shown * fade))
            let ink = base?.isActive == true ? theme.onAccent : theme.text
            canvas.fill(ring.insetBy(Self.mark / 2 - 3 * amount.value), radius: 3, ink.opacity(shown * fade))
        }
        drawTitle(canvas)
        drawFocusRing(canvas)
    }
}

/// Turns something on or off at once. It can be clicked or slid.
public final class Switch: Control {
    /// Its knob follows a finger.
    public override func takesTouchDrag(at point: Point) -> Bool { true }

    // Screen readers are told also when the app changes it.
    public var isOn: Bool { didSet { if isOn != oldValue { position.target = isOn ? 1 : 0; setNeedsDisplay(); accessibilityChanged() } } }
    public var onChange: (Bool) -> Void
    private var position: Spring
    private var press = Spring(0, response: 0.2, damping: 1)
    private var drag: (start: Double, hasMoved: Bool)?
    private static let size = Size(38, 22)
    public override var ringRadius: Double { Self.size.height / 2 }

    public init(isOn: Bool = false, onChange: @escaping (Bool) -> Void = { _ in }) {
        self.isOn = isOn; self.onChange = onChange
        position = Spring(isOn ? 1 : 0, response: 0.25, damping: 0.85)
        super.init()
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Self.size }
    private var track: Rect { Rect(Theme.isRightToLeft ? bounds.width - Self.size.width : 0, ((bounds.height - Self.size.height) / 2).rounded(), Self.size.width, Self.size.height) }
    public override var ringRect: Rect { track }

    private func set(_ new: Bool) {
        position.target = new ? 1 : 0
        setNeedsDisplay()
        guard new != isOn else { return }
        isOn = new
        onChange(new)
    }
    public override func mouseDown(_ event: MouseEvent) {
        drag = (event.location.x, false)
        press.target = 1
        setNeedsDisplay()
    }
    public override func mouseDragged(_ event: MouseEvent) {
        guard let start = drag?.start else { return }
        let moved = (event.location.x - start) * (Theme.isRightToLeft ? -1 : 1)
        if abs(moved) > 3 { drag?.hasMoved = true }
        guard drag?.hasMoved == true else { return }
        position.target = max(0, min(1, (isOn ? 1 : 0) + moved / (Self.size.width - Self.size.height)))
        setNeedsDisplay()
    }
    public override func mouseUp(_ event: MouseEvent) {
        press.target = 0
        if drag?.hasMoved == true { set(position.target > 0.5) } else if bounds.contains(event.location) { set(!isOn) }
        drag = nil
        setNeedsDisplay()
    }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.key == .space, event.modifiers.isEmpty else { return false }
        if !event.isRepeat { set(!isOn) }
        return true
    }
    public override func accessibilityPress() { if isEnabled { set(!isOn) } }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.switchButton)
        element.isEnabled = isEnabled
        element.actions = [.press]
        element.toggle = isOn ? .on : .off
        return element
    }
    public override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !position.isSettled || !press.isSettled else { return ring }
        position.advance(by: dt); press.advance(by: dt)
        setNeedsDisplay()
        return ring || !position.isSettled || !press.isSettled
    }
    public override func draw(_ canvas: Canvas) {
        let fade = isEnabled ? 1 : 0.5, on = max(0, min(1, position.value))
        let color = theme.track.mixed(with: base?.isActive == true ? theme.accent : theme.inactiveButton, on)
        canvas.fill(track, radius: track.height / 2, color.opacity(fade))
        // The knob widens a little under the finger.
        let side = track.height - 4, width = side + 3 * press.value
        let x = 2 + on * (track.width - 4 - width)
        drawKnob(Rect(track.x + (Theme.isRightToLeft ? track.width - x - width : x), track.y + 2, width, side), canvas)
        drawFocusRing(canvas)
    }
}

extension Control {
    func drawKnob(_ r: Rect, _ canvas: Canvas) {
        let radius = min(r.width, r.height) / 2
        canvas.shadow(r.offsetBy(0, 1), radius: radius, blur: 3, Color(0, 0, 0, 0.28))
        canvas.fill(r, radius: radius, isEnabled ? Color(1, 1, 1) : theme.disabledKnob)
    }
}

public final class Slider: Control {
    /// Its knob follows a finger.
    public override func takesTouchDrag(at point: Point) -> Bool { true }

    public let range: ClosedRange<Double>
    /// The distance between the values it can have; 0 for any value.
    public let step: Double
    public var showsTicks: Bool { didSet { setNeedsDisplay() } }
    public private(set) var value: Double
    /// Runs all the time while sliding.
    public var onChange: (Double) -> Void
    private var shown: Spring
    private var grip: Double?
    /// A thin line in the colour of the text, for glass. The knob only shows
    /// while it is of use.
    public var isSlim = false { didSet { setNeedsDisplay() } }
    /// The value that means no change, from where the line is coloured.
    public var origin: Double? { didSet { setNeedsDisplay() } }
    private var isPointedAt = false
    public override func mouseInside(_ isInside: Bool) { isPointedAt = isInside; if isSlim { setNeedsDisplay() } }
    private static let knob = 20.0
    public override var ringRadius: Double { Self.knob / 2 }

    public init(_ value: Double, in range: ClosedRange<Double> = 0...1, step: Double = 0, showsTicks: Bool = false,
                onChange: @escaping (Double) -> Void = { _ in }) {
        precondition(range.lowerBound < range.upperBound)
        self.range = range; self.step = step; self.showsTicks = showsTicks; self.onChange = onChange
        self.value = max(range.lowerBound, min(range.upperBound, value))
        shown = Spring(0, response: 0.2, damping: 1)
        super.init()
        shown = Spring(part, response: 0.2, damping: 1)
    }
    private var part: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    public func set(_ new: Double) {
        var new = new
        if step > 0 { new = range.lowerBound + ((new - range.lowerBound) / step).rounded() * step }
        new = max(range.lowerBound, min(range.upperBound, new))
        guard new != value else { return }
        value = new
        shown.target = part
        setNeedsDisplay()
    }
    private func change(to new: Double, animated: Bool) {
        let old = value
        set(new)
        if !animated, step == 0 { shown = Spring(part, response: 0.2, damping: 1) }
        if value != old { onChange(value) }
    }

    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 160, showsTicks ? 30 : 22) }
    private var length: Double { max(1, bounds.width - Self.knob) }
    private func x(_ part: Double) -> Double { Self.knob / 2 + length * (Theme.isRightToLeft ? 1 - part : part) }
    private var middle: Double { showsTicks ? Self.knob / 2 + 1 : (bounds.height / 2).rounded() }
    private var knobRect: Rect { Rect(x(shown.value) - Self.knob / 2, middle - Self.knob / 2, Self.knob, Self.knob) }
    public override var ringRect: Rect { knobRect }

    private func valueAt(_ x: Double) -> Double {
        let part = (x - Self.knob / 2) / length
        return range.lowerBound + (Theme.isRightToLeft ? 1 - part : part) * (range.upperBound - range.lowerBound)
    }
    public override func mouseDown(_ event: MouseEvent) {
        // Holding the knob off its middle must not make it jump.
        let off = event.location.x - x(part)
        grip = abs(off) <= Self.knob / 2 ? off : 0
        if grip == 0 { change(to: valueAt(event.location.x), animated: true) }
    }
    public override func mouseDragged(_ event: MouseEvent) { if let grip { change(to: valueAt(event.location.x - grip), animated: false) } }
    public override func mouseUp(_ event: MouseEvent) { grip = nil; setNeedsDisplay() }

    private var keyStep: Double { step > 0 ? step : (range.upperBound - range.lowerBound) / 20 }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        let right = Theme.isRightToLeft ? -1.0 : 1
        switch event.key {
        case .right: change(to: value + keyStep * right, animated: true)
        case .left: change(to: value - keyStep * right, animated: true)
        case .up: change(to: value + keyStep, animated: true)
        case .down: change(to: value - keyStep, animated: true)
        case .home: change(to: range.lowerBound, animated: true)
        case .end: change(to: range.upperBound, animated: true)
        default: return false
        }
        return true
    }
    public override func accessibilityAdjust(up: Bool) { if isEnabled { change(to: value + (up ? keyStep : -keyStep), animated: true) } }
    public override func accessibilitySet(_ value: Double) { if isEnabled, value.isFinite { change(to: value, animated: true) } }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.slider)
        element.isEnabled = isEnabled
        element.number = .init(value, range, step: keyStep)
        element.actions = [.adjust]
        return element
    }
    public override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard !shown.isSettled else { return ring }
        shown.advance(by: dt)
        setNeedsDisplay()
        return ring || !shown.isSettled
    }
    public override func draw(_ canvas: Canvas) {
        let track = Rect(2, middle - 2, bounds.width - 4, 4), knob = knobRect, fade = isEnabled ? 1 : 0.5
        canvas.fill(track, radius: 2, (isSlim ? theme.text.opacity(0.28) : theme.track).opacity(fade))
        var filled = Theme.isRightToLeft ? Rect(knob.x + 10, track.y, track.x + track.width - knob.x - 10, 4) : Rect(track.x, track.y, knob.x + 10 - track.x, 4)
        if let origin {
            let from = x((origin - range.lowerBound) / (range.upperBound - range.lowerBound)), to = knob.x + 10
            filled = Rect(min(from, to), track.y, abs(to - from), 4)
            canvas.fill(Rect(from - 1, middle - 4.5, 2, 9), radius: 1, theme.track.opacity(fade))
        }
        if isSlim {
            // Up to the value itself, as nothing covers its end.
            let end = x(shown.value), line = Theme.isRightToLeft ? Rect(end, track.y, track.x + track.width - end, 4) : Rect(track.x, track.y, end - track.x, 4)
            canvas.fill(line, radius: 2, theme.text.opacity(fade))
            guard isEnabled, grip != nil || isPointedAt || isFocused else { return }
        } else { canvas.fill(filled, radius: 2, (base?.isActive == true ? theme.accent : theme.inactiveButton).opacity(fade)) }
        if showsTicks, step > 0 {
            let count = Int(((range.upperBound - range.lowerBound) / step).rounded())
            for i in 0...max(1, min(count, 100)) {
                canvas.fill(Rect(x(Double(i) / Double(max(1, count))) - 0.5, middle + 12, 1, 5), theme.secondaryText.opacity(0.6 * fade))
            }
        }
        let color = isEnabled ? (grip == nil ? Color(1, 1, 1) : Color(hex: 0xEDEDF0)) : theme.disabledKnob
        canvas.shadow(knob.insetBy(1).offsetBy(0, 1), radius: 9, blur: 4, Color(0, 0, 0, 0.32))
        canvas.fill(knob.insetBy(1), radius: 9, color)
        drawFocusRing(canvas)
    }
}

/// How far along something is. Without a value it only shows that it goes on.
public final class ProgressBar: View {
    public var value: Double? {
        didSet {
            guard value != oldValue else { return }
            shown.target = max(0, min(1, value ?? 0))
            setNeedsDisplay()
        }
    }
    private var shown = Spring(0, response: 0.4, damping: 1)
    private var phase = 0.0

    public init(_ value: Double? = nil) {
        self.value = value
        shown = Spring(max(0, min(1, value ?? 0)), response: 0.4, damping: 1)
        super.init()
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 160, 6) }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.progress)
        element.number = .init(value, 0...1)
        return element
    }
    public override func animate(by dt: Double) -> Bool {
        if value == nil {
            phase = (phase + dt / 1.4).truncatingRemainder(dividingBy: 1)
            setNeedsDisplay()
            return true
        }
        guard !shown.isSettled else { return false }
        shown.advance(by: dt)
        setNeedsDisplay()
        return !shown.isSettled
    }
    public override func draw(_ canvas: Canvas) {
        let track = Rect(0, ((bounds.height - 6) / 2).rounded(), bounds.width, 6)
        let color = base?.isActive == true ? theme.accent : theme.inactiveButton
        canvas.fill(track, radius: 3, theme.track)
        canvas.clipped(to: track, radius: 3) {
            if value == nil {
                let width = track.width * 0.35, eased = phase * phase * (3 - 2 * phase)
                let x = -width + (track.width + width) * (Theme.isRightToLeft ? 1 - eased : eased)
                canvas.fill(Rect(x, track.y, width, 6), radius: 3, color)
            } else if shown.value > 0 {
                let width = max(6, track.width * shown.value)
                canvas.fill(Rect(Theme.isRightToLeft ? track.width - width : 0, track.y, width, 6), radius: 3, color)
            }
        }
    }
}

/// A small wheel that turns while something takes time.
public final class Spinner: View {
    public var isSpinning = true { didSet { setNeedsDisplay() } }
    private var phase = 0.0
    public init() { super.init() }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(18, 18) }
    public override var accessibility: Accessibility? {
        guard isSpinning else { return nil }
        var element = Accessibility(.progress, label: tr("In progress"))
        element.number = .init(nil, 0...1)
        return element
    }
    public override func animate(by dt: Double) -> Bool {
        guard isSpinning else { return false }
        phase = (phase + dt / 0.9).truncatingRemainder(dividingBy: 1)
        setNeedsDisplay()
        return true
    }
    public override func draw(_ canvas: Canvas) {
        guard isSpinning else { return }
        let c = Point(bounds.width / 2, bounds.height / 2), outer = min(bounds.width, bounds.height) / 2 - 1
        for i in 0..<8 {
            let angle = Double(i) / 8 * 2 * .pi
            let age = (phase - Double(i) / 8 + 1).truncatingRemainder(dividingBy: 1)
            let (x, y) = (sin(angle), -cos(angle))
            canvas.line(from: Point(c.x + x * outer * 0.5, c.y + y * outer * 0.5), to: Point(c.x + x * outer * 0.92, c.y + y * outer * 0.92),
                        width: outer * 0.22, theme.text.opacity(0.15 + 0.6 * (1 - age) * (1 - age)))
        }
    }
}

/// Shows one choice; pressing it opens a menu with all of them, which lies
/// over the button with the present choice in place.
public final class PopUpButton: Control {
    public var choices: [String] { didSet { setNeedsDisplay(); setNeedsLayout() } }
    public var selected: Int { didSet { if selected != oldValue { setNeedsDisplay() } } }
    public var onChange: (Int) -> Void
    private var isOpen = false { didSet { setNeedsDisplay() } }
    private var cache = CachedText()
    private static let inset = 10.0
    /// Without a face, the value and two small arrows, as in the rows of System Settings on macOS 26.
    public var isBorderless = false { didSet { if isBorderless != oldValue { setNeedsDisplay(); superview?.setNeedsLayout() } } }
    private var isHovered = false { didSet { if isHovered != oldValue { setNeedsDisplay() } } }
    public override func mouseEntered() { isHovered = true }
    public override func mouseExited() { isHovered = false }

    public init(_ choices: [String], selected: Int = 0, onChange: @escaping (Int) -> Void = { _ in }) {
        self.choices = choices; self.selected = selected; self.onChange = onChange
        super.init()
    }
    private var title: String { choices.indices.contains(selected) ? choices[selected] : "" }
    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size((choices.map { TextLayout($0, font: Font(), color: theme.text).width }.max() ?? 0).rounded(.up) + Self.inset + 34, 28)
    }
    private func open() {
        guard isEnabled, !choices.isEmpty else { return }
        isOpen = true
        let menu = Menu(choices.enumerated().map { i, title in
            MenuItem(title, state: i == selected ? .on : .off) { [weak self] in self?.choose(i) }
        })
        menu.open(over: self, item: max(0, min(selected, choices.count - 1)), textAt: Self.inset) { [weak self] in self?.isOpen = false }
    }
    private func choose(_ i: Int) {
        guard i != selected else { return }
        selected = i
        onChange(i)
    }
    public override func mouseDown(_ event: MouseEvent) { open() }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, [.space, .down, .up].contains(event.key) else { return false }
        open()
        return true
    }
    public override func accessibilityPress() { open() }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.popUpButton, value: title)
        element.isEnabled = isEnabled
        element.actions = [.press]
        element.opensMenu = true
        element.isExpanded = isOpen
        return element
    }
    public override var ringRadius: Double { bounds.height / 2 }
    public override func draw(_ canvas: Canvas) {
        let fade = isEnabled ? 1 : 0.5
        if isBorderless {
            let rtl = Theme.isRightToLeft
            if (isHovered || isOpen) && isEnabled { canvas.fill(bounds, radius: bounds.height / 2, theme.text.opacity(isOpen ? 0.1 : 0.06)) }
            canvas.draw(.chevronUpDown, in: Rect(rtl ? 6 : bounds.width - 20, 0, 14, bounds.height), size: 13, weight: 1.6, theme.secondaryText.opacity(fade))
            let width = bounds.width - Self.inset - 24
            cache.draw(title, in: Rect(rtl ? bounds.width - Self.inset - width : Self.inset, 0, width, bounds.height), font: Font(),
                       color: isEnabled ? theme.text : theme.disabledText, alignment: .trailing, on: canvas)
            return drawFocusRing(canvas)
        }
        canvas.bezel(bounds, theme.controlBackground.opacity(fade))
        let rtl = Theme.isRightToLeft, side = bounds.height - 8
        let arrows = Rect(rtl ? 4 : bounds.width - 4 - side, 4, side, side)
        let isInUse = base?.isActive == true && isEnabled
        canvas.fill(arrows, radius: side / 2, isInUse ? theme.accent : theme.track.opacity(fade))
        canvas.draw(.chevronUpDown, in: arrows, size: 16, weight: 1.6, isInUse ? theme.onAccent : theme.text.opacity(fade))
        let width = bounds.width - Self.inset - side - 8
        cache.draw(title, in: Rect(rtl ? bounds.width - Self.inset - width : Self.inset, 0, width, bounds.height), font: Font(),
                   color: isEnabled ? theme.text : theme.disabledText, on: canvas)
        drawFocusRing(canvas)
    }
}

extension Canvas {
    /// The face of a button as in macOS 26: a capsule that stands a little off the window, with a fine edge.
    public func bezel(_ r: Rect, _ fill: Color, isFlat: Bool = false) {
        let dark = Theme.appearance == .dark, radius = min(r.width, r.height) / 2
        if !isFlat { shadow(r.offsetBy(0, 0.5), radius: radius, blur: 2.5, Color(0, 0, 0, dark ? 0.35 : 0.12)) }
        self.fill(r, radius: radius, fill)
        if !isFlat { stroke(r.insetBy(0.25), radius: radius - 0.25, width: 0.5, dark ? Color(1, 1, 1, 0.12) : Color(0, 0, 0, 0.10)) }
    }
}
