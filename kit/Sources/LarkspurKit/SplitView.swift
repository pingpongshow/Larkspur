import Foundation

/// Two views with a line between them that can be moved. One of them, the side
/// view, keeps its size when the window changes; the other takes the rest.
public final class SplitView: View {
    public enum Edge: Sendable { case leading, trailing, top, bottom }
    public let side: View, main: View
    public let edge: Edge
    /// How large the side view may be.
    public var limits: ClosedRange<Double> { didSet { setNeedsLayout() } }
    public var minimumMain = 120.0
    /// Whether the side view can be folded away, by dragging past its smallest
    /// size or with a double click on the line.
    public var canCollapse: Bool
    public private(set) var isCollapsed = false
    /// Only the main view for now, such as while it fills the screen.
    public var isBare = false { didSet { if isBare != oldValue { setNeedsLayout(); setNeedsDisplay() } } }
    /// Without the line between them, for a side view that draws its own edge.
    public var showsLine = true { didSet { divider.setNeedsDisplay() } }
    public var onChange: () -> Void = {}
    /// The size of the side view while it is open.
    public private(set) var length: Double

    private let sideClip = View()
    private let divider: Divider
    private var open = Spring(1, response: 0.3, damping: 1)

    public init(side: View, main: View, edge: Edge = .leading, length: Double, limits: ClosedRange<Double> = 120...400, canCollapse: Bool = true) {
        self.side = side; self.main = main; self.edge = edge; self.length = length; self.limits = limits; self.canCollapse = canCollapse
        divider = Divider(isVertical: edge == .leading || edge == .trailing)
        super.init()
        sideClip.clipsToBounds = true
        sideClip.addSubview(side)
        for view in [main, sideClip, divider] { addSubview(view) }
        divider.split = self
    }

    private var isRow: Bool { edge == .leading || edge == .trailing }
    /// Whether the side view is at the left or the top on the screen.
    private var isFirst: Bool { edge == .top || (edge == .leading) != Theme.isRightToLeft && isRow }
    private var whole: Double { isRow ? bounds.width : bounds.height }

    private func fitted(_ v: Double) -> Double { max(limits.lowerBound, min(v, limits.upperBound, max(limits.lowerBound, whole - minimumMain))) }

    public func setCollapsed(_ new: Bool, animated: Bool = true) {
        guard new != isCollapsed else { return }
        isCollapsed = new
        open.target = new ? 0 : 1
        if !animated { open = Spring(new ? 0 : 1, response: 0.3, damping: 1) }
        if new, base?.focusedView?.isDescendant(of: side) == true { base?.focus(nil) }
        setNeedsLayout()
        setNeedsDisplay()
        onChange()
    }
    public func setLength(_ new: Double) {
        let new = fitted(new)
        guard new != length else { return }
        length = new
        setNeedsLayout()
        onChange()
    }

    public override func animate(by dt: Double) -> Bool {
        guard !open.isSettled else { return false }
        open.advance(by: dt)
        setNeedsLayout()
        setNeedsDisplay()
        return true
    }

    private var isInside: Bool { sequence(first: superview, next: { $0?.superview }).prefix { $0 != nil }.contains { $0 is SplitView } }

    public override func layout() {
        let full = fitted(length).rounded(), shown = isBare ? 0 : (full * max(0, min(1, open.value))).rounded()
        sideClip.isHidden = shown <= 0
        func place(_ at: Double, _ length: Double) -> Rect { isRow ? Rect(at, 0, length, bounds.height) : Rect(0, at, bounds.width, length) }
        // The side view slides out as a whole instead of being squeezed.
        sideClip.frame = isFirst ? place(0, shown) : place(whole - shown, shown)
        let inner = Size(isRow ? full : bounds.width, isRow ? bounds.height : full)
        side.frame = Rect(isFirst && isRow ? shown - full : 0, isFirst && !isRow ? shown - full : 0, inner.width, inner.height)
        main.frame = isFirst ? place(shown, whole - shown) : place(0, whole - shown)
        let line = isFirst ? shown : whole - shown
        divider.frame = place(line - Divider.reach / 2, Divider.reach)
        divider.isHidden = isBare || isCollapsed && !canCollapse
        // Another split in the main part is not at the window's edge.
        if window?.isFullHeight == true, edge == .leading, !isInside { window?.setSidebarWidth(shown) }
    }

    fileprivate var lengthBeforeDrag = 0.0
    fileprivate func dragged(to p: Double) {
        let wanted = isFirst ? p : whole - p
        if canCollapse, wanted < limits.lowerBound / 2 {
            // It opens again as large as it was before.
            length = fitted(lengthBeforeDrag)
            return setCollapsed(true)
        }
        if isCollapsed { setCollapsed(false) }
        setLength(wanted)
    }
    fileprivate func step(_ by: Double) { if isCollapsed { setCollapsed(false) } else { setLength(length + (isFirst ? by : -by)) } }
    fileprivate var number: Accessibility.Number { .init(isCollapsed ? 0 : length, (canCollapse ? 0 : limits.lowerBound)...limits.upperBound, step: 10) }

