import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What hangs below an item at the end of the menu bar. It has the keyboard
/// until it closes, which a click on anything else does.
final class BarPanel {
    private let panel: ScreenPanel, view: BarPanelView
    let screen: Screen
    /// It is closed, or on its way out.
    private(set) var isClosing = false
    var onClose: () -> Void = {}

    /// `center` is where it belongs, from the end of the screen at which the
    /// clock is.
    init?(_ title: String, on screen: Screen, screenSize: Size, center: Double, width: Double, fills: Bool = false, content: View) {
        let margin = BarPanelView.margin, whole = min(width, screenSize.width - 16) + 2 * margin
        let room = screenSize.height - MenuBar.height
        let side = min(max(8, center - width / 2), max(8, screenSize.width - width - 8)) - margin
        view = BarPanelView(content, fills: fills)
        guard let panel = ScreenPanel(title, atEndOf: screen, size: Size(whole, fills ? 0 : room), fromTop: MenuBar.height, fromSide: side, content: view) else { return nil }
        (self.panel, self.screen) = (panel, screen)
        view.onBody = { [weak panel] in panel?.touchable = [$0] }
        view.onFade = { [weak panel] in panel?.shownPart = $0 }
        panel.touchable = []
        var hadKeyboard = false
        panel.onKeyChange = { [weak self, weak panel] has in
            if has { hadKeyboard = true; return }
            guard hadKeyboard else { return }
            // Unless it only went to a menu of ours.
            Application.shared.loop.schedule(after: 0.05) { if panel?.isKey == false { self?.close() } }
        }
        panel.onKeyDown = { [weak self, weak panel] event in
            switch event.key {
            case .escape: self?.close()
            case .character(".") where event.modifiers == .command, .character("w") where event.modifiers == .command: self?.close()
            case .tab, .down, .up: if let first = self?.firstControl() { panel?.focus(first) }
            default: break
            }
        }
        panel.setTakesKeyboard(true)
        panel.show()
    }
    /// Where the keyboard starts.
    private func firstControl() -> View? {
        func first(_ view: View) -> View? {
            if view.isHidden { return nil }
            if view.acceptsFocus { return view }
            return view.subviews.lazy.compactMap(first).first
        }
        return first(view)
    }
    func focusFirst() { panel.focus(firstControl()) }
    func focus(_ view: View) { panel.focus(view) }

    func close() {
        guard !isClosing else { return }
        isClosing = true
        panel.setTakesKeyboard(false)
        panel.touchable = []
        // Stays alive until it is out of sight.
        view.onGone = { [self] in
            view.onGone = {}
            Application.shared.loop.schedule(after: 0) { [self] in panel.close() }
        }
        view.leave()
        onClose()
    }
}

/// Content that may lie on the wallpaper as it is, without a sheet behind it.
protocol PanelContent: View { var isLoose: Bool { get } }

final class BarPanelView: View {
    static let margin = 30.0, gap = 6.0
    private let background = MaterialView(.menu), holder = View(), content: View, fills: Bool
    private var isLoose: Bool { (content as? PanelContent)?.isLoose == true }
    /// How much of it shows while it comes or goes.
    var onFade: (Double) -> Void = { _ in }
    private var height = Spring(0, response: 0.28, damping: 1), shown = Spring(0, response: 0.26, damping: 1)
    private var isFirst = true
    var onBody: (Rect) -> Void = { _ in }, onGone: () -> Void = {}

    init(_ content: View, fills: Bool) {
        (self.content, self.fills) = (content, fills)
        super.init()
        background.cornerRadius = 18
        addSubview(background)
        holder.clipsToBounds = true
        addSubview(holder)
        holder.addSubview(content)
        shown.target = 1
        if Theme.reducesMotion { shown = Spring(1) }
    }
    func leave() {
        shown = Spring(shown.value, response: 0.2, damping: 1)
        shown.target = 0
        if Theme.reducesMotion { shown = Spring(0); onGone() }
        setNeedsDisplay()
    }
    private var most: Double { bounds.height - Self.gap - Self.margin }
    private var body: Rect {
        // One that reaches down the whole side comes in from there, the others drop down a little.
        let away = fills ? (1 - shown.value) * (bounds.width + 10) * (Theme.isRightToLeft ? -1 : 1) : 0
        let h = fills ? bounds.height - Self.gap - 8 : min(most, height.value) * (isLoose ? 1 : 0.9 + 0.1 * shown.value)
        return Rect(Self.margin + away, Self.gap, bounds.width - 2 * Self.margin, h)
    }
    override func layout() {
        let width = bounds.width - 2 * Self.margin
        if !fills {
            let wanted = min(most, content.naturalSize(forWidth: width).height.rounded(.up))
            if isFirst || Theme.reducesMotion { height = Spring(wanted, response: 0.28, damping: 1) }
            else if isLoose { height = Spring(wanted, response: 0.28, damping: 1) }
            else if height.target != wanted { height.target = wanted; setNeedsDisplay() }
            isFirst = false
        }
        (background.frame, background.isHidden) = (body, isLoose)
        // What is loose reaches a little past its place.
        (holder.frame, holder.clipsToBounds) = (body, !isLoose)
        content.frame = Rect(0, 0, width, fills ? body.height : height.target)
        onFade(fills ? 1 : shown.value)
        if shown.target == 1 { onBody(body) }
    }
    override func animate(by dt: Double) -> Bool {
        guard !height.isSettled || !shown.isSettled else { return false }
        height.advance(by: dt); shown.advance(by: dt)
        setNeedsLayout()
        setNeedsDisplay()
        if shown.target == 0, shown.value < 0.02 { onGone(); return false }
        return !height.isSettled || !shown.isSettled
    }
    override func draw(_ canvas: Canvas) { if !isLoose { canvas.shadow(background.frame.offsetBy(0, 6), radius: 18, blur: 24, Color(0, 0, 0, 0.28)) } }
}
