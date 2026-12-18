/// A rectangle that draws itself and handles events. Coordinates are in points
/// relative to the parent, with the origin at the top left.
open class View {
    public var frame: Rect {
        willSet { if newValue != frame { setNeedsDisplay() } }
        didSet { if frame != oldValue { setNeedsDisplay() } }
    }
    public private(set) var subviews: [View] = []
    public private(set) weak var superview: View?
    weak var rootHost: SurfaceHost?

    public init(frame: Rect = Rect(0, 0, 0, 0)) { self.frame = frame }

    /// What it is drawn on: its window, or a menu.
    var host: SurfaceHost? { rootHost ?? superview?.host }
    /// For views in a menu, the window the menu belongs to.
    public var window: Window? { host?.window }
    /// The window, or the part of the shell, that it is in.
    /// The window, or the part of the shell, that it is in.
    @_spi(Shell) public var base: BaseHost? { host?.base }
    public var bounds: Rect { Rect(0, 0, frame.width, frame.height) }
    public var theme: Theme { Theme.current }

    public func addSubview(_ view: View) {
        precondition(view.superview == nil, "view already has a parent")
        view.superview = self
        subviews.append(view)
        view.setNeedsDisplay()
        host?.setNeedsLayout()
    }

    /// Puts subviews into another order: from back to front, and as assistive
    /// software reads them.
    public func arrangeSubviews(_ order: [View]) {
        precondition(order.count == subviews.count && order.allSatisfy { $0.superview === self }, "not the same views")
        guard !zip(order, subviews).allSatisfy({ $0 === $1 }) else { return }
        subviews = order
        setNeedsDisplay()
    }

    public func removeFromSuperview() {
        guard let parent = superview else { return }
        setNeedsDisplay()
        host?.viewWillDisappear(self)
        parent.subviews.removeAll { $0 === self }
        superview = nil
        parent.host?.setNeedsLayout()
    }

    /// Redraws this view. Call after changing anything it draws.
    open func setNeedsDisplay() { setNeedsDisplay(bounds.insetBy(-drawingOutset)) }
    /// Redraws a part of this view.
    public func setNeedsDisplay(_ part: Rect) {
        guard let host else { return }
        var area = part
        for view in sequence(first: self, next: \.superview) {
            if view !== self, view.clipsToBounds { area = area.intersection(view.bounds) }
            area = area.offsetBy(view.frame.x, view.frame.y)
        }
        host.invalidate(area)
    }
    public func setNeedsLayout() { host?.setNeedsLayout() }
    /// Call when the caret of a `TextInputClient` moved, so that an input method
    /// shows its candidates there.
    public func caretMoved() { if isFocused { base?.textInputChanged() } }
    /// Call when `accessibility` would answer something else now.
    public func accessibilityChanged() { host?.base?.accessibilityNeedsUpdate() }
    /// Light and dark or the accent colour changed, and all is drawn again. For
    /// views that keep pictures of what they draw.
    open func themeChanged() {}

    /// Leaves out this view and everything in it.
    open var isHidden = false {
        didSet {
            guard isHidden != oldValue else { return }
            if isHidden { host?.viewWillDisappear(self) }
            setNeedsDisplay()
            setNeedsLayout()
        }
    }
    /// Only drawn over others; the mouse reaches what is below.
    var isOverlay: Bool { false }
    /// Cuts off subviews at the edge of this view.
    public var clipsToBounds = false { didSet { setNeedsDisplay() } }
    /// Of it and everything in it, from 0 to 1. The mouse does not find what cannot be seen.
    public var opacity = 1.0 { didSet { if opacity != oldValue { setNeedsDisplay() } } }
    /// The size at which everything in it fits, at a given width or at any.
    open func naturalSize(forWidth width: Double? = nil) -> Size { frame.size }

    /// Scrolls whatever is around this view until a part of it can be seen.
    public func scrollToVisible(_ r: Rect? = nil) {
        var r = r ?? bounds
        for view in sequence(first: self, next: \.superview) {
            if let scroller = view.superview?.superview as? ScrollView, scroller.document === view { scroller.scrollToVisible(r) }
            r = r.offsetBy(view.frame.x, view.frame.y)
        }
    }

    /// A scroll view around this view moved or resized.
    open func visibleAreaChanged() {}

    /// How far `draw` reaches outside the frame, for example for a focus ring.
    open var drawingOutset: Double { 0 }
    open func draw(_ canvas: Canvas) {}
    /// Place the subviews.
    open func layout() {}
    /// Heights in this view where a printed page may end, as between lines of
    /// text. Its children's edges count as well.
    open var printBreaks: [Double] { [] }
    /// Runs before each frame. Return true while an animation is in progress.
    open func animate(by dt: Double) -> Bool { false }
    /// The window became active or inactive, or gained or lost the keyboard.
    open func windowActivityChanged() {}

