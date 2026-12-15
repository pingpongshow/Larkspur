import Foundation

/// The titles of menus in a row. A click opens one, and from then on the mouse
/// or the arrow keys go from one to the next.
@_spi(Shell) public final class MenuBarView: View {
    public struct Entry {
        public var title: String, symbol: Symbol?, isBold: Bool, menu: Menu
        public init(_ title: String, symbol: Symbol? = nil, isBold: Bool = false, menu: Menu) {
            (self.title, self.symbol, self.isBold, self.menu) = (title, symbol, isBold, menu)
        }
    }
    public private(set) var entries: [Entry] = []
    /// Brings a menu up to date before it opens, then calls the closure. That
    /// may happen at once or a little later.
    public var prepare: (_ index: Int, _ ready: @escaping () -> Void) -> Void = { $1() }
    /// The menu of this title has closed.
    public var didClose: (_ index: Int) -> Void = { _ in }
    /// Dimmed on a screen that is not in use.
    public var isDimmed = false { didSet { if isDimmed != oldValue { subviews.forEach { $0.setNeedsDisplay() } } } }

    /// What it writes with, as it lies on the wallpaper; nil for the usual.
    public var ink: Color? { didSet { subviews.forEach { $0.setNeedsDisplay() } } }

    /// The title whose menu is open or about to be.
    private(set) var openIndex: Int? {
        didSet {
            guard openIndex != oldValue else { return }
            for i in [oldValue, openIndex] { if let i, i < titles.count { titles[i].setNeedsDisplay() } }
            host?.base?.accessibilityNeedsUpdate()
        }
    }
    /// The title whose menu can be seen. While the next one gets ready, it is
    /// still the one before.
    private var shownIndex: Int?
    /// Tells an opening that was overtaken by another.
    private var attempt = 0
    private var titles: [TitleView] = []
    private let more = Entry(tr("More"), symbol: .chevronsRight, menu: Menu())
    /// How many titles there is room for; the others are in a menu at the end.
    private var fitting = 0
    private var flashing: Int?

