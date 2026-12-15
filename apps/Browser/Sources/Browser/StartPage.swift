import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurWeb

/// What an empty tab shows: the way back to what one likes and uses.
final class StartPage: View {
    unowned var owner: BrowserWindow!
    private let column = Stack(.vertical, spacing: 14, alignment: .fill), scroller: ScrollView, middle: Middle
    private var followers: (names: Int, sites: Int)?

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        middle = Middle(column)
        scroller = ScrollView(middle)
        super.init(frame: frame)
        addSubview(scroller)
    }
    func refresh() {
        guard !isHidden else { return }
        let marks = Bookmarks.shared.now
        var views: [View] = []
        func title(_ s: String) -> View { Label(s, font: Font(size: 18, weight: 650)) }
        if owner.session.isPrivate {
            views += [title(tr("Private Browsing")), Note(tr("What you do in this window is not remembered once it is closed: no history, no cookies, nothing you searched for. Sites, your network and whoever runs it can still see your visits."), symbol: .moon)]
        }
        if !marks.favorites.isEmpty {
            views += [title(tr("Favorites")), Tiles(marks.favorites.map { m in
                Tiles.One(title: m.title, address: m.address, menu: { [unowned self] in BookmarkMenu.of(m, owner) }) { [unowned self] view in open(m, view) }
            })]
        }
        if !owner.session.isPrivate {
            let often = History.shared.often(12).filter { v in !Bookmarks.all(marks.favorites).contains { $0.address.map(Address.short) == Address.short(v.address) } }.prefix(8)
            if !often.isEmpty {
                views += [title(tr("Often Visited")), Tiles(often.map { v in
                    Tiles.One(title: v.title.isEmpty ? Address.short(v.address) : v.title, address: v.address, menu: { [unowned self] in
                        Menu([MenuItem(tr("Open in New Tab")) { [unowned self] in owner.add(address: v.address, selected: false) }, MenuItem(tr("Add to Favorites")) { Bookmarks.shared.add(.init(title: v.title, address: v.address), to: .favorites) }, .separator,
                              MenuItem(tr("Remove from History")) { [unowned self] in History.shared.remove(v.address); refresh() }])
                    }) { [unowned self] _ in owner.tab.load(v.address) }
                })]
            }
        }
        let later = marks.later.filter { !$0.isRead }.prefix(3)
        if !later.isEmpty { views += [title(tr("Reading List"))] + later.map { l in LaterRow(l) { [unowned self] in owner.tab.load(l.address) } } }
        if !owner.session.isPrivate {
            let words = followers.map { $0.names == 0 ? tr("No followers have been found yet. Those that see you on several sites are kept from knowing that it is you.") : tr("\($0.names) followers were kept from recognizing you on several sites.", one: "\($0.names) follower was kept from recognizing you on several sites.", count: $0.names) } ?? ""
            if !words.isEmpty { views += [title(tr("Privacy Report")), Note(words, symbol: .lock) { [unowned self] in PrivacyReport.show(owner) }] }
        }
        if views.isEmpty { views = [Note(tr("Sites you visit often and those you add to your favorites will be here."), symbol: .bookmark)] }
        column.subviews.forEach { $0.removeFromSuperview() }
        for v in views { column.addSubview(v) }
        column.setNeedsLayout(); middle.setNeedsLayout(); setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    /// The number takes a moment.
    func appear() {
        refresh()
        guard !owner.session.isPrivate else { return }
        owner.session.followers { [weak self] all in self?.followers = (all.count, all.map(\.sites).max() ?? 0); self?.refresh() }
    }
    private func open(_ m: Bookmarks.Mark, _ view: View) {
        if let address = m.address { return owner.tab.load(address) }
        Menu((m.inside ?? []).map { item($0) }).open(below: view)
    }
    private func item(_ m: Bookmarks.Mark) -> MenuItem {
        if let address = m.address { return MenuItem(m.title) { [unowned self] in owner.tab.load(address) } }
        return MenuItem(m.title, submenu: Menu((m.inside ?? []).map { item($0) }))
    }
    override func layout() { scroller.frame = bounds }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, owner.session.isPrivate ? theme.sidebar : theme.windowBackground) }

    /// Keeps its content in the middle, not wider than it can be read.
    private final class Middle: View {
        let inner: View
        init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
        private func width(_ w: Double) -> Double { min(760, w - 48) }
        override func naturalSize(forWidth width: Double?) -> Size { let w = width ?? 800; return Size(w, inner.naturalSize(forWidth: self.width(w)).height + 88) }
        override func layout() { let w = width(bounds.width); inner.frame = Rect(((bounds.width - w) / 2).rounded(), 44, w, inner.naturalSize(forWidth: w).height) }
    }
}

