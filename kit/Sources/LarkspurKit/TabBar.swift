import Foundation

/// The tabs of a window, below its title bar. They share the width, move out of
/// the way of one that is dragged, and slide together when one is closed.
public final class TabBar: View {
    public struct Tab: Equatable {
        /// Stays the same when the tab moves.
        public var id: ObjectIdentifier
        public var title: String
        /// Something happened in it that has not been seen yet.
        public var hasNews: Bool
        public init(_ id: ObjectIdentifier, _ title: String, hasNews: Bool = false) { self.id = id; self.title = title; self.hasNews = hasNews }
    }
    public static let height = 36.0
    public var onSelect: (Int) -> Void = { _ in }
    public var onClose: (Int) -> Void = { _ in }
    /// The user took a tab to another place; the order is already shown.
    public var onMove: (_ from: Int, _ to: Int) -> Void = { _, _ in }
    public var onNew: () -> Void = {}
    public var menu: (Int) -> Menu? = { _ in nil }

    private var items: [TabItem] = []
    private let add = ToolbarButton(.plus, tr("New Tab")) {}
    public private(set) var selected = 0
    private static let gap = 4.0, side = 8.0

    public override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        clipsToBounds = true
        add.action = { [unowned self] in onNew() }
        addSubview(add)
    }

    public func show(_ tabs: [Tab], selected new: Int) {
        let old = items
        items = tabs.map { tab in
            let item = old.first { $0.tab.id == tab.id } ?? TabItem(tab, self)
            item.tab = tab
            if item.superview == nil { addSubview(item) }
            return item
        }
        for item in old where !items.contains(where: { $0 === item }) { item.removeFromSuperview() }
        selected = new
        for (i, item) in items.enumerated() { item.isSelected = i == new }
        arrange(animated: !old.isEmpty && window != nil)
        host?.base?.accessibilityNeedsUpdate()
        setNeedsDisplay()
    }

    private var step: Double { max(1, (bounds.width - 2 * Self.side - 36 + Self.gap) / Double(max(1, items.count))) }
    /// From the right in right-to-left languages.
    private func place(_ i: Int) -> Double {
        Theme.isRightToLeft ? bounds.width - Self.side - step * Double(i + 1) + Self.gap : Self.side + step * Double(i)
    }
    private func arrange(animated: Bool) {
        guard bounds.width > 0 else { return }
        for (i, item) in items.enumerated() where !item.isDragged { item.move(to: place(i), width: step - Self.gap, animated: animated && !Theme.reducesMotion) }
        add.frame = Rect(Theme.isRightToLeft ? 4 : bounds.width - 36, 4, 32, 28)
    }
    public override func layout() { if lastWidth != bounds.width { lastWidth = bounds.width; arrange(animated: false) } }
    private var lastWidth = 0.0

    fileprivate func index(of item: TabItem) -> Int? { items.firstIndex { $0 === item } }
    /// The others make room as soon as it covers half of one.
    fileprivate func dragged(_ item: TabItem, toX x: Double) {
        guard let from = index(of: item) else { return }
        let limits = [place(0), place(items.count - 1)].sorted()
        let x = min(max(x, limits[0]), limits[1])
        item.move(to: x, width: step - Self.gap, animated: false)
        let to = min(items.count - 1, max(0, Int(((Theme.isRightToLeft ? place(0) - x : x - place(0)) / step).rounded())))
        guard to != from else { return }
        items.insert(items.remove(at: from), at: to)
        selected = to
        arrangeSubviews([add] + items)
        arrange(animated: true)
        onMove(from, to)
    }
    fileprivate func dropped(_ item: TabItem) { arrange(animated: true) }

    public override var acceptsMouse: Bool { true }
    public override func windowActivityChanged() { setNeedsDisplay() }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    public override var accessibility: Accessibility? { Accessibility(.tabList, label: tr("Tabs")) }
}

