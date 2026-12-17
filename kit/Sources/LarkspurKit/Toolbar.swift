import Foundation

/// Several buttons on one plate. When there is no room, they move into the
/// menu at the end one by one, as buttons of their own do.
public protocol ToolbarGroup: View {
    var buttons: [ToolbarButton] { get }
}

/// Buttons that belong together, on one rounded plate in the toolbar.
public final class ToolbarCapsule: View, ToolbarGroup {
    public let buttons: [ToolbarButton]
    private static let inset = 2.0
    public init(_ buttons: [ToolbarButton]) {
        self.buttons = buttons
        super.init()
        for button in buttons { addSubview(button) }
    }
    private var shown: [ToolbarButton] { buttons.filter { !$0.isHidden } }
    public override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(shown.reduce(2 * Self.inset) { $0 + $1.naturalSize().width }, 32)
    }
    public override func layout() {
        var x = Self.inset
        for button in shown {
            let size = button.naturalSize()
            button.frame = Rect(x, (bounds.height - size.height) / 2, size.width, size.height)
            x += size.width
        }
    }
    public override func draw(_ canvas: Canvas) {
        guard !shown.isEmpty else { return }
        let plate = bounds, isDark = Theme.appearance == .dark
        canvas.shadow(plate.offsetBy(0, 0.5), radius: plate.height / 2, blur: 3, Color(0, 0, 0, isDark ? 0.4 : 0.10))
        canvas.fill(plate, radius: plate.height / 2, isDark ? Color(1, 1, 1, 0.09) : Color(1, 1, 1, 0.92))
        canvas.stroke(plate.insetBy(0.25), radius: plate.height / 2, width: 0.5, isDark ? Color(1, 1, 1, 0.10) : Color(0, 0, 0, 0.08))
    }
}

/// Buttons and other controls in a window's title bar. What does not fit moves
/// into a menu at the end.
public final class Toolbar: View {
    /// Before the window's title.
    public let leading: [View]
    /// At the end of the bar.
    public let trailing: [View]
    /// The last of all. It gives way before the buttons do.
    public let search: SearchField?
    private let more: ToolbarButton
    /// In the middle of the window, in place of the title.
    public let center: View?
    /// Buttons at the end, the search field or what is in the middle, when they
    /// have nothing to do now and are not shown.
    public var omitted: [View] = [] { didSet { setNeedsLayout() } }
    /// Small windows do without the title, so that the buttons fit.
    public var showsTitle = true { didSet { setNeedsLayout() } }
    /// Where the title may go, found while placing the items.
    private(set) var titleArea = Rect(0, 0, 0, 0)
    private static let spacing = 4.0

    public init(leading: [View] = [], trailing: [View] = [], center: View? = nil, search: SearchField? = nil) {
        self.leading = leading; self.trailing = trailing; self.center = center; self.search = search
        showsTitle = center == nil
        more = ToolbarButton(.more, tr("More")) {}
        super.init()
        for view in leading + [center].compactMap({ $0 }) + trailing + [more] + [search].compactMap({ $0 }) { addSubview(view) }
        more.menuOnPress = { [unowned self] in
            let hidden = trailing.filter { view in view.isHidden && !omitted.contains { $0 === view } }
            return Menu(hidden.flatMap { view -> [ToolbarButton] in
                if let button = view as? ToolbarButton { return [button] }
                return (view as? ToolbarGroup)?.buttons.filter { !$0.isHidden } ?? []
            }.map { button in
                MenuItem(button.label, symbol: button.symbol, isEnabled: button.isEnabled, state: button.isOn ? .on : .off) { button.press() }
            })
        }
    }
    public override var accessibility: Accessibility? { Accessibility(.toolbar) }

    /// `buttons` is where the window's buttons end, `sidebar` the part of the
    /// bar that lies over a sidebar.
    func place(width: Double, height: Double, buttons: Double, sidebar: Double) {
        func isShown(_ view: View) -> Bool { !omitted.contains { $0 === view } }
        let trailing = trailing.filter(isShown), center = center.flatMap { isShown($0) ? $0 : nil }, search = search.flatMap { isShown($0) ? $0 : nil }
        let showsTitle = showsTitle || self.center != nil && center == nil
        center?.isHidden = false
        search?.isHidden = false
        for view in omitted { view.isHidden = true }
        let start = max(buttons, Theme.isRightToLeft ? 0 : sidebar + 10)
        frame = Rect(0, 0, width, height)
        let rtl = Theme.isRightToLeft
        func put(_ view: View, _ x: Double, _ size: Size) {
            view.frame = Rect(rtl ? width - x - size.width : x, ((height - size.height) / 2).rounded(), size.width, size.height)
        }
        // The window's buttons stay at the left in every language.
        var x = rtl ? sidebar + 10 : start
        for view in leading {
            let size = view.naturalSize()
            put(view, x, size)
            x += size.width + Self.spacing
        }
        let middle = center?.naturalSize().width ?? 0
        let sizes = trailing.map { $0.naturalSize() }, minimumTitle = center != nil ? middle + 16 : search?.isInUse == true || !showsTitle ? 0 : 80.0
        var room = width - x - (rtl ? start : 10) - minimumTitle
        var total = sizes.reduce(0) { $0 + $1.width + Self.spacing }, shown = trailing.count
        var last = rtl ? start : 10
        if let search {
            let size = Size(search.width(for: room - total - 8), 28)
            put(search, width - last - size.width, size)
            last += size.width + 8
            room -= size.width + 8
        }
        let overflows = total > room
        if overflows {
            total += 32 + Self.spacing
            while shown > 0, total > room { shown -= 1; total -= sizes[shown].width + Self.spacing }
        }
        for (i, view) in trailing.enumerated() { view.isHidden = i >= shown }
        more.isHidden = !overflows
        var end = width - last - total
        titleArea = Rect(rtl ? width - end : x + 6, 0, showsTitle ? max(0, end - x - 12) : 0, height)
        if let center {
            // In the middle if there is room on both sides.
            let free = end - x - 16
            put(center, max(x + 8, min(((width - middle) / 2).rounded(), end - 8 - middle)), Size(min(middle, free), 28))
        }
        for i in 0..<shown { put(trailing[i], end, sizes[i]); end += sizes[i].width + Self.spacing }
        if overflows { put(more, end, Size(32, 28)) }
    }
    /// Where the window must not be dragged.
    var controls: [Rect] { subviews.filter { !$0.isHidden }.map(\.frame) }

