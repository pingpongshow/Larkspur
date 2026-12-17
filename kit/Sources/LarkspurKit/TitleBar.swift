/// Window controls on the left, centred title, drag anywhere to move and
/// double-click to zoom.
final class TitleBar: MaterialView {
    private let group: WindowButtonGroup
    /// Where the server must not take the mouse for moving the window.
    var controls: Rect { group.frame }
    private var cache = CachedText()
    private var pressed = false
    private let toolbar: Toolbar?
    private let isFullHeight: Bool
    /// How much of the bar lies over a sidebar.
    var sidebar = 0.0 { didSet { if sidebar != oldValue { layout(); setNeedsDisplay() } } }

    init(_ buttons: [WindowButton.Kind], _ toolbar: Toolbar? = nil, isFullHeight: Bool = false) {
        self.toolbar = toolbar
        self.isFullHeight = isFullHeight
        group = WindowButtonGroup(buttons)
        super.init(.titleBar)
        addSubview(group)
        if let toolbar { addSubview(toolbar) }
        addSubview(subtitleLabel)
    }
    /// What screen readers hear of the subtitle; the bar draws it.
    private let subtitleLabel = SubtitleLabel()
    private final class SubtitleLabel: View {
        var text = "" { didSet { if text != oldValue { accessibilityChanged() } } }
        override var accessibility: Accessibility? { text.isEmpty ? nil : Accessibility(.label, value: text) }
    }
    func subtitleChanged() {
        subtitleLabel.text = window?.subtitle ?? ""
        setNeedsLayout()
        setNeedsDisplay()
    }

    override var acceptsMouse: Bool { true }
    override func layout() {
        let side = 20.0, inset = (bounds.height - side) / 2
        group.frame = Rect(min(inset, 12) + 1, inset, side * Double(group.subviews.count), side)
        // The sidebar is at the right in right-to-left languages.
        let buttons = group.frame.x + group.frame.width + 12
        toolbar?.place(width: bounds.width, height: bounds.height, buttons: buttons, sidebar: sidebar)
        if let area = toolbar?.titleArea { subtitleLabel.frame = Rect(area.x, area.y + area.height / 2 + 1, area.width, 15) }
    }

    // On Larkspur the window server handles all of this itself, so that a busy
    // app can still be moved. Other window servers leave it to us.
    override func mouseDown(_ event: MouseEvent) {
        if event.clickCount == 2 {
            pressed = false
            window?.toggleMaximized()
        } else {
            pressed = true
        }
    }
    // Wait for real movement, or a double-click would first start a drag.
    override func mouseDragged(_ event: MouseEvent) {
        guard pressed else { return }
        pressed = false
        window?.beginMove()
    }
    override func mouseUp(_ event: MouseEvent) { pressed = false }
    override func windowActivityChanged() { setNeedsDisplay() }

    /// What the window shows was edited or saved.
    func documentChanged() { group.subviews.forEach { $0.setNeedsDisplay() }; setNeedsDisplay() }

    /// Shows the content below it, and no title.
    var isClear = false { didSet { setNeedsDisplay() } }
    private var subtitleCache = CachedText()

    override func draw(_ canvas: Canvas) {
        if isClear { return }
        if !isFullHeight {
            super.draw(canvas)
            canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
        } else {
            let x = Theme.isRightToLeft ? 0 : sidebar
            canvas.fill(Rect(x, 0, bounds.width - sidebar, bounds.height), theme.titleBar)
            canvas.fill(Rect(x, bounds.height - 1, bounds.width - sidebar, 1), theme.separator)
        }
        let color = window?.isActive == true ? theme.text : theme.secondaryText
        if let toolbar {
            let subtitle = window?.subtitle ?? "", area = toolbar.titleArea
            guard !subtitle.isEmpty else { return cache.draw(window?.title ?? "", in: area, font: Font(size: 15, weight: 700), color: color, on: canvas) }
            let middle = area.y + area.height / 2
            cache.draw(window?.title ?? "", in: Rect(area.x, middle - 17, area.width, 19), font: Font(size: 13, weight: 700), color: color, on: canvas)
            return subtitleCache.draw(subtitle, in: Rect(area.x, middle + 1, area.width, 15), font: Font(size: 11), color: theme.secondaryText, on: canvas)
        }
        // Keep clear of the buttons on both sides so the title stays centred.
        let title = window.map { window in window.document.isEdited ? tr("\(window.title) — Edited") : window.title } ?? ""
        cache.draw(title, in: bounds.insetBy(group.frame.x + group.frame.width + 10, 0),
                   font: Font(size: bounds.height < Theme.titleBarHeight ? 11 : 13, weight: 600),
                   color: color, alignment: .center, on: canvas)
    }
}

