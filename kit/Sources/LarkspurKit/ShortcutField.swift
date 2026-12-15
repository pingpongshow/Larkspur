/// Shows a keyboard shortcut. A click, or Space, waits for another one.
public final class ShortcutField: PressControl {
    public private(set) var shortcut: Shortcut?
    /// The user pressed another one, or Delete for none.
    public var onChange: (Shortcut?) -> Void
    /// Takes keys that type text too, not only those with Command and the like.
    public var allowsPlainKeys = false
    public var placeholder = tr("None") { didSet { setNeedsDisplay() } }
    public private(set) var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            setNeedsDisplay()
            Application.shared.captureKeys(isRecording)
        }
    }
    private var cache = CachedText()

    public init(_ shortcut: Shortcut? = nil, onChange: @escaping (Shortcut?) -> Void = { _ in }) {
        self.shortcut = shortcut
        self.onChange = onChange
        super.init()
    }
    public func set(_ new: Shortcut?) {
        guard new != shortcut else { return }
        shortcut = new
        setNeedsDisplay()
    }

    /// Every key belongs to it, also those of the menus.
    override var recordsKeys: Bool { isRecording }
    public override var takesFocusOnClick: Bool { true }
    public override func press() {
        guard isEnabled else { return }
        // Assistive software presses it without giving it the keyboard.
        if !isFocused { base?.focus(self) }
        isRecording.toggle()
    }
    public override func focusChanged() {
        super.focusChanged()
        if !isFocused { isRecording = false }
    }
    public override func windowActivityChanged() {
        super.windowActivityChanged()
        if window?.isKey != true { isRecording = false }
    }
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard isRecording else { return super.keyDown(event) }
        guard !event.isRepeat, event.key != .other else { return true }
        if event.modifiers.isEmpty, !allowsPlainKeys {
            switch event.key {
            case .escape: isRecording = false; return true
            case .deleteBackward, .deleteForward: finish(nil); return true
            case .function: break
            default: return true
            }
        } else if event.modifiers == .shift, !allowsPlainKeys { return true }
        finish(Shortcut(event.key, event.modifiers))
        return true
    }
    private func finish(_ new: Shortcut?) {
        isRecording = false
        guard new != shortcut else { return }
        set(new)
        onChange(new)
    }

    private var text: String { isRecording ? tr("Type Shortcut") : shortcut?.description ?? placeholder }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(130, 26) }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.button, value: text)
        element.isEnabled = isEnabled
        element.actions = [.press]
        element.isAnnounced = isRecording
        return element
    }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 6, pressed(theme.fieldBackground))
        canvas.stroke(bounds, radius: 6, width: 1, isRecording ? theme.accent : theme.fieldBorder)
        let isFaint = isRecording || shortcut == nil || !isEnabled
        cache.draw(text, in: bounds.insetBy(6, 0), font: Font(size: 13), color: isFaint ? theme.secondaryText : theme.text, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
}
