import Foundation

/// A field for looking something up, with a sign at its start and a button that
/// empties it. In a narrow toolbar it is only a button until it is used.
public final class SearchField: View {
    public var onChange: (String) -> Void = { _ in }
    /// Return or Down: on to what was found.
    public var onEnter: () -> Void = {}
    /// Escape in an empty field.
    public var onLeave: () -> Void = {}
    /// It was emptied with the button or with Escape.
    public var onClear: () -> Void = {}
    private let field: TextField
    private let clear: Clear
    private var ring = Spring(0, response: 0.2, damping: 1)
    private var isHovered = false { didSet { setNeedsDisplay() } }
    private static let button = 32.0

    public init(_ placeholder: String = tr("Search")) {
        field = TextField(placeholder: placeholder, isPlain: true)
        clear = Clear()
        super.init()
        addSubview(field)
        addSubview(clear)
        clear.isHidden = true
        field.onChange = { [unowned self] in changed(); onChange($0) }
        field.onFocus = { [unowned self] _ in
            updateRing()
            window?.toolbar?.setNeedsLayout()
            setNeedsDisplay()
        }
        field.onCancel = { [unowned self] in
            if field.text.isEmpty { onLeave() } else { empty() }
            return true
        }
        field.onSubmit = { [unowned self] _ in onEnter(); return true }
        field.onKey = { [unowned self] in
            guard $0.key == .down, $0.modifiers.isEmpty else { return false }
            onEnter()
            return true
        }
        clear.action = { [unowned self] in empty(); window?.focus(field) }
    }
    public var text: String {
        get { field.text }
        set { if newValue != field.text { field.text = newValue; changed() } }
    }
    public var isEditing: Bool { field.isFocused }
    /// Gives it the keyboard, with what is in it selected.
    public func edit() { window?.focus(field); field.selectAll() }
    private func updateRing() { ring.target = field.isFocused && base?.isKey == true ? 1 : 0 }
    public override func windowActivityChanged() { updateRing(); setNeedsDisplay() }
    public override var drawingOutset: Double { 4 }
    private func changed() {
        clear.isHidden = field.text.isEmpty
        window?.toolbar?.setNeedsLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }
    private func empty() { text = ""; onClear() }

    // MARK: Layout

    var isInUse: Bool { isEditing || !text.isEmpty }
    /// How wide it gets if there is this much room.
    func width(for room: Double) -> Double { room >= 120 ? min(200, room) : isInUse ? max(96, min(150, room)) : Self.button }
    private var isButton: Bool { bounds.width <= Self.button }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, 28) }
    public override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width
        let end = clear.isHidden ? 8.0 : 26
        field.frame = isButton ? Rect(0, 0, 0, 0) : Rect(rtl ? end : 27, 1, max(0, w - 27 - end), bounds.height - 2)
        clear.frame = isButton ? Rect(0, 0, 0, 0) : Rect(rtl ? 4 : w - 24, 4, 20, bounds.height - 8)
    }
    public override func animate(by dt: Double) -> Bool {
        guard !ring.isSettled else { return false }
        ring.advance(by: dt)
        setNeedsDisplay()
        return !ring.isSettled
    }

    // MARK: Mouse

    /// The field itself handles clicks on its text.
    public override var acceptsMouse: Bool { true }
    public override func mouseEntered() { isHovered = true }
    public override func mouseExited() { isHovered = false }
    public override func mouseDown(_ event: MouseEvent) { if isButton { edit() } else { window?.focus(field) } }

    public override func draw(_ canvas: Canvas) {
        let isActive = window?.isActive == true, rtl = Theme.isRightToLeft
        if isButton {
            if isHovered { canvas.fill(bounds, radius: 6, theme.text.opacity(0.06)) }
            return canvas.draw(.search, in: bounds, size: 19, isActive ? theme.text.opacity(0.78) : theme.secondaryText.opacity(0.7))
        }
        let round = bounds.height / 2
        canvas.fill(bounds, radius: round, theme.text.opacity(isActive ? 0.065 : 0.04))
        canvas.stroke(bounds.insetBy(0.5), radius: round - 0.5, width: 1, theme.text.opacity(0.07))
        canvas.draw(.search, in: Rect(rtl ? bounds.width - 27 : 7, 0, 20, bounds.height), size: 17, theme.secondaryText)
        if ring.value > 0.001 {
            let reach = 3 * ring.value
            canvas.stroke(bounds.insetBy(-reach), radius: round + reach, width: reach, theme.accent.opacity(0.5 * ring.value))
        }
    }

    private final class Clear: View {
        var action: () -> Void = {}
        private var isPressed = false { didSet { setNeedsDisplay() } }
        override var acceptsMouse: Bool { true }
        override func mouseDown(_ event: MouseEvent) { isPressed = true }
        override func mouseUp(_ event: MouseEvent) { isPressed = false; if bounds.contains(event.location) { action() } }
        override var accessibility: Accessibility? {
            var element = Accessibility(.button, label: tr("Clear"))
            element.actions = [.press]
            return element
        }
        override func accessibilityPress() { action() }
        override func draw(_ canvas: Canvas) {
            guard bounds.width > 0 else { return }
            let r = Rect(bounds.width / 2 - 7, bounds.height / 2 - 7, 14, 14)
            canvas.fill(r, radius: 7, theme.text.opacity(isPressed ? 0.6 : 0.38))
            canvas.draw(Symbol(path: "M6 6 L14 14 M14 6 L6 14"), in: r, size: 12, weight: 2.4, theme.windowBackground)
        }
    }
}