    public override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame) }

    public override var accessibility: Accessibility? { Accessibility(.menuBar) }

    // MARK: Contents

    /// Replaces the menus. One that is open stays open if it still exists.
    public func show(_ new: [Entry]) {
        let sameTitles = new.count == entries.count && zip(new, entries).allSatisfy { $0.title == $1.title && $0.isBold == $1.isBold && $0.symbol == $1.symbol }
        pending = nil
        if sameTitles, let i = shownIndex, i < entries.count {
            let menu = entries[i].menu
            // An item in view must not turn into another one; then it waits.
            if !menu.update(from: new[i].menu) { pending = new }
            entries = new
            entries[i].menu = menu
            MenuSession.current?.itemsChanged()
            return
        }
        if shownIndex != nil { close() }
        entries = new
        guard !sameTitles else { return }
        openIndex = nil
        titles.forEach { $0.removeFromSuperview() }
        titles = (entries + [more]).enumerated().map { TitleView(self, $0.offset, $0.element) }
        titles.forEach(addSubview)
        setNeedsLayout()
    }
    /// What to show once the open menu has closed.
    private var pending: [Entry]?

    public override func layout() {
        let rtl = Theme.isRightToLeft
        let widths = titles.map(\.width)
        guard let moreWidth = widths.last else { return }
        var total = 0.0
        fitting = 0
        for (i, width) in widths.dropLast().enumerated() {
            let rest = widths[(i + 1)...].dropLast().reduce(0, +)
            guard total + width + (rest > 0 ? min(rest, moreWidth) : 0) <= bounds.width else { break }
            total += width
            fitting += 1
        }
        var x = 0.0
        for (i, title) in titles.enumerated() {
            title.isHidden = i == entries.count ? fitting == entries.count : i >= fitting
            guard !title.isHidden else { continue }
            title.frame = Rect(rtl ? bounds.width - x - widths[i] : x, 0, widths[i], bounds.height)
            x += widths[i]
        }
    }

    // MARK: Opening

    /// Opens the menu of a title, or closes it.
    fileprivate func press(_ index: Int) {
        if openIndex == index { return close() }
        open(index)
    }

    private func close() {
        attempt += 1
        openIndex = nil
        if let session = MenuSession.current, session.bar === self { session.close() }
    }

    /// Opens the first menu, for the keyboard.
    public func openFirst() { if !entries.isEmpty { open(0, highlightFirst: true) } }
    public var isOpen: Bool { openIndex != nil }

    /// To the next title that can be seen, going round at the ends.
    func move(_ direction: Int) {
        guard let i = openIndex else { return }
        let shown = titles.indices.filter { !titles[$0].isHidden }
        guard let at = shown.firstIndex(of: i) else { return }
        open(shown[(at + direction + shown.count) % shown.count], highlightFirst: true)
    }

    private func open(_ index: Int, highlightFirst: Bool = false) {
        attempt += 1
        let mine = attempt
        let old = MenuSession.current.flatMap { $0.bar === self ? $0 : nil }
        if old == nil { MenuSession.current?.close() }
        openIndex = index
        prepare(min(index, entries.count - 1)) { [weak self] in
            guard let self, attempt == mine, openIndex == index, let host, index < titles.count else { return }
            let menu: Menu
            if index < entries.count { menu = entries[index].menu } else {
                menu = more.menu
                menu.items = entries[fitting...].map { MenuItem($0.title, submenu: $0.menu) }
            }
            // The old menu goes only now, so that nothing flickers in between.
            attempt += 1
            let shown = attempt
            MenuSession.current?.close()
            openIndex = index
            if let pending { show(pending) }
            menu.refresh()
            guard !menu.items.isEmpty else { openIndex = nil; return }
            let title = titles[index], origin = title.convertToWindow(Point(0, 0))
            let session = MenuSession(menu, host, .hanging(title.bounds.offsetBy(origin.x, origin.y)), minimumWidth: 0, highlight: nil, bar: self) { [weak self] in
                guard let self else { return }
                shownIndex = nil
                didClose(min(index, entries.count - 1))
                guard attempt == shown else { return }
                openIndex = nil
                if let pending { show(pending) }
            }
            shownIndex = index
            if highlightFirst { session.highlightFirst() }
        }
    }

    /// The mouse is over a title. With a menu open, its own opens instead.
    fileprivate func point(_ index: Int) { if let openIndex, openIndex != index { open(index) } }

    /// Lights a title up for a moment, because a shortcut did something in its menu.
    public func flash(_ index: Int) {
        guard openIndex == nil, index < titles.count else { return }
        let shown = index < fitting ? index : entries.count
        if let flashing, flashing != shown, flashing < titles.count { titles[flashing].setNeedsDisplay() }
        flashing = shown
        titles[shown].setNeedsDisplay()
        Application.shared.loop.schedule(after: 0.12) { [weak self] in
            guard let self, flashing == shown else { return }
            flashing = nil
            if shown < titles.count { titles[shown].setNeedsDisplay() }
        }
    }

    // MARK: Titles

    private final class TitleView: View {
        private unowned let bar: MenuBarView
        private let index: Int, entry: Entry
        private var text = CachedText()
        private static let gap = 11.0
        let width: Double

        init(_ bar: MenuBarView, _ index: Int, _ entry: Entry) {
            (self.bar, self.index, self.entry) = (bar, index, entry)
            width = entry.symbol != nil ? 38 : (TextLayout(entry.title, font: Self.font(entry), color: Color(0, 0, 0)).width + 2 * Self.gap).rounded(.up)
            super.init()
        }
        private static func font(_ entry: Entry) -> Font { Font(size: 13, weight: entry.isBold ? 700 : 500) }

        override var acceptsMouse: Bool { true }
        override func mouseDown(_ event: MouseEvent) { bar.press(index) }
        override func mouseMoved(_ event: MouseEvent) { bar.point(index) }
        override func mouseDragged(_ event: MouseEvent) {
            let p = convertToWindow(event.location)
            if let host, let title = host.root.hitTest(p) as? TitleView { bar.point(title.index) }
        }

        override func draw(_ canvas: Canvas) {
            let ink = bar.ink ?? theme.text
            if bar.openIndex == index || bar.flashing == index { canvas.fill(bounds, radius: bounds.height / 2, ink.opacity(0.17)) }
            let color = ink.opacity(bar.isDimmed ? 0.45 : 1)
            if let symbol = entry.symbol { canvas.draw(symbol, in: bounds, size: 17, weight: 1.6, color) }
            else { text.draw(entry.title, in: bounds.insetBy(Self.gap - 1, 0), font: Self.font(entry), color: color, alignment: .center, on: canvas) }
        }

        override var accessibility: Accessibility? {
            var element = Accessibility(.menuItem, label: entry.title)
            (element.actions, element.opensMenu, element.isExpanded) = ([.press], true, bar.openIndex == index)
            return element
        }
        override func accessibilityPress() { bar.press(index) }
    }
}
