import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The tabs of a window as a list in its sidebar, the pinned ones as icons above it.
final class SideTabs: View {
    unowned var owner: BrowserWindow!
    private let scroller: ScrollView, page = Page()
    static let rowHeight = 32.0, pinSize = 40.0

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(page)
        super.init(frame: frame)
        page.side = self
        addSubview(scroller)
    }
    /// What it takes, at most `limit`.
    func height(_ width: Double, limit: Double) -> Double { min(limit, page.naturalSize(forWidth: width).height) }
    override func layout() { scroller.frame = bounds }
    func refresh() { page.rebuild(); scroller.setNeedsLayout(); setNeedsLayout() }
    override func draw(_ canvas: Canvas) { canvas.fill(Rect(12, bounds.height - 1, bounds.width - 24, 1), theme.separator) }

    private final class Page: View {
        weak var side: SideTabs?
        private var pins: [Item] = [], rows: [Item] = [], add: Item?
        private var owner: BrowserWindow? { side?.owner }
        private var columns: Int { max(1, Int((bounds.width - 16 + 6) / (SideTabs.pinSize + 6))) }
        override func naturalSize(forWidth width: Double?) -> Size {
            let w = width ?? 240, n = max(1, Int((w - 16 + 6) / (SideTabs.pinSize + 6))), count = owner?.tabs.filter(\.isPinned).count ?? 0
            let pinsHeight = count == 0 ? 0 : Double((count + n - 1) / n) * (SideTabs.pinSize + 6) + 4
            return Size(w, 6 + pinsHeight + Double((owner?.tabs.count ?? 0) - count + 1) * SideTabs.rowHeight + 8)
        }
        func rebuild() {
            guard let owner else { return }
            for v in subviews { v.removeFromSuperview() }
            (pins, rows) = ([], [])
            for (i, tab) in owner.tabs.enumerated() {
                let item = Item(tab, index: i, owner: owner, isSelected: i == owner.current)
                if tab.isPinned { pins.append(item) } else { rows.append(item) }
                addSubview(item)
            }
            let new = Item(nil, index: -1, owner: owner, isSelected: false)
            add = new
            addSubview(new)
            setNeedsLayout()
            window?.accessibilityNeedsUpdate()
        }
        override func layout() {
            guard let new = add else { return }
            var y = 6.0
            for (i, item) in pins.enumerated() {
                let x = 8 + Double(i % columns) * (SideTabs.pinSize + 6)
                item.frame = Rect(Theme.isRightToLeft ? bounds.width - x - SideTabs.pinSize : x, y + Double(i / columns) * (SideTabs.pinSize + 6), SideTabs.pinSize, SideTabs.pinSize)
            }
            if !pins.isEmpty { y += Double((pins.count + columns - 1) / columns) * (SideTabs.pinSize + 6) + 4 }
            for item in rows + [new] {
                item.frame = Rect(8, y, bounds.width - 16, SideTabs.rowHeight - 2)
                y += SideTabs.rowHeight
            }
        }
        override var accessibility: Accessibility? { Accessibility(.tabList, label: tr("Tabs")) }
    }

    /// One tab, or the row that opens a new one.
    private final class Item: PressControl {
        private let tab: Tab?, index: Int, isSelected: Bool
        private unowned let owner: BrowserWindow
        private let close: Mark?, speaker: Mark?
        private var isHovered = false { didSet { close?.isHidden = !isHovered; setNeedsDisplay() } }
        private var title = CachedText()
        init(_ tab: Tab?, index: Int, owner: BrowserWindow, isSelected: Bool) {
            (self.tab, self.index, self.owner, self.isSelected) = (tab, index, owner, isSelected)
            let isRow = tab.map { !$0.isPinned } ?? false
            close = isRow ? Mark(.cross, tr("Close Tab")) : nil
            let page = tab?.page
            speaker = isRow && (page?.makesSound == true || page?.isMuted == true) ? Mark(page!.isMuted ? .speakerMuted : .speaker, page!.isMuted ? tr("Turn Sound On") : tr("Turn Sound Off")) : nil
            super.init()
            if let close { close.isHidden = true; close.action = { [unowned self] in if let tab { owner.close(tab) } }; addSubview(close) }
            if let speaker { speaker.action = { [unowned self] in tab?.page.isMuted.toggle(); owner.updateTabs() }; addSubview(speaker) }
        }
        override func press() { if tab == nil { owner.add() } else { owner.select(index) } }
        override func mouseEntered() { super.mouseEntered(); isHovered = true }
        override func mouseExited() { super.mouseExited(); isHovered = false }
        override func otherButton(_ button: OtherButton, pressed: Bool, _ event: MouseEvent) -> Bool {
            if button == .middle, pressed, let tab, !tab.isPinned { owner.close(tab) }
            return button == .middle
        }
        override func menu(for event: MouseEvent) -> Menu? { tab.map { owner.menu(for: $0) } }
        override var ringRadius: Double { 8 }
        override func layout() {
            let rtl = Theme.isRightToLeft
            close?.frame = Rect(rtl ? 6 : bounds.width - 26, (bounds.height - 20) / 2, 20, 20)
            speaker?.frame = Rect(rtl ? 28 : bounds.width - 48, (bounds.height - 20) / 2, 20, 20)
        }
        override var accessibility: Accessibility? {
            guard let tab else { var a = Accessibility(.button, label: tr("New Tab")); a.actions = [.press]; return a }
            var a = Accessibility(.tab, label: tab.title)
            (a.isSelected, a.actions) = (isSelected, [.press])
            if tab.isPinned { a.description = tr("Pinned") }
            return a
        }
        override func draw(_ canvas: Canvas) {
            let r = bounds, rtl = Theme.isRightToLeft
            if isSelected { canvas.fill(r, radius: 8, Theme.appearance == .dark ? Color(1, 1, 1, 0.14) : theme.controlBackground) }
            else if isHovered || isPressed { canvas.fill(r, radius: 8, theme.text.opacity(isPressed ? 0.1 : 0.05)) }
            else if tab?.isPinned == true { canvas.fill(r, radius: 8, theme.text.opacity(0.045)) }
            guard let tab else {
                canvas.draw(.plus, in: Rect(rtl ? r.width - 30 : 8, 0, 18, r.height), size: 14, theme.secondaryText)
                return title.draw(tr("New Tab"), in: Rect(rtl ? 8 : 32, 0, r.width - 40, r.height), font: Font(size: 13), color: theme.secondaryText, alignment: rtl ? .trailing : .leading, on: canvas)
            }
            let side = 16.0
            if tab.isPinned {
                let spot = Rect((r.width - side) / 2, (r.height - side) / 2, side, side)
                if let icon = tab.icon { icon.draw(canvas, spot) } else { SiteIcons.draw(tab.address, tab.title, in: spot, on: canvas, theme) }
                if tab.page.makesSound { canvas.fill(Rect(r.width - 9, 4, 5, 5), radius: 2.5, theme.accent) }
                return
            }
            let spot = Rect(rtl ? r.width - 8 - side : 8, (r.height - side) / 2, side, side)
            if tab.isEmpty { canvas.draw(.globe, in: spot, size: 15, theme.secondaryText) } else { SiteIcons.draw(tab.address, tab.title, in: spot, on: canvas, theme) }
            let end = (close == nil ? 0 : 26.0) + (speaker == nil ? 0 : 22), x = 8 + side + 8
            title.draw(tab.title, in: Rect(rtl ? end + 4 : x, 0, max(0, r.width - x - end - 4), r.height), font: Font(size: 13, weight: isSelected ? 550 : 400), color: theme.text, alignment: rtl ? .trailing : .leading, on: canvas)
        }
    }
    private final class Mark: PressControl {
        let symbol: Symbol, label: String
        var action: () -> Void = {}
        private var isHovered = false { didSet { setNeedsDisplay() } }
        init(_ symbol: Symbol, _ label: String) { (self.symbol, self.label) = (symbol, label); super.init() }
        override func press() { action() }
        override var acceptsFocus: Bool { false }
        override func mouseEntered() { isHovered = true }
        override func mouseExited() { isHovered = false }
        override var accessibility: Accessibility? { var a = Accessibility(.button, label: label); a.actions = [.press]; return a }
        override func draw(_ canvas: Canvas) {
            if isHovered { canvas.fill(bounds, radius: 5, theme.text.opacity(isPressed ? 0.2 : 0.1)) }
            canvas.draw(symbol, in: bounds, size: 12, symbol == .speaker ? theme.accent : theme.secondaryText)
        }
    }
}

