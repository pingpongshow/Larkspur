import Foundation

/// What a window can show, in groups beside its content: pages, places,
/// devices. The arrow keys move on at once.
public final class SourceList<ID: Hashable>: View {
    public struct Entry: Equatable {
        public var id: ID, title: String, symbol: Symbol?
        /// Small words at the end, such as how many there are.
        public var note: String
        /// Belongs to the one above it.
        public var level: Int
        /// Whether what belongs to it shows, for one that holds others, such as a folder; nil for others.
        public var isExpanded: Bool?
        public init(_ id: ID, _ title: String, _ symbol: Symbol? = nil, note: String = "", level: Int = 0, isExpanded: Bool? = nil) {
            (self.id, self.title, self.symbol, self.note, self.level, self.isExpanded) = (id, title, symbol, note, level, isExpanded)
        }
        public static func == (a: Entry, b: Entry) -> Bool { a.id == b.id && a.title == b.title && a.note == b.note && a.level == b.level && a.isExpanded == b.isExpanded }
    }
    public typealias Group = (title: String, entries: [Entry])
    /// Groups without entries are left out.
    public var groups: [Group] = [] {
        didSet {
            guard groups.count != oldValue.count || zip(groups, oldValue).contains(where: { $0.title != $1.title || $0.entries != $1.entries }) else { return }
            build()
        }
    }
    public var selected: ID? { didSet { if selected != oldValue { rows.forEach { $0.update() }; reveal() } } }
    public var onSelect: (ID) -> Void = { _ in }
    public var menuOf: (ID) -> Menu? = { _ in nil }
    /// Whether files can be dropped on one, and what is done with them.
    public var takesFiles: (ID) -> Bool = { _ in false }
    public var onFiles: (ID, [String]) -> Void = { _, _ in }
    /// One that holds others was opened or closed.
    public var onExpand: (ID, Bool) -> Void = { _, _ in }
    private var rows: [SourceRow<ID>] = []
    private let stack = Stack(.vertical, spacing: 1, insets: Insets(top: 4, left: 10, bottom: 12, right: 10), alignment: .fill)
    private let scroller: ScrollView

    public init(_ groups: [Group] = [], selected: ID? = nil) {
        scroller = ScrollView(stack)
        super.init()
        addSubview(scroller)
        (self.groups, self.selected) = (groups, selected)
        build()
    }
    private func build() {
        let hadFocus = rows.contains(where: \.isFocused)
        var old = Dictionary(rows.map { ($0.entry.id, $0) }, uniquingKeysWith: { a, _ in a })
        stack.subviews.forEach { $0.removeFromSuperview() }
        rows = []
        for group in groups where !group.entries.isEmpty {
            if !group.title.isEmpty { stack.addSubview(SourceTitle(group.title)) }
            for entry in group.entries {
                let row = old.removeValue(forKey: entry.id) ?? SourceRow(entry)
                (row.entry, row.list) = (entry, self)
                rows.append(row)
                stack.addSubview(row)
            }
        }
        if hadFocus { focus() }
        stack.setNeedsLayout()
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    /// The keyboard goes to the one that is selected.
    public func focus() { if let row = rows.first(where: { $0.entry.id == selected }) ?? rows.first { base?.focus(row) } }
    private func reveal() { if let row = rows.first(where: { $0.entry.id == selected }), bounds.height > 0 { scroller.scrollToVisible(row.frame) } }
    fileprivate func pick(_ id: ID) {
        guard id != selected else { return }
        selected = id
        onSelect(id)
    }
    fileprivate func step(_ by: Int) {
        guard let i = rows.firstIndex(where: { $0.entry.id == selected }), rows.indices.contains(i + by) else { return }
        pick(rows[i + by].entry.id)
        focus()
    }
    public override func layout() { scroller.frame = bounds }
    public override var accessibility: Accessibility? { accessibilityLabel.map { Accessibility(.group, label: $0) } }
}

private final class SourceTitle: View {
    private var text = CachedText()
    private let title: String
    init(_ title: String) { self.title = title; super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 30) }
    override func draw(_ canvas: Canvas) { text.draw(title, in: Rect(8, 10, bounds.width - 16, 16), font: Font(size: 11, weight: 600), color: theme.secondaryText, on: canvas) }
    override var accessibility: Accessibility? { Accessibility(.heading, label: title) }
}

