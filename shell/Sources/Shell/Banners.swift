import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What is new comes in at the side of the screen, and goes again by itself.
final class Banners {
    private let server: WindowServer
    var measure: (Screen) -> (width: Double, scale: Double) = { _ in (1280, 2) }
    var announce: (String) -> Void = { _ in }
    /// All notifications are in view already.
    var isCovered: () -> Bool = { false }
    private var panel: ScreenPanel?, view: BannersView?

    init(_ server: WindowServer) {
        self.server = server
        Notifications.shared.onArrive = { [unowned self] in show($0) }
        Notifications.shared.onGone = { [unowned self] in view?.remove($0) }
    }

    private func show(_ notice: Notice) {
        announce([notice.appName, notice.title, notice.body].filter { !$0.isEmpty }.joined(separator: ", "))
        guard !isCovered() else { return }
        if panel == nil, !open() { return }
        view?.show(notice)
    }
    func updateScreens() { if let panel, !Application.shared.screens.contains(where: { $0 === panel.screen }) { close() } }
    func hideAll() { view?.removeAll() }

    private func open() -> Bool {
        guard let screen = Application.shared.screens.first(where: { $0.name == server.screen }) ?? Application.shared.screens.first else { return false }
        let (width, scale) = measure(screen), height = screen.pixels.height > 0 ? screen.pixels.height / scale : 800
        let view = BannersView(width: min(BannersView.width, width), scale: scale)
        let size = Size(view.width, min(640, height - MenuBar.height))
        guard let panel = ScreenPanel(tr("Notifications"), atEndOf: screen, size: size, fromTop: MenuBar.height, content: view) else { return false }
        (self.panel, self.view) = (panel, view)
        panel.touchable = []
        view.onAreas = { [weak panel] in panel?.touchable = $0 }
        view.onEmpty = { [unowned self] in Application.shared.loop.schedule(after: 0) { [weak self] in if self?.view?.isEmpty == true { self?.close() } } }
        view.onReply = { [weak panel] field in
            panel?.setTakesKeyboard(true)
            panel?.focus(field)
        }
        panel.onKeyChange = { [weak panel, weak view] has in
            guard !has else { return }
            // Unless it only went to a menu of ours.
            Application.shared.loop.schedule(after: 0.05) {
                guard let panel, !panel.isKey else { return }
                panel.setTakesKeyboard(false)
                view?.endReply()
            }
        }
        panel.show()
        return true
    }
    private func close() {
        panel?.close()
        (panel, view) = (nil, nil)
    }
}

final class BannersView: View {
    static let width = 384.0
    private static let side = 4.0, most = 3, usual = 5.0
    private final class Entry {
        let card: NoticeCard
        /// How far it is out of the screen, from 0 to 1.
        var out = Spring(1, response: 0.42, damping: 0.86), y: Spring, height: Spring
        var isLeaving = false, isHeld = false, ends: Double?
        init(_ card: NoticeCard, _ y: Double) { self.card = card; self.y = Spring(y, response: 0.36, damping: 0.95); height = Spring(0, response: 0.28, damping: 1) }
    }
    private var entries: [Entry] = []
    private var timer: EventLoop.Timer?
    let width: Double, scale: Double
    var onAreas: ([Rect]) -> Void = { _ in }, onEmpty: () -> Void = {}, onReply: (TextField) -> Void = { _ in }

    init(width: Double, scale: Double) { (self.width, self.scale) = (width, scale); super.init() }
    var isEmpty: Bool { entries.isEmpty }
    private var cardWidth: Double { width - 2 * Self.side }

