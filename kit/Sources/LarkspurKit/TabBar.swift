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
        /// Before the title, such as the small picture of a site.
        public var icon: Icon?
        /// Small, with its icon only, before the others.
        public var isPinned = false
        public var sound = Sound.none
        public init(_ id: ObjectIdentifier, _ title: String, hasNews: Bool = false, icon: Icon? = nil, isPinned: Bool = false, sound: Sound = .none) {
            (self.id, self.title, self.hasNews, self.icon, self.isPinned, self.sound) = (id, title, hasNews, icon, isPinned, sound)
        }
    }
    /// A drawing; `key` changes when it does.
    public struct Icon: Equatable {
        public var key: String
        public var draw: (Canvas, Rect) -> Void
        public init(_ key: String, draw: @escaping (Canvas, Rect) -> Void) { (self.key, self.draw) = (key, draw) }
        public static func == (a: Icon, b: Icon) -> Bool { a.key == b.key }
    }
    /// Whether a tab plays something, which a click on its speaker turns off or on.
    public enum Sound: Equatable { case none, playing, muted }
    public static let height = 36.0
    /// The speaker of a tab was pressed.
    public var onSound: (Int) -> Void = { _ in }
    /// The color of what is shown, such as a page's own, behind the tabs.
    public var tint: Color? { didSet { if tint != oldValue { setNeedsDisplay(); for item in items { item.setNeedsDisplay() } } } }
    /// Light text and marks on a dark tint.
    fileprivate var isOnDark: Bool {
        guard let tint else { return Theme.appearance == .dark }
        return 0.2126 * tint.r + 0.7152 * tint.g + 0.0722 * tint.b < 0.55
    }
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
        // In the order they are shown, for those who listen rather than look.
        if !items.contains(where: \.isDragged) { arrangeSubviews([add] + items) }
        selected = new
        for (i, item) in items.enumerated() { item.isSelected = i == new }
        arrange(animated: !old.isEmpty && window != nil)
        host?.base?.accessibilityNeedsUpdate()
        setNeedsDisplay()
    }

    private static let pinned = 42.0
    private var pinnedCount: Int { items.prefix { $0.tab.isPinned }.count }
    private var step: Double { max(1, (bounds.width - 2 * Self.side - 36 + Self.gap - Double(pinnedCount) * (Self.pinned + Self.gap)) / Double(max(1, items.count - pinnedCount))) }
    private func width(_ i: Int) -> Double { i < pinnedCount ? Self.pinned : step - Self.gap }
    /// From the right in right-to-left languages.
    private func place(_ i: Int) -> Double {
        let pins = Double(min(i, pinnedCount)) * (Self.pinned + Self.gap), x = Self.side + pins + step * Double(max(0, i - pinnedCount))
        return Theme.isRightToLeft ? bounds.width - x - width(i) : x
    }
    private func arrange(animated: Bool) {
        guard bounds.width > 0 else { return }
        for (i, item) in items.enumerated() where !item.isDragged { item.move(to: place(i), width: width(i), animated: animated && !Theme.reducesMotion) }
        add.frame = Rect(Theme.isRightToLeft ? 4 : bounds.width - 36, 4, 32, 28)
    }
    public override func layout() { if lastWidth != bounds.width { lastWidth = bounds.width; arrange(animated: false) } }
    private var lastWidth = 0.0

    fileprivate func index(of item: TabItem) -> Int? { items.firstIndex { $0 === item } }
    /// The others make room as soon as it covers half of one.
    /// Pinned ones stay among themselves, and so do the others.
    fileprivate func dragged(_ item: TabItem, toX x: Double) {
        guard let from = index(of: item) else { return }
        let range = item.tab.isPinned ? 0..<pinnedCount : pinnedCount..<items.count
        guard !range.isEmpty else { return }
        let limits = [place(range.lowerBound), place(range.upperBound - 1)].sorted()
        let x = min(max(x, limits[0]), limits[1])
        item.move(to: x, width: width(from), animated: false)
        let middle = x + width(from) / 2
        let to = range.min { abs(place($0) + width($0) / 2 - middle) < abs(place($1) + width($1) / 2 - middle) } ?? from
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
        canvas.fill(bounds, tint ?? theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), tint == nil ? theme.separator : Color(0, 0, 0, 0.12))
    }
    public override var accessibility: Accessibility? { Accessibility(.tabList, label: tr("Tabs")) }
}

private final class TabItem: View {
    var tab: TabBar.Tab { didSet { if tab != oldValue { updateMarks(); setNeedsDisplay(); setNeedsLayout() } } }
    var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    private(set) var isDragged = false
    private unowned let bar: TabBar
    private let close = CloseMark(), speaker = SpeakerMark()
    private var x = Spring(0, response: 0.28, damping: 1), width = Spring(0, response: 0.28, damping: 1)
    private var isInside = false { didSet { updateMarks(); setNeedsDisplay() } }
    private var title = CachedText()
    private var grip: Double?, start = 0.0