    private final class Divider: Control {
        static let reach = 9.0
        private let isVertical: Bool
        weak var split: SplitView?
        private var grip = 0.0
        init(isVertical: Bool) { self.isVertical = isVertical; super.init() }

        override var cursor: CursorShape { isVertical ? .resizeHorizontal : .resizeVertical }
        private func along(_ p: Point) -> Double { let q = Point(p.x + frame.x, p.y + frame.y); return isVertical ? q.x : q.y }
        private var middle: Double { isVertical ? frame.x + frame.width / 2 : frame.y + frame.height / 2 }
        /// It follows a finger.
        override func takesTouchDrag(at point: Point) -> Bool { true }

        override func mouseDown(_ event: MouseEvent) {
            grip = along(event.location) - middle
            if let split { split.lengthBeforeDrag = split.length }
            if event.clickCount == 2, let split, split.canCollapse { split.setCollapsed(!split.isCollapsed) }
        }
        override func mouseDragged(_ event: MouseEvent) { split?.dragged(to: along(event.location) - grip) }
        override func keyDown(_ event: KeyEvent) -> Bool {
            switch event.key {
            case .left where isVertical, .up where !isVertical: split?.step(-10)
            case .right where isVertical, .down where !isVertical: split?.step(10)
            case .space: if let split, split.canCollapse { split.setCollapsed(!split.isCollapsed) }
            default: return false
            }
            return event.modifiers.isEmpty
        }
        override var accessibility: Accessibility? {
            guard let split else { return nil }
            var element = Accessibility(.splitter)
            element.number = split.number
            element.actions = [.adjust]
            return element
        }
        override func accessibilityAdjust(up: Bool) { split?.setLength((split?.length ?? 0) + (up ? 10 : -10)) }
        override func accessibilitySet(_ value: Double) { if value.isFinite { split?.setLength(value) } }

        private var line: Rect { isVertical ? Rect((bounds.width / 2).rounded(.down), 0, 1, bounds.height) : Rect(0, (bounds.height / 2).rounded(.down), bounds.width, 1) }
        public override var ringRect: Rect { line }
        public override var ringRadius: Double { 1 }
        override func draw(_ canvas: Canvas) {
            // A sidebar that floats has an edge of its own.
            let floats = (split?.side as? SidebarBackground)?.floats == true
            if split?.isCollapsed != true, split?.showsLine != false, !floats { canvas.fill(line, theme.separator) }
            drawFocusRing(canvas)
        }
    }
}

/// The background of a list of places beside a window's content. As in macOS 26, in a window
/// whose content reaches the top, it is a panel that floats inside the window's edge.
public final class SidebarBackground: View {
    private let inside: View
    public static let margin = 8.0
    public init(_ inside: View) { self.inside = inside; super.init(); addSubview(inside) }
    var floats: Bool { window?.isFullHeight == true && convertToWindow(Point(0, 0)).y == 0 }
    private var panel: Rect {
        let m = Self.margin, rtl = Theme.isRightToLeft
        return Rect(rtl ? m / 2 : m, m, max(0, bounds.width - m * 1.5), max(0, bounds.height - 2 * m))
    }
    /// The list starts below the window's buttons, which lie on the panel.
    public override func layout() {
        guard floats else { return inside.frame = bounds }
        let p = panel, top = window!.titleBarHeight
        inside.frame = Rect(p.x, top, p.width, max(0, p.y + p.height - 6 - top))
    }
    public override func draw(_ canvas: Canvas) {
        guard floats else { return canvas.fill(bounds, theme.sidebar) }
        let dark = Theme.appearance == .dark, p = panel, radius = 12.0
        canvas.fill(bounds, theme.windowBackground)
        canvas.shadow(p.offsetBy(0, 0.5), radius: radius, blur: 4, Color(0, 0, 0, dark ? 0.35 : 0.08))
        canvas.fill(p, radius: radius, theme.sidebar)
        canvas.stroke(p.insetBy(0.25), radius: radius, width: 0.5, dark ? Color(1, 1, 1, 0.08) : Color(0, 0, 0, 0.07))
    }
}

/// What is beside a sidebar in such a window, which starts below the toolbar.
public final class BelowToolbar: View {
    private let inside: View
    public init(_ inside: View) { self.inside = inside; super.init(); addSubview(inside) }
    private var top: Double { window?.isFullHeight == true ? window!.titleBarHeight : 0 }
    public override func layout() { inside.frame = Rect(0, top, bounds.width, max(0, bounds.height - top)) }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(0, 0, bounds.width, top), theme.windowBackground)
    }
}