private final class SourceRow<ID: Hashable>: PressControl {
    var entry: SourceList<ID>.Entry { didSet { if entry != oldValue { update() } } }
    weak var list: SourceList<ID>?
    private var texts = [CachedText(), CachedText()]
    init(_ entry: SourceList<ID>.Entry) { self.entry = entry; super.init() }
    private var isChosen: Bool { list?.selected == entry.id }
    func update() { setNeedsDisplay(); accessibilityChanged() }
    override func press() { list?.pick(entry.id) }
    /// Where the arrow of one that opens is.
    private var arrow: Rect { Rect(Theme.isRightToLeft ? 2 : bounds.width - 22, 0, 20, bounds.height) }
    private func expand(_ on: Bool) { if let now = entry.isExpanded, now != on { list?.onExpand(entry.id, on) } }
    // It answers at once, as lists do.
    override func mouseDown(_ event: MouseEvent) {
        if let open = entry.isExpanded, arrow.contains(event.location) || event.clickCount == 2 { expand(!open); if event.clickCount == 2 { return } }
        base?.focus(self)
        press()
    }
    override func mouseUp(_ event: MouseEvent) {}
    override func menu(for event: MouseEvent) -> Menu? { list?.menuOf(entry.id) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return super.keyDown(event) }
        switch event.key {
        case .up: list?.step(-1)
        case .down: list?.step(1)
        case .right where entry.isExpanded != nil: expand(!Theme.isRightToLeft)
        case .left where entry.isExpanded != nil: expand(Theme.isRightToLeft)
        default: return super.keyDown(event)
        }
        return true
    }
    override func focusChanged() { super.focusChanged(); setNeedsDisplay() }
    private var isTarget = false { didSet { if isTarget != oldValue { setNeedsDisplay() } } }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { isTarget = drop.hasFiles && list?.takesFiles(entry.id) == true; return isTarget ? .copy : .none }
    override func dropExited() { isTarget = false }
    override func dropped(_ files: [String], _ drop: Drop) { list?.onFiles(entry.id, files) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 28) }
    override func draw(_ canvas: Canvas) {
        let isOn = isChosen && isFocused && base?.isActive == true, rtl = Theme.isRightToLeft, w = bounds.width
        if isChosen { canvas.fill(bounds, radius: 6, isOn ? theme.accent : theme.inactiveSelection) }
        if isTarget { canvas.stroke(bounds.insetBy(1), radius: 5, width: 2, theme.accent) }
        let color = isOn ? theme.onAccent : theme.text
        var x = 8 + Double(entry.level) * 14
        if let symbol = entry.symbol {
            canvas.draw(symbol, in: Rect(rtl ? w - x - 20 : x, 0, 20, bounds.height), size: 17, weight: 1.5, isOn ? color : theme.accent)
            x += 26
        }
        if let open = entry.isExpanded {
            let r = arrow
            canvas.draw(open ? .chevronDown : Theme.isRightToLeft ? .chevronLeft : .chevronRight, in: Rect(r.x + 4, (r.height - 12) / 2, 12, 12), size: 11, weight: 1.8, isOn ? color : theme.secondaryText)
        }
        let room = entry.isExpanded != nil ? 18.0 : 0
        let note = entry.note.isEmpty ? 0 : TextLayout(entry.note, font: Font(size: 11), color: color).width.rounded(.up) + 2
        texts[0].draw(entry.title, in: Rect(rtl ? 8 + note + room : x, 0, w - x - 8 - note - room, bounds.height), font: Font(size: 13), color: color, on: canvas)
        if note > 0 { texts[1].draw(entry.note, in: Rect(rtl ? 8 + room : w - 8 - note - room, 0, note, bounds.height), font: Font(size: 11), color: isOn ? color : theme.secondaryText, on: canvas) }
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: entry.title)
        (out.description, out.actions, out.isSelected, out.isExpanded) = (entry.note, [.press], isChosen, entry.isExpanded)
        return out
    }
}