    init(_ tab: TabBar.Tab, _ bar: TabBar) {
        self.tab = tab
        self.bar = bar
        super.init()
        close.isHidden = true
        close.action = { [unowned self] in if let i = bar.index(of: self) { bar.onClose(i) } }
        speaker.action = { [unowned self] in if let i = bar.index(of: self) { bar.onSound(i) } }
        addSubview(close)
        addSubview(speaker)
        updateMarks()
    }
    private func updateMarks() {
        close.isHidden = !isInside || tab.isPinned
        speaker.isHidden = tab.sound == .none || tab.isPinned
        speaker.isMuted = tab.sound == .muted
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
        layout()
    }
    override func layout() {
        close.frame = Rect(Theme.isRightToLeft ? bounds.width - 22 : 5, 5, 17, 17)
        speaker.frame = Rect(Theme.isRightToLeft ? 5 : bounds.width - 24, 4, 19, 19)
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
        if tab.isPinned { element.description = tr("Pinned") }
        element.actions = [.press]
        return element
    }
    override func accessibilityPress() { if let i = bar.index(of: self) { bar.onSelect(i) } }

    /// Each a rounded shape of its own; the chosen one stands out, lighter, with a shadow.
    override func draw(_ canvas: Canvas) {
        let isActive = window?.isActive == true, dark = bar.isOnDark, ink = dark ? Color(1, 1, 1) : Color(0, 0, 0), radius = 9.0
        if isSelected {
            canvas.shadow(bounds.offsetBy(0, 0.5), radius: radius, blur: 2.5, Color(0, 0, 0, dark ? 0.35 : 0.14))
            canvas.fill(bounds, radius: radius, bar.tint == nil ? (dark ? Color(1, 1, 1, 0.16) : theme.controlBackground) : (dark ? Color(1, 1, 1, 0.2) : Color(1, 1, 1, 0.6)))
        } else {
            canvas.fill(bounds, radius: radius, ink.opacity(isInside ? 0.09 : 0.045))
        }
        let color = bar.tint == nil ? (isSelected && isActive ? theme.text : theme.secondaryText) : ink.opacity(isSelected && isActive ? 0.9 : 0.62)
        let side = 16.0
        if tab.isPinned {
            if let icon = tab.icon { icon.draw(canvas, Rect((bounds.width - side) / 2, (bounds.height - side) / 2, side, side)) }
            else { title.draw(String(tab.title.prefix(1)).uppercased(), in: bounds, font: Font(size: 12, weight: 600), color: color, alignment: .center, on: canvas) }
        } else {
            // The icon goes with the title, in the middle while there is room.
            let room = bounds.insetBy(26, 0), font = Font(size: 12, weight: isSelected ? 600 : 500)
            if let icon = tab.icon, room.width > side + 30 {
                let words = min(TextLayout(control: tab.title, font: font, color: color).width, room.width - side - 6), whole = side + 6 + words
                let start = room.x + (room.width - whole) / 2, rtl = Theme.isRightToLeft
                icon.draw(canvas, Rect(rtl ? start + whole - side : start, (bounds.height - side) / 2, side, side))
                title.draw(tab.title, in: Rect(rtl ? start : start + side + 6, 0, words, bounds.height), font: font, color: color, alignment: rtl ? .trailing : .leading, on: canvas)
            } else {
                title.draw(tab.title, in: room, font: font, color: color, alignment: .center, on: canvas)
            }
        }
        if tab.hasNews, !isSelected, tab.sound == .none { canvas.fill(Rect(Theme.isRightToLeft ? 9 : bounds.width - 15, bounds.height / 2 - 3, 6, 6), radius: 3, theme.accent) }
        if tab.isPinned, tab.sound != .none { canvas.fill(Rect(bounds.width - 9, 4, 5, 5), radius: 2.5, theme.accent) }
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

/// Turns the sound of a tab off and on again.
private final class SpeakerMark: PressControl {
    var action: () -> Void = {}
    var isMuted = false { didSet { if isMuted != oldValue { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } } }
    private var isHovered = false { didSet { setNeedsDisplay() } }
    override func press() { action() }
    override var acceptsFocus: Bool { false }
    override func mouseEntered() { isHovered = true }
    override func mouseExited() { isHovered = false }
    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: isMuted ? tr("Turn Sound On") : tr("Turn Sound Off"))
        element.actions = [.press]
        return element
    }
    override func draw(_ canvas: Canvas) {
        if isHovered { canvas.fill(bounds, radius: 5, theme.text.opacity(isPressed ? 0.2 : 0.12)) }
        canvas.draw(isMuted ? .speakerMuted : .speaker, in: bounds, size: 13, isMuted ? theme.secondaryText : theme.accent)
    }
}
