import Foundation

// What settings are made of: cards with rows, below each other.

/// The title of a card.
public final class Heading: View {
    private let label: Label
    public var text: String { get { label.text } set { label.text = newValue } }
    public init(_ text: String) {
        label = Label(text, font: Font(size: 13, weight: 600))
        label.isHeading = true
        super.init()
        addSubview(label)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { label.naturalSize(forWidth: width.map { $0 - 24 }) }
    public override func layout() { label.frame = bounds.insetBy(12, 0) }
}

/// An explanation below a card.
public final class Note: View {
    private let label: Label
    public var text: String { get { label.text } set { label.text = newValue } }
    public init(_ text: String) {
        label = Label(text, font: Font(size: 11.5), isSecondary: true, maxLines: 0)
        super.init()
        addSubview(label)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { label.naturalSize(forWidth: width.map { $0 - 24 }) }
    public override func layout() { label.frame = bounds.insetBy(12, 0) }
}

/// Rows on a common background, with lines in between.
public final class Card: View {
    public private(set) var rows: [View]
    public init(_ rows: [View]) {
        self.rows = rows
        super.init()
        rows.forEach(addSubview)
    }
    /// Keeps the rows that stay, and with them the keyboard.
    public func show(_ new: [View]) {
        guard !new.elementsEqual(rows, by: ===) else { return }
        for row in rows where !new.contains(where: { $0 === row }) { row.removeFromSuperview() }
        for row in new where row.superview == nil { addSubview(row) }
        rows = new
        arrangeSubviews(new)
        setNeedsLayout()
        setNeedsDisplay()
    }
    private var shown: [View] { rows.filter { !$0.isHidden } }
    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(width ?? 400, shown.reduce(0) { $0 + $1.naturalSize(forWidth: width).height.rounded(.up) })
    }
    public override func layout() {
        var y = 0.0
        for row in shown {
            let height = row.naturalSize(forWidth: bounds.width).height.rounded(.up)
            row.frame = Rect(0, y, bounds.width, height)
            y += height
        }
    }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 10, theme.text.opacity(0.04))
        canvas.stroke(bounds, radius: 10, width: 1, theme.text.opacity(0.07))
        for row in shown.dropFirst() { canvas.fill(Rect(12, row.frame.y, bounds.width - 24, 1), theme.text.opacity(0.08)) }
    }
}

/// What can be chosen at the start, and how at the end.
public final class Row: View {
    public let label: Label, note: Label, controls: [View], icon: View?
    /// The last control takes up this share of the row, as sliders do.
    private let share: Double?
    private static let side = 12.0, gap = 14.0

    public convenience init(_ title: String, note: String = "", icon: View? = nil, share: Double? = nil, _ controls: View...) { self.init(title, note: note, icon: icon, share: share, controls) }
    public init(_ title: String, note: String = "", icon: View? = nil, share: Double? = nil, _ controls: [View]) {
        label = Label(title, font: Font(size: 13), maxLines: 2)
        self.note = Label(note, font: Font(size: 11.5), isSecondary: true, maxLines: 0)
        (self.icon, self.share, self.controls) = (icon, share, controls)
        super.init()
        if let icon { icon.isAccessibilityHidden = true; addSubview(icon) }
        addSubview(label)
        addSubview(self.note)
        self.note.isHidden = note.isEmpty
        for control in controls {
            (control as? PopUpButton)?.isBorderless = true
            if let inner = (control as? EndedSlider)?.slider { inner.accessibilityLabel = title } else if control.accessibilityLabel == nil, !(control is Label), !(control is Button) { control.accessibilityLabel = title }
            addSubview(control)
        }
    }
    public var title: String { get { label.text } set { label.text = newValue } }
    public func setNote(_ text: String) {
        guard note.text != text else { return }
        (note.text, note.isHidden) = (text, text.isEmpty)
        setNeedsLayout()
    }
    private var start: Double { Self.side + (icon == nil ? 0 : 36) }
    private func sizes(_ width: Double) -> (controls: [Size], text: Double) {
        let shown = controls.filter { !$0.isHidden }
        let sizes = shown.map { view -> Size in
            if let share, view === shown.last { return view.naturalSize(forWidth: (width * share).rounded()) }
            let most = width * 0.62, natural = view.naturalSize()
            return natural.width > most ? view.naturalSize(forWidth: most) : natural
        }
        let used = sizes.reduce(0) { $0 + $1.width + 8 } - (sizes.isEmpty ? 0 : 8)
        return (sizes, width - start - Self.side - used - (sizes.isEmpty ? 0 : Self.gap))
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let width = width ?? 500, (controls, text) = sizes(width)
        let words = label.naturalSize(forWidth: text).height + (note.isHidden ? 0 : note.naturalSize(forWidth: text).height + 2)
        return Size(width, max(words + 20, (controls.map(\.height).max() ?? 0) + 12, 42))
    }
    public override func layout() {
        let rtl = Theme.isRightToLeft, (sizes, width) = sizes(bounds.width)
        func place(_ view: View, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { view.frame = Rect(rtl ? bounds.width - x - w : x, y.rounded(), w, h) }
        let high = label.naturalSize(forWidth: width).height, low = note.isHidden ? 0 : note.naturalSize(forWidth: width).height + 2
        let y = (bounds.height - high - low) / 2
        place(label, start, y, width, high)
        if let icon { place(icon, Self.side, (bounds.height - 26) / 2, 26, 26) }
        if !note.isHidden { place(note, start, y + high + 2, width, low - 2) }
        var x = bounds.width - Self.side
        for (control, size) in zip(controls.filter { !$0.isHidden }, sizes).reversed() {
            place(control, x - size.width, (bounds.height - size.height) / 2, size.width, size.height)
            x -= size.width + 8
        }
    }
}

/// A row whose whole width can be pressed, with an arrow at its end.
public final class LinkRow: PressControl {
    private let row: Row, action: () -> Void
    public var value: String { get { text.text } set { if text.text != newValue { text.text = newValue; row.setNeedsLayout() } } }
    private let text: Label
    public init(_ title: String, value: String = "", _ action: @escaping () -> Void) {
        text = Label(value, font: Font(size: 13), isSecondary: true)
        row = Row(title, text, Arrow())
        self.action = action
        super.init()
        addSubview(row)
        row.isAccessibilityHidden = true
    }
    private final class Arrow: View {
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(12, 16) }
        override func draw(_ canvas: Canvas) { canvas.draw(.forward, in: bounds, size: 13, weight: 1.6, theme.secondaryText) }
    }
    public override func press() { action() }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { row.naturalSize(forWidth: width) }
    public override func layout() { row.frame = bounds }
    public override var ringRect: Rect { bounds.insetBy(2) }
    public override func draw(_ canvas: Canvas) {
        if isPressed { canvas.fill(bounds.insetBy(3), radius: 7, theme.text.opacity(0.07)) }
        drawFocusRing(canvas)
    }
    public override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: row.title)
        out.description = value.isEmpty ? nil : value
        out.actions = [.press]
        return out
    }
}