    // MARK: Mouse

    open var acceptsMouse: Bool { false }
    open var cursor: CursorShape { .arrow }
    /// Call when that is another one now, without the mouse moving.
    public func cursorChanged() { host?.cursorChanged(self) }
    open func mouseEntered() {}
    open func mouseExited() {}
    /// The mouse came to this view or one within it, or left all of them.
    open func mouseInside(_ isInside: Bool) {}
    open func mouseDown(_ event: MouseEvent) {}
    open func mouseDragged(_ event: MouseEvent) {}
    open func mouseUp(_ event: MouseEvent) {}
    /// The mouse moved over this view or anything in it, with no button down.
    open func mouseMoved(_ event: MouseEvent) {}
    /// Return false to leave it to the parent view. Whoever takes the beginning
    /// of a movement gets all of it.
    open func scroll(_ event: ScrollEvent) -> Bool { false }
    open func magnify(_ event: MagnifyEvent) -> Bool { false }
    /// Whether a finger that moves here drags as the mouse does, rather than scroll
    /// what is around. For sliders, dividers and drawing.
    open func takesTouchDrag(at point: Point) -> Bool { false }

    /// The menu for a click with the right button, or with two fingers.
    open func menu(for event: MouseEvent) -> Menu? { nil }

    /// The same click for a view that has to find out first what is there, and then
    /// opens a menu itself. Return false to be asked for one.
    open func contextPressed(_ event: MouseEvent) -> Bool { false }
    /// The middle button, or those at the side of a mouse.
    public enum OtherButton: Sendable { case middle, back, forward }
    /// Return false to leave it to the parent view.
    open func otherButton(_ button: OtherButton, pressed: Bool, _ event: MouseEvent) -> Bool { false }

    /// For a view with several places for text: the caret has moved, or with `isOther` it is
    /// in another one, perhaps for a password, or in none.
    @_spi(Shell) public func textInputMoved(isOther: Bool) {
        guard isFocused, let client = self as? TextInputClient else { return }
        if isOther { Application.shared.inputMethod?.kindChanged(client) } else { Application.shared.inputMethod?.update() }
    }

    // MARK: Files dropped on it

    /// Files are dragged over this view. Return what dropping them here does,
    /// or `.none` to leave them to the view around it.
    open func dropMoved(_ drop: Drop) -> Drop.Operation { .none }
    /// Whether Option and Command may turn a move into a copy and back here.
    open var dropCanCopyOrMove: Bool { false }
    /// They left again, or were dropped.
    open func dropExited() {}
    open func dropped(_ files: [String], _ drop: Drop) {}

    // MARK: Keyboard

    /// Whether Tab can reach this view.
    open var acceptsFocus: Bool { false }
    /// Whether a click also gives it the keyboard, as in a text field.
    open var takesFocusOnClick: Bool { false }
    public var isFocused: Bool { base?.focusedView === self }
    open func focusChanged() {}
    /// Tab brought the keyboard here; follows `focusChanged`.
    open func focusedByKeyboard() {}
    /// It gets all keys now, before menus and anything else.
    var recordsKeys: Bool { false }
    /// Return false to pass the key to the parent view.
    open func keyDown(_ event: KeyEvent) -> Bool { false }
    /// A key was let go. Only the view with the keyboard hears of it.
    open func keyUp(_ event: KeyEvent) {}

    /// Whether a command of the Edit menu can do something here now.
    open func canPerform(_ command: EditCommand) -> Bool { false }
    open func perform(_ command: EditCommand) {}
    /// What the menu calls it here, such as “Undo Move”, or nil for its usual name.
    open func title(of command: EditCommand) -> String? { nil }

    // MARK: Accessibility

    /// Describes this view to a screen reader. Nil for views that only arrange
    /// or decorate; what is inside them is still found.
    open var accessibility: Accessibility? { nil }
    /// A better name than the view would give itself.
    public var accessibilityLabel: String? { didSet { host?.base?.accessibilityNeedsUpdate() } }
    /// Leaves out this view and everything in it.
    public var isAccessibilityHidden = false { didSet { host?.base?.accessibilityNeedsUpdate() } }
    /// What in this view is in use, if not all of it, such as a list's selected row.
    open var accessibilityFocus: UInt64 { accessibilityID }
    /// Assistive software pressed this view.
    open func accessibilityPress() {}
    /// Assistive software moved this view one step, or to a value.
    open func accessibilityAdjust(up: Bool) {}
    open func accessibilitySet(_ value: Double) {}
    /// Assistive software asks to see more.
    open func accessibilityScroll(_ direction: AccessibilityScroll) {}
    /// Assistive software edits this view's text.
    open func accessibilityEdit(_ edit: AccessibilityTextEdit) {}