    /// As in macOS 26, buttons sit on glass: those side by side share one capsule.
    public override func draw(_ canvas: Canvas) {
        let dark = Theme.appearance == .dark
        for run in plates {
            let plate = Rect(run.x - 2, ((bounds.height - 32) / 2).rounded(), run.width + 4, 32)
            canvas.shadow(plate.offsetBy(0, 0.5), radius: 16, blur: 3, Color(0, 0, 0, dark ? 0.4 : 0.10))
            canvas.fill(plate, radius: 16, dark ? Color(1, 1, 1, 0.09) : Color(1, 1, 1, 0.92))
            canvas.stroke(plate.insetBy(0.25), radius: 15.75, width: 0.5, dark ? Color(1, 1, 1, 0.10) : Color(0, 0, 0, 0.08))
        }
    }
    /// Buttons that follow each other, each run as one.
    private var plates: [Rect] {
        var out: [Rect] = []
        for row in [leading, trailing + [more]] {
            var run: Rect?
            for view in row {
                guard let button = view as? ToolbarButton, !button.isHidden else { if let r = run { out.append(r) }; run = nil; continue }
                let f = button.frame
                if let r = run, abs(min(f.x, r.x) == f.x ? r.x - (f.x + f.width) : f.x - (r.x + r.width)) <= Self.spacing + 0.5 {
                    let x = min(r.x, f.x); run = Rect(x, 0, max(r.x + r.width, f.x + f.width) - x, 0)
                } else {
                    if let r = run { out.append(r) }
                    run = Rect(f.x, 0, f.width, 0)
                }
            }
            if let r = run { out.append(r) }
        }
        return out
    }
}

/// A symbol without a frame, which lights up under the mouse.
public final class ToolbarButton: PressControl {
    public var symbol: Symbol { didSet { setNeedsDisplay() } }
    /// Draws something else instead, such as a colour to choose, in the colour for symbols.
    public var picture: ((Canvas, Rect, Color) -> Void)? { didSet { setNeedsDisplay() } }
    /// Read by screen readers, and shown when the button moves into a menu.
    public var label: String { didSet { if label != oldValue { window?.accessibilityNeedsUpdate() } } }
    /// For buttons that stay on, such as a view that is showing.
    public var isOn = false { didSet { setNeedsDisplay() } }
    public var action: () -> Void
    /// Opens this menu instead.
    public var menuOnPress: (() -> Menu)?
    /// For the other mouse button, such as the history of a Back button.
    public var otherMenu: () -> Menu? = { nil }
    public override func menu(for event: MouseEvent) -> Menu? { isEnabled ? otherMenu() : nil }
    private var isHovered = false { didSet { setNeedsDisplay() } }

    public init(_ symbol: Symbol, _ label: String, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.action = action
        super.init()
    }
    public override func press() { if let menuOnPress { menuOnPress().open(below: self) } else { action() } }
    /// A small chevron beside another button, that opens its menu: half as wide.
    public var isNarrow = false { didSet { if isNarrow != oldValue { superview?.setNeedsLayout() } } }
    /// A small mark at the corner: it opens a menu of choices, such as shapes.
    public var hasMenuIndicator = false { didSet { setNeedsDisplay() } }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(isNarrow ? 16 : 32, 28) }
    public override func mouseEntered() { isHovered = true }
    public override func mouseExited() { isHovered = false }
    public override var accessibility: Accessibility? {
        var element = Accessibility(.button, label: label)
        element.isEnabled = isEnabled
        element.actions = [.press]
        element.opensMenu = menuOnPress != nil
        if isOn { element.toggle = .on }
        return element
    }
    public override func draw(_ canvas: Canvas) {
        let strength = isPressed ? 0.14 : isOn ? 0.1 : isHovered && isEnabled ? 0.06 : 0
        if strength > 0 { canvas.fill(bounds, radius: bounds.height / 2, theme.text.opacity(strength)) }
        let color = !isEnabled ? theme.disabledText : window?.isActive != false ? theme.text.opacity(0.78) : theme.secondaryText.opacity(0.7)
        if let picture { picture(canvas, bounds, color) } else { canvas.draw(symbol, in: bounds, size: isNarrow ? 11 : 19, color) }
        if hasMenuIndicator {
            let x = bounds.width - 7, y = bounds.height - 8
            canvas.stroke(Shape("M\(x - 2.5) \(y - 1.2) L\(x) \(y + 1.3) L\(x + 2.5) \(y - 1.2)"), width: 1.2, color.opacity(0.8))
        }
        drawFocusRing(canvas)
    }
}