/// Anything else on a card, with some room around it.
public final class Inset: View {
    private let inner: View, insets: Insets
    public init(_ inner: View, _ insets: Insets = Insets(12)) { (self.inner, self.insets) = (inner, insets); super.init(); addSubview(inner) }
    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        let size = inner.naturalSize(forWidth: width.map { $0 - insets.left - insets.right })
        return Size(width ?? size.width + insets.left + insets.right, size.height + insets.top + insets.bottom)
    }
    public override func layout() { inner.frame = Rect(insets.left, insets.top, bounds.width - insets.left - insets.right, bounds.height - insets.top - insets.bottom) }
}

/// A slider between two words.
public func ends(_ slider: Slider, _ low: String, _ high: String) -> EndedSlider { EndedSlider(slider, low, high) }
public final class EndedSlider: View {
    public let slider: Slider
    private let low: Label, high: Label
    public init(_ slider: Slider, _ low: String, _ high: String) {
        (self.slider, self.low, self.high) = (slider, Label(low, font: Font(size: 11), isSecondary: true), Label(high, font: Font(size: 11), isSecondary: true))
        super.init()
        for view in [self.low, slider, self.high] as [View] { addSubview(view) }
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 260, 22) }
    public override func layout() {
        let rtl = Theme.isRightToLeft, a = low.naturalSize(), b = high.naturalSize()
        low.frame = Rect(rtl ? bounds.width - a.width : 0, (22 - a.height) / 2, a.width, a.height)
        high.frame = Rect(rtl ? 0 : bounds.width - b.width, (22 - b.height) / 2, b.width, b.height)
        slider.frame = Rect((rtl ? b.width : a.width) + 8, 0, bounds.width - a.width - b.width - 16, 22)
    }
}

// What is known about something: facts below each other, with lines in between.

/// A line between two groups.
public final class Rule: View {
    public init() { super.init() }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 100, 7) }
    public override func draw(_ canvas: Canvas) { canvas.fill(Rect(0, 3, bounds.width, 1), theme.separator) }
}
/// A small word, and what it is here.
public final class Fact: View {
    private let name: Label, value: Label, column: Double
    public init(_ name: String, _ value: String, column: Double = 62) {
        self.name = Label(tr("\(name):", context: "label"), font: Font(size: 11), isSecondary: true, alignment: .trailing)
        self.value = Label(value, font: Font(size: 11), maxLines: 3)
        self.column = column
        super.init()
        addSubview(self.name)
        addSubview(self.value)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, value.naturalSize(forWidth: (width ?? 200) - column - 6).height) }
    public override func layout() {
        let rtl = Theme.isRightToLeft, right = bounds.width - column - 6
        name.frame = Rect(rtl ? right + 6 : 0, 0, column, 15)
        value.frame = Rect(rtl ? 0 : column + 6, 0, right, bounds.height)
    }
}
