import Foundation
@_spi(Shell) import LarkspurKit

/// Fills the view it is in.
final class Filling: View {
    private let inner: View
    init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
    override func layout() {
        if let superview { frame = superview.bounds }
        inner.frame = bounds
    }
}

/// Looks for text, and puts other text in its place.
final class FindBar: View {
    var onChange: () -> Void = {}, onNext: (_ up: Bool) -> Void = { _ in }, onDone: () -> Void = {}
    var onReplace: () -> Void = {}, onReplaceAll: () -> Void = {}
    private let field = SearchField("Find"), new = TextField(placeholder: "Replace with"), status = Label("", font: Font(size: 12), isSecondary: true)
    private let up: ToolbarButton, down: ToolbarButton, one: Button, all: Button, top: Stack, bottom: Stack
    private let matchesCase = Chip("Aa", "Match Case"), words = Chip("Ab|", "Whole Words"), expression = Chip(".*", "Regular Expression")
    var replaces = false { didSet { bottom.isHidden = !replaces; superview?.setNeedsLayout() } }
    private static let row = 40.0

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        up = ToolbarButton(.chevronUp, "Find Previous") {}
        down = ToolbarButton(.chevronDown, "Find Next") {}
        let done = Button("Done") {}
        one = Button("Replace") {}
        all = Button("Replace All") {}
        top = Stack(.horizontal, spacing: 6, insets: Insets(top: 6, left: 10, bottom: 6, right: 10), [field, matchesCase, words, expression, up, down, status, Spacer(), done])
        bottom = Stack(.horizontal, spacing: 6, insets: Insets(top: 0, left: 10, bottom: 12, right: 10), [new, one, all, Spacer()])
        super.init(frame: frame)
        addSubview(top)
        addSubview(bottom)
        bottom.isHidden = true
        new.accessibilityLabel = "Replace with"
        field.onChange = { [unowned self] _ in onChange() }
        field.onEnter = { [unowned self] in onNext(false) }
        field.onLeave = { [unowned self] in onDone() }
        field.onClear = { [unowned self] in onChange() }
        for chip in [matchesCase, words, expression] { chip.onChange = { [unowned self] in onChange() } }
        new.onSubmit = { [unowned self] _ in onReplace(); return true }
        new.onCancel = { [unowned self] in onDone(); return true }
        up.action = { [unowned self] in onNext(true) }
        down.action = { [unowned self] in onNext(false) }
        done.action = { [unowned self] in onDone() }
        one.action = { [unowned self] in onReplace() }
        all.action = { [unowned self] in onReplaceAll() }
        show("", found: 0)
    }
    var pattern: Pattern { Pattern(text: field.text, matchesCase: matchesCase.isOn, wholeWords: words.isOn, isExpression: expression.isOn) }
    var replacement: String { new.text }
    func set(_ text: String) { expression.isOn = false; field.text = text }
    func edit() { field.edit() }
    func show(_ text: String, found: Int) {
        status.text = text
        for control in [up, down, one, all] as [Control] { control.isEnabled = found > 0 }
        top.setNeedsLayout()
    }
    /// From what to find straight to what to put there.
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard replaces, event.key == .tab, event.modifiers.isEmpty, field.isEditing else { return super.keyDown(event) }
        window?.focus(new)
        new.selectAll()
        return true
    }
    var height: Double { replaces ? Self.row * 2 : Self.row }
    override func layout() {
        top.frame = Rect(0, 0, bounds.width, Self.row)
        bottom.frame = Rect(0, Self.row, bounds.width, Self.row)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override func windowActivityChanged() { setNeedsDisplay() }
}

/// A small switch with letters on it.
final class Chip: PressControl {
    var onChange: () -> Void = {}
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
    private let letters: String, name: String
    private var text = CachedText()
    init(_ letters: String, _ name: String) { (self.letters, self.name) = (letters, name); super.init() }
    override func press() { isOn.toggle(); onChange() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(32, 24) }
    override var ringRadius: Double { 6 }
    override func draw(_ canvas: Canvas) {
        let r = Rect(0, (bounds.height - 24) / 2, bounds.width, 24)
        if isOn { canvas.fill(r, radius: 6, theme.accent.opacity(isPressed ? 0.3 : 0.2)) } else if isPressed { canvas.fill(r, radius: 6, theme.text.opacity(0.1)) }
        text.draw(letters, in: r, font: Font(size: 12, weight: 600), color: isOn ? theme.accent : theme.secondaryText, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.checkBox, label: name)
        (out.actions, out.toggle) = ([.press], isOn ? .on : .off)
        return out
    }
}

/// Where one is in the text, and how it is kept.
final class StatusBar: View {
    static let height = 26.0
    let place = Label("", font: Font(size: 11), isSecondary: true)
    let tabs = Choice("Indentation"), ending = Choice("Line Endings"), encoding = Choice("Text Encoding")
    private let row: Stack
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        row = Stack(.horizontal, spacing: 4, insets: Insets(top: 0, left: 12, bottom: 0, right: 6), [place, Spacer(), tabs, ending, encoding])
        super.init(frame: frame)
        addSubview(row)
    }
    override func layout() { row.frame = bounds }
    func show(_ text: String) { if place.text != text { place.text = text; row.setNeedsLayout() } }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator)
    }
    override func windowActivityChanged() { setNeedsDisplay() }

    /// Says what is, and opens a menu to change it.
    final class Choice: PressControl {
        var menu: () -> Menu = { Menu() }
        var text = "" { didSet { if text != oldValue { setNeedsDisplay(); superview?.setNeedsLayout() } } }
        private let name: String
        private var cache = CachedText()
        private var isHovered = false { didSet { setNeedsDisplay() } }
        private static let font = Font(size: 11)
        init(_ name: String) { self.name = name; super.init() }
        override func press() { menu().open(below: self) }
        override func mouseEntered() { isHovered = true }
        override func mouseExited() { isHovered = false }
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size((TextLayout(text, font: Self.font, color: theme.text).width + 14).rounded(.up), 20) }
        override var ringRadius: Double { 4 }
        override func draw(_ canvas: Canvas) {
            if isHovered || isPressed { canvas.fill(bounds, radius: 4, theme.text.opacity(isPressed ? 0.12 : 0.06)) }
            cache.draw(text, in: bounds.insetBy(5, 0), font: Self.font, color: theme.secondaryText, alignment: .center, on: canvas)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: "\(name): \(text)")
            out.actions = [.press]
            return out
        }
    }
}