    /// Leaves room for the pieces of this view's text.
    public let accessibilityID: UInt64 = {
        lastAccessibilityID += 1 << 32
        return lastAccessibilityID
    }()
    private static nonisolated(unsafe) var lastAccessibilityID: UInt64 = 0

    // MARK: Tree

    public func convertToWindow(_ p: Point) -> Point {
        let q = Point(p.x + frame.x, p.y + frame.y)
        return superview?.convertToWindow(q) ?? q
    }
    public func convertFromWindow(_ p: Point) -> Point {
        let q = superview?.convertFromWindow(p) ?? p
        return Point(q.x - frame.x, q.y - frame.y)
    }

    func isDescendant(of view: View) -> Bool {
        sequence(first: self, next: \.superview).contains { $0 === view }
    }

    /// Pixels for each point, on the screen it is shown on.
    public var pixelScale: Double { host?.pixelScale ?? 1 }

    /// Moves edges to whole pixels, so that rectangles side by side meet exactly.
    func snapped(_ r: Rect) -> Rect {
        let scale = host?.pixelScale ?? 1, origin = convertToWindow(Point(0, 0))
        func snap(_ v: Double, _ o: Double) -> Double { ((v + o) * scale).rounded() / scale - o }
        let (left, top) = (snap(r.x, origin.x), snap(r.y, origin.y))
        return Rect(left, top, snap(r.x + r.width, origin.x) - left, snap(r.y + r.height, origin.y) - top)
    }

    func drawTree(_ canvas: Canvas, dirty: Rect) {
        guard !isHidden, opacity > 0.003 else { return }
        canvas.faded(opacity) { drawWhole(canvas, dirty: dirty) }
    }
    private func drawWhole(_ canvas: Canvas, dirty: Rect) {
        let local = dirty.offsetBy(-frame.x, -frame.y)
        canvas.translated(frame.x, frame.y) {
            if bounds.insetBy(-drawingOutset).intersects(local) { draw(canvas) }
            if clipsToBounds {
                let visible = local.intersection(bounds)
                guard !visible.isEmpty else { return }
                canvas.clipped(to: bounds) { for view in subviews { view.drawTree(canvas, dirty: visible) } }
            } else {
                for view in subviews { view.drawTree(canvas, dirty: local) }
            }
        }
    }

    /// Those that are hidden are left out.
    func forEachView(_ body: (View) -> Void) {
        guard !isHidden else { return }
        body(self)
        for view in subviews { view.forEachView(body) }
    }

    /// The front-most mouse-accepting view at a point in the parent's coordinates.
    func hitTest(_ p: Point) -> View? {
        guard !isHidden, opacity > 0.1, frame.contains(p) else { return nil }
        let local = Point(p.x - frame.x, p.y - frame.y)
        for view in subviews.reversed() {
            if let hit = view.hitTest(local) { return hit }
        }
        return acceptsMouse ? self : nil
    }

    /// The front-most view at a point, whether it accepts the mouse or not.
    func deepestView(at p: Point) -> View? {
        guard !isOverlay, !isHidden, frame.contains(p) else { return nil }
        let local = Point(p.x - frame.x, p.y - frame.y)
        return subviews.reversed().lazy.compactMap { $0.deepestView(at: local) }.first ?? self
    }
}

/// Base of interactive controls: enabled state and an animated focus ring.
open class Control: View {
    public var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled, isFocused { base?.focus(nil) }
            setNeedsDisplay()
        }
    }
    private var ring = Spring(0, response: 0.25, damping: 1)
    open var ringRadius: Double { 7 }
    /// What the focus ring goes around.
    open var ringRect: Rect { bounds }

    open override var acceptsMouse: Bool { isEnabled }
    open override var acceptsFocus: Bool { isEnabled }
    open override var drawingOutset: Double { 4 }
    open override func focusChanged() { updateRing() }
    open override func windowActivityChanged() { updateRing(); setNeedsDisplay() }

    private func updateRing() {
        ring.target = isFocused && base?.isKey == true ? 1 : 0
        setNeedsDisplay()
    }

    open override func animate(by dt: Double) -> Bool {
        guard !ring.isSettled else { return false }
        ring.advance(by: dt)
        setNeedsDisplay()
        return !ring.isSettled
    }

    /// Grows out of the control as it gains focus.
    public func drawFocusRing(_ canvas: Canvas) {
        guard ring.value > 0.001 else { return }
        let reach = 3 * ring.value
        canvas.stroke(ringRect.insetBy(-reach), radius: ringRadius + reach, width: reach,
                      theme.accent.opacity(0.5 * ring.value))
    }
}