/// All three symbols appear when the mouse is near any of the buttons.
private final class WindowButtonGroup: View {
    private(set) var hovered = false {
        didSet { if hovered != oldValue { setNeedsDisplay() } }
    }

    init(_ buttons: [WindowButton.Kind]) {
        super.init()
        for (i, kind) in buttons.enumerated() {
            let button = WindowButton(kind)
            button.frame = Rect(20 * Double(i), 0, 20, 20)
            addSubview(button)
        }
    }
    func hoverChanged(_ inside: Bool) { hovered = inside }
    override func windowActivityChanged() { setNeedsDisplay() }
}

final class WindowButton: View {
    enum Kind { case close, minimize, zoom }
    private let kind: Kind
    private var isPressed = false { didSet { if isPressed != oldValue { setNeedsDisplay() } } }

    init(_ kind: Kind) { self.kind = kind; super.init() }

    override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: kind == .close ? tr("Close") : kind == .minimize ? tr("Minimize") : tr("Zoom"))
        element.actions = [.press]
        element.isEnabled = isEnabled
        return element
    }
    override func accessibilityPress() { act() }
    /// A window of a fixed size has nothing to zoom to.
    private var isEnabled: Bool {
        switch kind {
        case .close: true
        case .minimize: window?.canMinimize != false
        case .zoom: window?.isResizable != false
        }
    }

    private var group: WindowButtonGroup? { superview as? WindowButtonGroup }

    override var acceptsMouse: Bool { true }
    override func mouseEntered() { group?.hoverChanged(true) }
    override func mouseExited() { group?.hoverChanged(false) }
    override func mouseDown(_ event: MouseEvent) { isPressed = true }
    override func mouseDragged(_ event: MouseEvent) { isPressed = bounds.contains(event.location) }
    override func mouseUp(_ event: MouseEvent) {
        let hit = isPressed && bounds.contains(event.location)
        isPressed = false
        if hit { act() }
    }
    private func act() {
        guard let window, isEnabled else { return }
        switch kind {
        case .close: window.requestClose()
        case .minimize: window.minimize()
        case .zoom: window.toggleMaximized()
        }
    }

    override func draw(_ canvas: Canvas) {
        let hovered = group?.hovered ?? false
        var color = switch kind {
            case .close: Color(hex: 0xE8604F)
            case .minimize: Color(hex: 0xE5AE38)
            case .zoom: Color(hex: 0x4FAF5B)
        }
        if !hovered && window?.isActive != true { color = theme.inactiveButton }
        if !isEnabled { color = theme.inactiveButton } else if isPressed { color = color.mixed(with: Color(0, 0, 0), 0.25) }
        let dot = Rect(4, 4, 12, 12)
        canvas.fill(dot, radius: 6, color)
        canvas.stroke(dot, radius: 6, width: 0.5, Color(0, 0, 0, 0.18))
        // What was not saved yet shows in the button that would lose it.
        if kind == .close, !hovered, window?.document.isEdited == true {
            canvas.fill(Rect(7.5, 7.5, 5, 5), radius: 2.5, window?.isActive == true ? Color(0, 0, 0, 0.55) : theme.secondaryText)
        }
        guard hovered, isEnabled else { return }
        let ink = Color(0, 0, 0, 0.55)
        let line = { (a: Point, b: Point) in canvas.line(from: a, to: b, width: 1.3, ink) }
        switch kind {
        case .close:
            line(Point(8, 8), Point(12, 12))
            line(Point(12, 8), Point(8, 12))
        case .minimize:
            line(Point(7.3, 10), Point(12.7, 10))
        case .zoom:
            line(Point(7.3, 10), Point(12.7, 10))
            line(Point(10, 7.3), Point(10, 12.7))
        }
    }
}
