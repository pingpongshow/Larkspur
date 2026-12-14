import Foundation

/// A single line of editable text.
public final class TextField: EditableText {
    public var placeholder: String { didSet { setNeedsDisplay() } }
    /// Hides what is typed, and keeps it from the clipboard and input methods.
    public let isSecure: Bool
    /// Return was pressed. Return false to let the default button have it.
    public var onSubmit: (String) -> Bool = { _ in false }
    /// Escape was pressed. Return false to let the window have it.
    public var onCancel: () -> Bool = { false }
    /// The keyboard went to another view.
    public var onLeave: () -> Void = {}

    private var textLayout: TextLayout?
    private var layoutColor: Color?
    private var placeholderCache = CachedText()
    private var scroll = 0.0
    private let font: Font
    /// The only thing in its place, which needs no box and no ring.
    private let isPlain: Bool
    private var inset: Double { isPlain ? 2 : 8 }
    /// Gets keys before the field does, for a list that goes with it.
    public var onKey: (KeyEvent) -> Bool = { _ in false }

    public init(_ text: String = "", placeholder: String = "", isSecure: Bool = false, font: Font = Font(size: 13), isPlain: Bool = false, frame: Rect = Rect(0, 0, 0, 0)) {
        (self.placeholder, self.font, self.isPlain) = (placeholder, font, isPlain)
        self.isSecure = isSecure
        super.init(frame: frame)
        editor.replaceAll(with: clean(text))
    }