private final class TabItem: View {
    var tab: TabBar.Tab { didSet { if tab != oldValue { setNeedsDisplay() } } }
    var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    private(set) var isDragged = false
    private unowned let bar: TabBar
    private let close = CloseMark()
    private var x = Spring(0, response: 0.28, damping: 1), width = Spring(0, response: 0.28, damping: 1)
    private var isInside = false { didSet { close.isHidden = !isInside; setNeedsDisplay() } }
    private var title = CachedText()
    private var grip: Double?, start = 0.0

    init(_ tab: TabBar.Tab, _ bar: TabBar) {
        self.tab = tab
        self.bar = bar
        super.init()
        close.isHidden = true
        close.action = { [unowned self] in if let i = bar.index(of: self) { bar.onClose(i) } }
        addSubview(close)
    }

    /// A new one appears in its place.
    func move(to newX: Double, width newWidth: Double, animated: Bool) {
        if animated, frame.width > 0 {
            (x.target, width.target) = (newX, newWidth)
            setNeedsDisplay()
        } else {
            x = Spring(newX, response: 0.28, damping: 1)
            width = Spring(newWidth, response: 0.28, damping: 1)
            place()
        }
    }
    private func place() {
        frame = snapped(Rect(x.value, 4, max(0, width.value), 27))
        close.frame = Rect(Theme.isRightToLeft ? bounds.width - 22 : 5, 5, 17, 17)
    }
    override func animate(by dt: Double) -> Bool {
        guard !x.isSettled || !width.isSettled else { return false }
        x.advance(by: dt); width.advance(by: dt)
        place()
        return !x.isSettled || !width.isSettled
    }

    override var acceptsMouse: Bool { true }
    override func mouseInside(_ isInside: Bool) { self.isInside = isInside }
    override func mouseDown(_ event: MouseEvent) {
        grip = event.location.x
        start = x.value
        if let i = bar.index(of: self), !isSelected { bar.onSelect(i) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let grip else { return }
        let to = frame.x + event.location.x - grip
        if !isDragged, abs(to - start) > 4 { isDragged = true; bar.arrangeSubviews(bar.subviews.filter { $0 !== self } + [self]) }
        if isDragged { bar.dragged(self, toX: to) }
    }
    override func mouseUp(_ event: MouseEvent) {
        grip = nil
        guard isDragged else { return }
        isDragged = false
        bar.dropped(self)
    }
    override func menu(for event: MouseEvent) -> Menu? { bar.index(of: self).flatMap { bar.menu($0) } }

    override var accessibility: Accessibility? {
        var element = Accessibility(.tab, label: tab.title)
        element.isSelected = isSelected
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { if let i = bar.index(of: self) { bar.onSelect(i) } }

    override func draw(_ canvas: Canvas) {
        let isActive = window?.isActive == true
        if isSelected {
            canvas.fill(bounds, radius: 7, theme.text.opacity(Theme.appearance == .dark ? 0.16 : 0.1))
        } else if isInside { canvas.fill(bounds, radius: 7, theme.text.opacity(0.045)) }
        let color = isSelected && isActive ? theme.text : theme.secondaryText
        title.draw(tab.title, in: bounds.insetBy(26, 0), font: Font(size: 12, weight: isSelected ? 600 : 500), color: color, alignment: .center, on: canvas)
        if tab.hasNews, !isSelected { canvas.fill(Rect(Theme.isRightToLeft ? 9 : bounds.width - 15, bounds.height / 2 - 3, 6, 6), radius: 3, theme.accent) }
    }
}

private final class CloseMark: PressControl {
    var action: () -> Void = {}
    private var isHovered = false { didSet { setNeedsDisplay() } }
    override func press() { action() }
    override var acceptsFocus: Bool { false }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: tr("Close Tab"))
        element.actions = [.press]
        return element
    }
    override func draw(_ canvas: Canvas) {
        if isHovered { canvas.fill(bounds, radius: 5, theme.text.opacity(isPressed ? 0.2 : 0.12)) }
        canvas.draw(.cross, in: bounds, size: 13, weight: 1.7, theme.secondaryText)
    }
}
