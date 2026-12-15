import Foundation

/// Small buttons with symbols in one frame, as below a list: to add, to remove,
/// and for what else can be done.
public final class ButtonGroup: View {
    public final class Item {
        public let symbol: Symbol, label: String
        public var isEnabled = true { didSet { if isEnabled != oldValue { button?.isEnabled = isEnabled } } }
        let action: () -> Void, menu: (() -> Menu)?
        fileprivate weak var button: Part?
        public init(_ symbol: Symbol, _ label: String, action: @escaping () -> Void) { (self.symbol, self.label, self.action, menu) = (symbol, label, action, nil) }
        /// Opens a menu, which an arrow tells.
        public init(_ symbol: Symbol, _ label: String, menu: @escaping () -> Menu) { (self.symbol, self.label, action, self.menu) = (symbol, label, {}, menu) }
    }
    private let parts: [Part]

    public init(_ items: [Item]) {
        parts = items.map(Part.init)
        super.init()
        for part in parts { addSubview(part) }
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(parts.reduce(0) { $0 + $1.width }, 24) }
    public override func layout() {
        var x = 0.0
        for part in parts {
            part.frame = Rect(Theme.isRightToLeft ? bounds.width - x - part.width : x, 0, part.width, bounds.height)
            x += part.width
        }
    }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 7, theme.controlBackground)
        canvas.stroke(bounds, radius: 7, width: 1, theme.fieldBorder)
        var x = 0.0
        for part in parts.dropLast() {
            x += part.width
            canvas.fill(Rect((Theme.isRightToLeft ? bounds.width - x : x) - 0.5, 5, 1, bounds.height - 10), theme.separator)
        }
    }

    fileprivate final class Part: PressControl {
        private let item: Item
        private var isOpen = false { didSet { setNeedsDisplay() } }
        var width: Double { item.menu == nil ? 25 : 38 }
        init(_ item: Item) {
            self.item = item
            super.init()
            item.button = self
            isEnabled = item.isEnabled
        }
        override func press() { if item.menu == nil { item.action() } else { open() } }
        private func open() {
            guard isEnabled, let menu = item.menu?() else { return }
            isOpen = true
            menu.open(below: self) { [weak self] in self?.isOpen = false }
        }
        override func mouseDown(_ event: MouseEvent) { if item.menu == nil { super.mouseDown(event) } else { open() } }
        override func draw(_ canvas: Canvas) {
            if isPressed || isOpen { canvas.fill(bounds.insetBy(2), radius: 5, theme.text.opacity(0.12)) }
            let color = isEnabled ? theme.text : theme.disabledText, hasMenu = item.menu != nil, rtl = Theme.isRightToLeft
            canvas.draw(item.symbol, in: hasMenu ? Rect(rtl ? bounds.width - 23 : 5, 0, 18, bounds.height) : bounds, size: hasMenu ? 16 : 15, color)
            if hasMenu { canvas.draw(.chevronDown, in: Rect(rtl ? 4 : bounds.width - 15, 0, 11, bounds.height), size: 10, weight: 2.2, color) }
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: item.label)
            out.isEnabled = isEnabled
            out.actions = [.press]
            if item.menu != nil { (out.opensMenu, out.isExpanded) = (true, isOpen) }
            return out
        }
    }
}

/// The round one with a question mark.
public final class HelpButton: PressControl {
    private let action: () -> Void
    private var cache = CachedText()
    public init(action: @escaping () -> Void) { self.action = action; super.init() }
    public override func press() { action() }
    public override var ringRadius: Double { bounds.height / 2 }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(24, 24) }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: bounds.height / 2, pressed(theme.controlBackground))
        canvas.stroke(bounds, radius: bounds.height / 2, width: 1, theme.fieldBorder)
        cache.draw("?", in: bounds, font: Font(size: 14, weight: 500), color: theme.text, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    public override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: tr("Help"))
        out.actions = [.press]
        return out
    }
}

/// A small button at the end of a text field that opens a menu, such as what
/// was typed before.
public final class FieldMenuButton: PressControl {
    private let label: String, menu: () -> Menu
    private var isOpen = false { didSet { setNeedsDisplay() } }
    public init(_ label: String, menu: @escaping () -> Menu) { (self.label, self.menu) = (label, menu); super.init() }
    public override var ringRadius: Double { 5 }
    private func open() {
        isOpen = true
        // It belongs to the field, and is as wide as that.
        menu().open(below: superview ?? self) { [weak self] in self?.isOpen = false }
    }
    public override func press() { open() }
    public override func mouseDown(_ event: MouseEvent) { open() }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 5, theme.text.opacity(isOpen ? 0.2 : 0.1))
        canvas.draw(.chevronDown, in: bounds, size: 11, weight: 2.4, theme.text)
        drawFocusRing(canvas)
    }
    public override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: label)
        out.actions = [.press]
        (out.opensMenu, out.isExpanded) = (true, isOpen)
        return out
    }
}

/// A round button with three dots, for what else can be done.
public final class MoreButton: PressControl {
    private let menuOf: () -> Menu
    public init(_ label: String, _ menu: @escaping () -> Menu) { menuOf = menu; super.init(); accessibilityLabel = label }
    public override func press() { menuOf().open(below: self) }
    public override var ringRadius: Double { 12 }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(24, 24) }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(isPressed ? 0.16 : 0.07))
        canvas.draw(.more, in: bounds, size: 15, weight: 1.6, theme.secondaryText)
        drawFocusRing(canvas)
    }
    public override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: accessibilityLabel)
        (out.actions, out.opensMenu) = ([.press], true)
        return out
    }
}