    public override var isSecureEntry: Bool { isSecure }
    /// Adds what the user may mean after what was written, selected, so that the next key replaces it.
    public func propose(_ rest: String) {
        let end = editor.length
        guard !rest.isEmpty, editor.marked == nil, !editor.hasSelection, editor.caret == end else { return }
        editor.replaceAll(with: editor.text + clean(rest))
        editor.select(anchor: editor.length, caret: end)
        contentChanged(notify: false)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 160, 28) }

    // MARK: Layout

    /// What is drawn: the text itself, or one bullet per character.
    private var displayText: String { isSecure ? String(repeating: "•", count: editor.text.count) : editor.text }

    private func displayOffset(_ offset: Int) -> Int {
        guard isSecure else { return offset }
        return editor.text[..<String.Index(utf16Offset: offset, in: editor.text)].count
    }
    private func textOffset(_ display: Int) -> Int {
        guard isSecure else { return display }
        let i = editor.text.index(editor.text.startIndex, offsetBy: min(display, editor.text.count))
        return i.utf16Offset(in: editor.text)
    }

    private func currentLayout() -> TextLayout {
        let color = isEnabled ? theme.text : theme.disabledText
        if let textLayout, layoutColor == color { return textLayout }
        let marked = editor.marked.map { displayOffset($0.lowerBound)..<displayOffset($0.upperBound) }
        let new = TextLayout(displayText, font: font, color: color, maxLines: 0, maxWidth: 1e6, underline: marked)
        // Right-to-left text starts at the far edge, so lay it out tightly.
        textLayout = new.width > 0 && new.isRightToLeft(at: 0)
            ? TextLayout(displayText, font: font, color: color, maxLines: 0, maxWidth: new.width.rounded(.up) + 1, underline: marked)
            : new
        layoutColor = color
        return textLayout!
    }

    /// A small button inside the field, at its end.
    public var accessory: View? {
        didSet {
            oldValue?.removeFromSuperview()
            if let accessory { addSubview(accessory) }
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    private static let accessoryWidth = 24.0
    private var accessoryRoom: Double { accessory == nil ? 0 : Self.accessoryWidth }
    /// Where the text is.
    private var textArea: Rect {
        Rect(inset + (Theme.isRightToLeft ? accessoryRoom : 0), 0, visibleWidth, bounds.height)
    }
    private var visibleWidth: Double { max(0, bounds.width - 2 * inset - accessoryRoom) }
    /// Where the text starts, before scrolling. Short right-to-left text sits
    /// against the right edge, and so does the caret of an empty field if the
    /// interface runs that way.
    private func originX(_ layout: TextLayout) -> Double {
        let isRightToLeft = layout.width > 0 ? layout.isRightToLeft(at: 0) : Theme.isRightToLeft
        guard isRightToLeft, layout.width < visibleWidth else { return textArea.x }
        return textArea.x + visibleWidth - layout.width.rounded(.up) - 1
    }
    private func textY(_ layout: TextLayout) -> Double { (bounds.height - layout.height) / 2 }

    override func textChanged() { textLayout = nil }
    override func revealCaret() {
        let layout = currentLayout()
        let x = layout.caret(at: displayOffset(editor.caret)).x
        if x - scroll > visibleWidth - 1 { scroll = x - visibleWidth + 1 }
        if x - scroll < 0 { scroll = x }
        // Never leave a gap after the text when it could fill the field.
        scroll = max(0, min(scroll, layout.width + 1 - visibleWidth))
    }
    public override func layout() {
        accessory?.frame = Rect(Theme.isRightToLeft ? 4 : bounds.width - Self.accessoryWidth - 4, 4, Self.accessoryWidth, bounds.height - 8)
        revealCaret()
    }

    override func offset(at p: Point) -> Int {
        let layout = currentLayout()
        return textOffset(layout.offset(at: Point(p.x - originX(layout) + scroll, layout.height / 2)))
    }
    override func isRightToLeft(at offset: Int) -> Bool { currentLayout().isRightToLeft(at: displayOffset(offset)) }
    override func isOutside(_ p: Point) -> Bool { p.x < textArea.x || p.x > textArea.x + textArea.width }

    public override var caretRect: Rect {
        let layout = currentLayout()
        let r = layout.caret(at: displayOffset(editor.caret))
        return Rect(originX(layout) - scroll + r.x - 1, textY(layout) + r.y, 2, r.height)
    }

    public override func focusChanged() {
        super.focusChanged()
        if !isFocused { onLeave() }
    }
    /// Typing then replaces what was there, as in every form.
    public override func focusedByKeyboard() { selectAll() }

    // MARK: Drawing

    public override func draw(_ canvas: Canvas) {
        let layout = currentLayout()
        if !isPlain {
            canvas.fill(bounds, radius: 7, theme.fieldBackground)
            canvas.stroke(bounds, radius: 7, width: 1, theme.fieldBorder)
        }
        canvas.clipped(to: textArea.insetBy(-2, 1)) {
            let x = originX(layout) - scroll, y = textY(layout)
            if editor.text.isEmpty {
                placeholderCache.draw(placeholder, in: textArea, font: font, color: theme.placeholder, on: canvas)
            }
            let range = editor.selection
            if !range.isEmpty, isFocused {
                let active = base?.isKey == true
                for r in layout.rects(for: displayOffset(range.lowerBound)..<displayOffset(range.upperBound)) {
                    canvas.fill(snapped(r.offsetBy(x, y)), active ? theme.selection : theme.inactiveSelection)
                }
            }
            canvas.draw(layout, at: Point(x, y))
            if caretVisible, range.isEmpty, isFocused, base?.isKey == true {
                canvas.fill(caretRect, radius: 1, theme.accent)
            }
        }
        if !isPlain { drawFocusRing(canvas) }
    }

    // MARK: Text

    override func clean(_ string: String) -> String {
        String(string.map { $0.isNewline || $0 == "\t" ? " " : $0 }
            .filter { !$0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } })
    }
    override func pasted(_ text: String) -> String { clean(text.trimmingCharacters(in: .newlines)) }

    public override func keyDown(_ event: KeyEvent) -> Bool {
        if editor.marked == nil, onKey(event) { return true }
        if event.key == .returnKey { return event.modifiers.isEmpty && onSubmit(editor.text) }
        if event.key == .escape, event.modifiers.isEmpty { return onCancel() }
        return super.keyDown(event)
    }

    override var accessibilityRole: Accessibility.Role { isSecure ? .secureField : .textField }
    public override var accessibility: Accessibility? {
        var element = super.accessibility
        element?.label = accessibilityLabel ?? placeholder
        element?.placeholder = placeholder
        return element
    }
    override func accessibilityText() -> Accessibility.Text {
        let layout = currentLayout()
        let lines = accessibilityLines(displayText, layout, x: originX(layout) - scroll, y: textY(layout), hidesWords: isSecure)
        return .init(lines: lines, anchor: characterIndex(editor.anchor), caret: characterIndex(editor.caret))
    }
}