/// Favorites in a row below the toolbar. Folders open as menus.
final class FavoritesBar: View {
    static let height = 30.0
    unowned var owner: BrowserWindow!
    private var buttons: [Mark] = []
    private let more = ToolbarButton(.chevronsRight, tr("More Favorites")) {}

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        addSubview(more)
        addSubview(empty)
        more.menuOnPress = { [unowned self] in Menu(buttons.filter(\.isHidden).map { item($0.mark) }) }
        refresh()
    }
    func refresh() {
        for b in buttons { b.removeFromSuperview() }
        buttons = Bookmarks.shared.now.favorites.map { m in
            let b = Mark(m)
            b.action = { [unowned self, unowned b] in open(m, b) }
            b.onMenu = { [unowned self] in owner.map { BookmarkMenu.of(m, $0) } }
            addSubview(b)
            return b
        }
        empty.isHidden = !buttons.isEmpty
        tinted()
        setNeedsLayout()
        setNeedsDisplay()
    }
    /// The page's colour, as the tabs below have it.
    var tint: Color? { didSet { if tint != oldValue { tinted() } } }
    private func tinted() {
        let ink = tint.map { 0.2126 * $0.r + 0.7152 * $0.g + 0.0722 * $0.b < 0.55 ? Color(1, 1, 1) : Color(0, 0, 0) }
        for b in buttons { b.ink = ink }
        empty.color = ink?.opacity(0.7)
        setNeedsDisplay()
    }
    private let empty = Label(tr("Favorites are shown here. Add one with Command-D."), font: Font(size: 12), isSecondary: true)
    private func open(_ m: Bookmarks.Mark, _ from: View) {
        if let address = m.address {
            if Application.shared.modifiers.contains(.command) { owner.add(address: address, selected: false) } else { owner.tab.load(address) }
        } else { Menu((m.inside ?? []).map { item($0) }).open(below: from) }
    }
    private func item(_ m: Bookmarks.Mark) -> MenuItem {
        if let address = m.address { return MenuItem(m.title) { [unowned self] in owner.tab.load(address) } }
        return MenuItem(m.title, submenu: Menu((m.inside ?? []).map { item($0) }))
    }
    override func layout() {
        var x = 10.0
        let end = bounds.width - 40, rtl = Theme.isRightToLeft
        var hidden = false
        for b in buttons {
            let w = b.naturalSize(forWidth: nil).width
            b.isHidden = hidden || x + w > end
            hidden = b.isHidden
            if !b.isHidden { b.frame = Rect(rtl ? bounds.width - x - w : x, 3, w, 24); x += w + 2 }
        }
        more.isHidden = !hidden
        empty.frame = Rect(14, 0, bounds.width - 28, bounds.height)
        more.frame = Rect(rtl ? 4 : bounds.width - 36, 1, 32, 28)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, tint ?? theme.titleBar)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), tint == nil ? theme.separator : Color(0, 0, 0, 0.12))
    }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: tr("Favorites Bar")) }

    private final class Mark: PressControl {
        let mark: Bookmarks.Mark
        var action: () -> Void = {}, onMenu: () -> Menu? = { nil }
        /// On the page's colour.
        var ink: Color? { didSet { if ink != oldValue { setNeedsDisplay() } } }
        private var title = CachedText()
        private var isHovered = false { didSet { setNeedsDisplay() } }
        init(_ mark: Bookmarks.Mark) { self.mark = mark; super.init() }
        private var name: String { String(mark.title.prefix(28)) }
        override func naturalSize(forWidth width: Double?) -> Size { Size(min(200, TextLayout(control: name, font: Font(size: 12), color: theme.text).width.rounded(.up) + 34), 24) }
        override func press() { action() }
        override func mouseEntered() { super.mouseEntered(); isHovered = true }
        override func mouseExited() { super.mouseExited(); isHovered = false }
        override func menu(for event: MouseEvent) -> Menu? { onMenu() }
        override var ringRadius: Double { 6 }
        override var accessibility: Accessibility? { var a = Accessibility(.button, label: mark.title); a.actions = [.press]; a.opensMenu = mark.isFolder; return a }
        override func draw(_ canvas: Canvas) {
            let text = ink ?? theme.text
            if isHovered || isPressed { canvas.fill(bounds, radius: 6, text.opacity(isPressed ? 0.14 : 0.08)) }
            let spot = Rect(6, 4, 16, 16)
            if mark.isFolder { canvas.draw(.folder, in: spot, size: 14, theme.accent) } else { SiteIcons.draw(mark.address, mark.title, in: spot, on: canvas, theme) }
            title.draw(name, in: Rect(26, 0, bounds.width - 30, bounds.height), font: Font(size: 12), color: text, on: canvas)
        }
    }
}