/// Sites as large icons with their names.
final class Tiles: View {
    struct One { var title: String, address: String?; var menu: () -> Menu; var action: (View) -> Void }
    private let tiles: [Tile]
    private static let width = 92.0, height = 106.0
    init(_ all: [One]) { tiles = all.map(Tile.init); super.init(); tiles.forEach(addSubview) }
    private func columns(_ w: Double) -> Int { max(1, Int((w + 8) / (Self.width + 8))) }
    override func naturalSize(forWidth width: Double?) -> Size { let w = width ?? 760, n = columns(w); return Size(w, Double((tiles.count + n - 1) / n) * Self.height) }
    override func layout() {
        let n = columns(bounds.width)
        for (i, t) in tiles.enumerated() {
            let x = Double(i % n) * (Self.width + 8)
            t.frame = Rect(Theme.isRightToLeft ? bounds.width - x - Self.width : x, Double(i / n) * Self.height, Self.width, Self.height - 8)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.list) }

    private final class Tile: PressControl {
        let one: One
        private var title = CachedText()
        private var isHovered = false { didSet { setNeedsDisplay() } }
        init(_ one: One) { self.one = one; super.init() }
        override func press() { one.action(self) }
        override func mouseEntered() { super.mouseEntered(); isHovered = true }
        override func mouseExited() { super.mouseExited(); isHovered = false }
        override func menu(for event: MouseEvent) -> Menu? { one.menu() }
        override var ringRadius: Double { 14 }
        override var accessibility: Accessibility? { var a = Accessibility(.button, label: one.title); a.actions = [.press]; return a }
        override func draw(_ canvas: Canvas) {
            let box = Rect((bounds.width - 64) / 2, 2, 64, 64)
            canvas.shadowed(y: 1, blur: 3, Color(0, 0, 0, 0.12)) { canvas.fill(box, radius: 15, theme.controlBackground) }
            canvas.stroke(box.insetBy(0.5), radius: 14.5, theme.separator)
            SiteIcons.draw(one.address, one.title, in: one.address == nil ? box.insetBy(14) : box, on: canvas, theme, cell: true)
            if isHovered { canvas.fill(box, radius: 15, theme.text.opacity(0.05)) }
            title.draw(one.title, in: Rect(0, 72, bounds.width, 18), font: Font(size: 12), color: theme.text, alignment: .center, on: canvas)
        }
    }
}

/// Words on a panel, which may lead somewhere.
final class Note: PressControl {
    private let text: Label, symbol: Symbol, action: (() -> Void)?
    init(_ words: String, symbol: Symbol, action: (() -> Void)? = nil) {
        (text, self.symbol, self.action) = (Label(words, font: Font(size: 13), maxLines: 0), symbol, action)
        super.init()
        addSubview(text)
    }
    override func press() { action?() }
    override var acceptsMouse: Bool { action != nil }
    override var acceptsFocus: Bool { action != nil && super.acceptsFocus }
    override var ringRadius: Double { 12 }
    override func naturalSize(forWidth width: Double?) -> Size { let w = width ?? 400; return Size(w, max(44, text.naturalSize(forWidth: w - 66).height + 26)) }
    override func layout() { let h = text.naturalSize(forWidth: bounds.width - 66).height; text.frame = Rect(48, (bounds.height - h) / 2, bounds.width - 66, h) }
    override var accessibility: Accessibility? { action == nil ? Accessibility(.group) : { var a = Accessibility(.button, label: text.text); a.actions = [.press]; return a }() }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(0.045))
        canvas.draw(symbol, in: Rect(12, 0, 26, bounds.height), size: 20, theme.accent)
    }
}

final class LaterRow: PressControl {
    private let later: Bookmarks.Later, action: () -> Void
    private var title = CachedText(), text = CachedText()
    init(_ later: Bookmarks.Later, _ action: @escaping () -> Void) { (self.later, self.action) = (later, action); super.init() }
    override func press() { action() }
    override var ringRadius: Double { 12 }
    override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 400, 58) }
    override var accessibility: Accessibility? { var a = Accessibility(.button, label: later.title); a.actions = [.press]; return a }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(0.045))
        SiteIcons.draw(later.address, later.title, in: Rect(12, 13, 32, 32), on: canvas, theme)
        title.draw(later.title, in: Rect(56, 9, bounds.width - 70, 20), font: Font(size: 13, weight: 550), color: theme.text, on: canvas)
        text.draw(later.text.isEmpty ? Address.short(later.address) : later.text, in: Rect(56, 29, bounds.width - 70, 18), font: Font(size: 12), color: theme.secondaryText, on: canvas)
    }
}
