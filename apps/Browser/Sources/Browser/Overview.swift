import Foundation
@_spi(Shell) import LarkspurKit

/// All tabs of a window as pictures.
final class Overview: View {
    unowned var owner: BrowserWindow!
    private let page = Page(), scroller: ScrollView
    private var appearing = Spring(0, response: 0.3, damping: 1)
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(page)
        super.init(frame: frame)
        addSubview(scroller)
    }
    func appear() {
        isHidden = false
        page.owner = owner
        refresh()
        appearing = Spring(Theme.reducesMotion ? 1 : 0, response: 0.3, damping: 1)
        appearing.target = 1
        setNeedsDisplay()
        page.focusCurrent()
    }
    func refresh() { guard !isHidden else { return }; page.build(); scroller.setNeedsLayout(); setNeedsLayout(); window?.accessibilityNeedsUpdate() }
    override func layout() { scroller.frame = bounds }
    override func animate(by dt: Double) -> Bool {
        guard !appearing.isSettled else { return false }
        appearing.advance(by: dt); page.shown = appearing.value; setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.sidebar) }

    private final class Page: View {
        unowned var owner: BrowserWindow!
        var shown = 1.0 { didSet { cards.forEach { $0.setNeedsDisplay() } } }
        private var cards: [Card] = []
        private static let gap = 22.0
        func build() {
            cards = owner.tabs.map { tab in cards.first { $0.tab === tab } ?? Card(tab) }
            for v in subviews where !cards.contains(where: { $0 === v }) { v.removeFromSuperview() }
            for (i, c) in cards.enumerated() { (c.page, c.index, c.isCurrent) = (self, i, i == owner.current); if c.superview == nil { addSubview(c) }; c.setNeedsDisplay() }
            setNeedsLayout()
        }
        func focusCurrent() { if cards.indices.contains(owner.current) { window?.focus(cards[owner.current]) } }
        private func columns(_ w: Double) -> Int { min(max(1, cards.count <= 2 ? cards.count : 99), max(1, Int((w - 2 * Self.gap + Self.gap) / (250 + Self.gap)))) }
        private func size(_ w: Double) -> Size { let n = Double(columns(w)), one = min(380, (w - 2 * Self.gap - (n - 1) * Self.gap) / n); return Size(one, one * 0.64 + 30) }
        override func naturalSize(forWidth width: Double?) -> Size { let w = width ?? 900, n = columns(w); return Size(w, Double((cards.count + n - 1) / max(1, n)) * (size(w).height + Self.gap) + Self.gap) }
        override func layout() {
            let n = columns(bounds.width), s = size(bounds.width), used = Double(n) * (s.width + Self.gap) - Self.gap, start = (bounds.width - used) / 2
            for (i, c) in cards.enumerated() { c.frame = Rect((start + Double(i % n) * (s.width + Self.gap)).rounded(), Self.gap + Double(i / n) * (s.height + Self.gap), s.width, s.height) }
        }
        func step(_ from: Int, _ key: Key) {
            let n = columns(bounds.width)
            let to = switch key { case .left: from - 1; case .right: from + 1; case .up: from - n; default: from + n }
            if cards.indices.contains(to) { window?.focus(cards[to]) }
        }
        override var accessibility: Accessibility? { Accessibility(.list, label: tr("Tabs")) }
    }
    private final class Card: PressControl {
        unowned let tab: Tab
        unowned var page: Page!
        var index = 0, isCurrent = false
        private var title = CachedText()
        private var isHovered = false { didSet { close.isHidden = !isHovered; setNeedsDisplay() } }
        private let close = CloseMark()
        init(_ tab: Tab) {
            self.tab = tab
            super.init()
            close.isHidden = true
            close.action = { [unowned self] in self.tab.owner.close(self.tab) }
            addSubview(close)
        }
        override func press() { let w = tab.owner; w.select(index); w.showOverview(false) }
        override func mouseEntered() { super.mouseEntered(); isHovered = true }
        override func mouseExited() { super.mouseExited(); isHovered = false }
        override func layout() { close.frame = Rect(6, 6, 20, 20) }
        override var ringRadius: Double { 12 }
        override func keyDown(_ event: KeyEvent) -> Bool {
            switch event.key {
            case .left, .right, .up, .down: page.step(index, event.key); return true
            case .returnKey: press(); return true
            case .escape: tab.owner.showOverview(false); return true
            case .deleteBackward: tab.owner.close(tab); return true
            default: return super.keyDown(event)
            }
        }
        override var accessibility: Accessibility? { var a = Accessibility(.listItem, label: tab.title); (a.actions, a.isSelected) = ([.press], isCurrent); return a }
        override func draw(_ canvas: Canvas) {
            canvas.faded(min(1, max(0, page.shown))) {
                let r = Rect(0, 0, bounds.width, bounds.height - 30)
                canvas.shadowed(y: 3, blur: 12, Color(0, 0, 0, 0.22)) { canvas.fill(r, radius: 10, theme.windowBackground) }
                if let picture = tab.picture {
                    // As wide as the card; what is too long is cut off at the end.
                    canvas.clipped(to: r, radius: 10) { canvas.draw(picture, in: Rect(0, 0, r.width, r.width * Double(picture.height) / Double(max(1, picture.width)))) }
                } else if tab.isEmpty { canvas.draw(.globe, in: r, size: 44, theme.secondaryText.opacity(0.6)) } else { SiteIcons.draw(tab.address, tab.title, in: Rect(r.width / 2 - 32, r.height / 2 - 32, 64, 64), on: canvas, theme) }
                canvas.stroke(r.insetBy(0.5), radius: 9.5, width: isCurrent ? 2.5 : 1, isCurrent ? theme.accent : theme.separator)
                title.draw(tab.title, in: Rect(4, bounds.height - 24, bounds.width - 8, 20), font: Font(size: 12.5, weight: isCurrent ? 600 : 450), color: theme.text, alignment: .center, on: canvas)
            }
        }
        override var drawingOutset: Double { 16 }
    }
    private final class CloseMark: View {
        var action: () -> Void = {}
        override var acceptsMouse: Bool { true }
        override func mouseDown(_ event: MouseEvent) {}
        override func mouseUp(_ event: MouseEvent) { if bounds.contains(event.location) { action() } }
        override var accessibility: Accessibility? { var a = Accessibility(.button, label: tr("Close Tab")); a.actions = [.press]; return a }
        override func accessibilityPress() { action() }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: bounds.height / 2, theme.windowBackground.opacity(0.94))
            canvas.stroke(bounds.insetBy(0.5), radius: bounds.height / 2 - 0.5, theme.separator)
            canvas.draw(.cross, in: bounds, size: 12, theme.text)
        }
    }
}