    func show(_ notice: Notice) {
        if let known = entries.first(where: { $0.card.notice === notice && !$0.isLeaving }) {
            known.card.update(notice)
            startTime(of: known)
            return arrange()
        }
        let card = NoticeCard(notice, isBanner: true, scale: scale), entry = Entry(card, Self.side)
        card.onResize = { [unowned self] in arrange() }
        card.onDismiss = { Notifications.shared.dismiss(notice) }
        card.onReply = { [unowned self] in onReply($0) }
        card.onHold = { [unowned self, unowned entry] holds in
            entry.isHeld = holds
            schedule()
        }
        entries.insert(entry, at: 0)
        addSubview(card)
        arrangeSubviews(entries.map(\.card))
        entry.height = Spring(card.naturalSize(forWidth: cardWidth).height, response: 0.28, damping: 1)
        entry.out.target = 0
        if Theme.reducesMotion { entry.out = Spring(0) }
        startTime(of: entry)
        // Older ones make room; they are kept with the others.
        for old in entries.filter({ !$0.isLeaving }).dropFirst(Self.most) { leave(old) }
        arrange()
    }
    func remove(_ notice: Notice) { for entry in entries where entry.card.notice === notice { leave(entry) } }
    func removeAll() { entries.forEach(leave) }
    func endReply() { entries.forEach { $0.card.endReply() } }

    private func leave(_ entry: Entry) {
        guard !entry.isLeaving else { return }
        entry.isLeaving = true
        entry.out.target = 1
        if Theme.reducesMotion { entry.out = Spring(1) }
        arrange()
        schedule()
    }

    // MARK: Time

    private func startTime(of entry: Entry) {
        let notice = entry.card.notice
        entry.ends = notice.stays ? nil : EventLoop.now + min(20, max(3, notice.patience.flatMap { $0 > 0 ? $0 : nil } ?? Self.usual))
        schedule()
    }
    /// Nothing goes while the mouse is at any of them.
    private func schedule() {
        timer?.cancel()
        timer = nil
        let left = entries.filter { !$0.isLeaving }
        if left.contains(where: \.isHeld) {
            for entry in left where entry.ends != nil { entry.ends = max(entry.ends!, EventLoop.now + 2) }
            return
        }
        guard let next = left.compactMap(\.ends).min() else { return }
        timer = Application.shared.loop.schedule(after: max(0, next - EventLoop.now)) { [unowned self] in
            for entry in entries where !entry.isLeaving && (entry.ends ?? .infinity) <= EventLoop.now + 0.001 {
                leave(entry)
                Notifications.shared.bannerEnded(entry.card.notice)
            }
            schedule()
        }
    }

    // MARK: Places

    private func arrange() {
        var y = Self.side
        for entry in entries where !entry.isLeaving {
            entry.height.target = entry.card.naturalSize(forWidth: cardWidth).height
            entry.y.target = y
            if Theme.reducesMotion { (entry.y, entry.height) = (Spring(y), Spring(entry.height.target)) }
            y += entry.height.target - 2 * NoticeCard.margin + 10
        }
        setNeedsLayout()
        setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        var moves = false
        for entry in entries {
            entry.out.advance(by: dt); entry.y.advance(by: dt); entry.height.advance(by: dt)
            moves = moves || !entry.out.isSettled || !entry.y.isSettled || !entry.height.isSettled
        }
        let gone = entries.filter { $0.isLeaving && $0.out.value > 0.995 }
        for entry in gone { entry.card.removeFromSuperview() }
        entries.removeAll { entry in gone.contains { $0 === entry } }
        if moves || !gone.isEmpty { setNeedsLayout(); setNeedsDisplay() }
        if entries.isEmpty, !gone.isEmpty { onEmpty() }
        return moves
    }
    override func layout() {
        for entry in entries {
            let away = entry.out.value * (width + 8) * (Theme.isRightToLeft ? -1 : 1)
            entry.card.frame = Rect(Self.side + away, entry.y.value, cardWidth, entry.height.value)
        }
        onAreas(entries.filter { !$0.isLeaving }.map(\.card.area))
    }
    override func draw(_ canvas: Canvas) {
        for entry in entries {
            let r = entry.card.area.insetBy(NoticeCard.margin)
            canvas.shadow(r.offsetBy(0, 5), radius: 16, blur: 18, Color(0, 0, 0, 0.26))
        }
    }
    override var accessibility: Accessibility? { Accessibility(.list, label: tr("Notifications")) }
}
