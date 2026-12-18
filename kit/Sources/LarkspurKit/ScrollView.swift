import Foundation

public struct Insets: Equatable, Sendable {
    public var top, left, bottom, right: Double
    public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }
    public init(_ all: Double) { self.init(top: all, left: all, bottom: all, right: all) }
}

/// Shows part of a larger view. Content follows the fingers, glides on when
/// they let go, and gives a little at its ends.
open class ScrollView: View {
    /// What is scrolled.
    public let document: View
    /// Whether the document is as wide as the view, so that only its height varies.
    public var fitsWidth = true { didSet { if fitsWidth != oldValue { setNeedsLayout() } } }
    /// Room around the document, for example below a toolbar that covers it.
    public var contentInsets = Insets() { didSet { setNeedsLayout() } }
    public var onScroll: () -> Void = {}
    /// Fills the area behind the document; none shows what is below.
    public var background: ((Theme) -> Color)? { didSet { setNeedsDisplay() } }

    /// Whether what lies behind the document is dark, if that does not follow the look.
    public var isDark: Bool? { didSet { if isDark != oldValue { barX.setNeedsDisplay(); barY.setNeedsDisplay() } } }

    private let clip = View()
    private var x = ScrollAxis(), y = ScrollAxis()
    private lazy var barX = Scroller(.horizontal, self)
    private lazy var barY = Scroller(.vertical, self)
    private var tracker = VelocityTracker()
    private enum Direction { case undecided, horizontal, vertical, free }
    private var direction = Direction.undecided
    private var travelled = Point(0, 0)
    private var lastWheel = (time: 0.0, speed: 1.0)
    private var told = Point(0, 0)
    private var wasLaidOut = false
    fileprivate var isLaidOut: Bool { wasLaidOut }

    public init(_ document: View) {
        self.document = document
        super.init()
        clip.clipsToBounds = true
        clip.addSubview(document)
        addSubview(clip)
        addSubview(barY)
        addSubview(barX)
    }

    // MARK: Position

    /// The document's point at the top left.
    public var offset: Point { Point(x.offset, y.offset) }
    /// The part of the document that can be seen.
    public var visibleRect: Rect { Rect(x.offset - contentInsets.left, y.offset - contentInsets.top, bounds.width, bounds.height) }

    public func scroll(to p: Point, animated: Bool = true) {
        if animated, host != nil {
            x.glide(to: p.x); y.glide(to: p.y)
            barX.reveal(); barY.reveal()
            setNeedsDisplay()
        } else {
            x.jump(to: p.x); y.jump(to: p.y)
            place()
        }
    }

    /// Scrolls as little as needed to show a part of the document.
    public func scrollToVisible(_ r: Rect, animated: Bool = true) {
        func nearest(_ axis: ScrollAxis, _ from: Double, _ length: Double) -> Double {
            let now = axis.destination
            if length >= axis.visible { return from }
            return min(max(now, from + length - axis.visible), from)
        }
        let to = Point(nearest(x, r.x, r.width), nearest(y, r.y, r.height))
        if to != Point(x.destination, y.destination) { scroll(to: to, animated: animated) }
    }

    open override func layout() {
        clip.frame = bounds
        let width = bounds.width - contentInsets.left - contentInsets.right
        let height = bounds.height - contentInsets.top - contentInsets.bottom
        var size = document.naturalSize(forWidth: fitsWidth ? width : nil)
        size.width = fitsWidth ? width : max(size.width, width)
        size.height = max(size.height, height)
        y.shift(by: pendingShift)
        pendingShift = 0
        // Reading starts at the right in right-to-left languages.
        let atStart = !wasLaidOut || x.offset >= x.limit
        x.setSize(content: size.width, visible: width)
        y.setSize(content: size.height, visible: height)
        if Theme.isRightToLeft, !fitsWidth, atStart { x.jump(to: x.limit) }
        if !wasLaidOut, width > 0, height > 0 {
            wasLaidOut = true
            barX.reveal(); barY.reveal()
        }
        document.frame = Rect(document.frame.x, document.frame.y, size.width, size.height)
        let thick = Scroller.thickness
        let barX = Theme.isRightToLeft ? 0 : bounds.width - thick
        barY.frame = Rect(barX, contentInsets.top, thick, height)
        self.barX.frame = Rect(Theme.isRightToLeft ? thick : 0, bounds.height - contentInsets.bottom - thick, bounds.width - thick, thick)
        place()
    }

    private var pendingShift = 0.0
    /// The document found out during layout that what is above moved.
    func shiftAfterLayout(_ distance: Double) { pendingShift += distance }
    /// The document's height changed, by `shift` of it above the visible part.
    public func documentChanged(height: Double, shift: Double) {
        guard wasLaidOut, !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        let full = max(height, y.visible)
        y.shift(by: shift)
        y.setSize(content: full, visible: y.visible)
        if document.frame.height != full { document.frame.height = full }
        place()
    }
    private var isChanging = false

    open override func draw(_ canvas: Canvas) { if let background { canvas.fill(bounds, background(theme)) } }

    private func place() {
        // Whole pixels, or text would shimmer.
        let scale = host?.pixelScale ?? 1
        let round = { (v: Double) in (v * scale).rounded() / scale }
        let at = Point(contentInsets.left - round(x.offset), contentInsets.top - round(y.offset))
        barX.update(x); barY.update(y)
        if at != Point(document.frame.x, document.frame.y) {
            document.frame.x = at.x
            document.frame.y = at.y
            host?.contentScrolled()
        }
        document.visibleAreaChanged()
        if offset != told {
            told = offset
            onScroll()
        }
    }

    open override func animate(by dt: Double) -> Bool {
        guard x.isMoving || y.isMoving else { return false }
        x.advance(by: dt); y.advance(by: dt)
        place()
        return x.isMoving || y.isMoving
    }

    /// Stops content that glides on.
    func halt() { x.halt(); y.halt() }
    var isGliding: Bool { x.isMoving || y.isMoving }


    // MARK: Input

    private func hasRoom(_ d: Point) -> Bool {
        func room(_ axis: ScrollAxis, _ d: Double) -> Bool {
            d < 0 ? axis.offset > 0.5 : d > 0 && axis.offset < axis.limit - 0.5
        }
        return abs(d.y) >= abs(d.x) ? room(y, d.y) : room(x, d.x)
    }

    open override func scroll(_ event: ScrollEvent) -> Bool {
        let d = event.delta
        switch event.phase {
        case .began, .wheel:
            let axis = abs(d.y) >= abs(d.x) ? y : x
            guard axis.canScroll, event.mayBounce || hasRoom(d) else { return false }
            if event.phase == .wheel { turnWheel(event); return true }
            x.grab(); y.grab()
            tracker.reset()
            (direction, travelled) = (.undecided, Point(0, 0))
            follow(event)
        case .changed: follow(event)
        case .ended:
            let v = tracker.velocity(at: event.time)
            x.release(velocity: direction == .vertical ? 0 : v.x)
            y.release(velocity: direction == .horizontal ? 0 : v.y)
        case .rested: halt()
        }
        setNeedsDisplay()
        return true
    }

    private func follow(_ event: ScrollEvent) {
        var d = event.delta
        tracker.add(d, at: event.time)
        // Fingers never move quite straight. Keep to one axis if they mostly do.
        travelled = Point(travelled.x + d.x, travelled.y + d.y)
        let (across, down) = (abs(travelled.x), abs(travelled.y))
        if direction == .undecided, across + down > 8 {
            direction = down > across * 1.6 ? .vertical : across > down * 1.6 ? .horizontal : .free
        }
        let vertical = direction == .vertical || direction == .undecided && down >= across
        let horizontal = direction == .horizontal || direction == .undecided && across > down
        if vertical || !x.canScroll { d.x = 0 }
        if horizontal || !y.canScroll { d.y = 0 }
        x.follow(d.x); y.follow(d.y)
        if d.x != 0 { barX.reveal() }
        if d.y != 0 { barY.reveal() }
        place()
    }

    /// One click of a wheel is a small step; turning fast covers more ground.
    private func turnWheel(_ event: ScrollEvent) {
        let pause = event.time - lastWheel.time
        let speed = pause < 0.1 ? min(5, lastWheel.speed + 0.25) : max(1, lastWheel.speed - pause * 10)
        lastWheel = (event.time, speed)
        let step = 48 * speed
        if event.delta.x != 0 { x.glide(by: event.delta.x * step); barX.reveal() }
        if event.delta.y != 0 { y.glide(by: event.delta.y * step); barY.reveal() }
        setNeedsDisplay()
    }

    open override func mouseMoved(_ event: MouseEvent) {
        for bar in [barX, barY] where bar.frame.contains(event.location) { bar.reveal() }
    }

    /// So that the keyboard can scroll text with nothing in it to select.
    open override var acceptsFocus: Bool {
        guard x.canScroll || y.canScroll else { return false }
        var found = false
        document.forEachView { if $0.acceptsFocus { found = true } }
        return !found
    }

    open override func keyDown(_ event: KeyEvent) -> Bool {
        let page = max(40, y.visible - 40), line = 40.0
        func move(_ distance: Double) -> Bool {
            guard y.canScroll else { return false }
            scroll(to: Point(x.destination, y.destination + distance))
            return true
        }
        switch (event.key, event.modifiers) {
        case (.pageDown, []), (.space, []), (.down, .option): return move(page)
        case (.pageUp, []), (.space, .shift), (.up, .option): return move(-page)
        case (.home, []), (.up, .command): return move(-.greatestFiniteMagnitude)
        case (.end, []), (.down, .command): return move(.greatestFiniteMagnitude)
        case (.down, []): return move(line)
        case (.up, []): return move(-line)
        case (.left, []) where x.canScroll: scroll(to: Point(x.destination - line, y.destination)); return true
        case (.right, []) where x.canScroll: scroll(to: Point(x.destination + line, y.destination)); return true
        default: return false
        }
    }

    // MARK: Accessibility

    open override var accessibility: Accessibility? {
        var element = Accessibility(.scrollArea)
        element.scroll = .init(x: x.offset, y: y.offset, maxX: x.limit, maxY: y.limit)
        return element
    }
    open override func accessibilityScroll(_ direction: AccessibilityScroll) {
        switch direction {
        case .up: scroll(to: Point(x.destination, y.destination - y.visible * 0.9))
        case .down: scroll(to: Point(x.destination, y.destination + y.visible * 0.9))
        case .left: scroll(to: Point(x.destination - x.visible * 0.9, y.destination))
        case .right: scroll(to: Point(x.destination + x.visible * 0.9, y.destination))
        }
    }

    fileprivate func dragged(_ axis: Scroller.Axis, to offset: Double) {
        if axis == .horizontal { x.jump(to: offset) } else { y.jump(to: offset) }
        place()
    }
    fileprivate func page(_ axis: Scroller.Axis, forward: Bool) {
        let axes = axis == .horizontal ? x : y
        let to = axes.destination + (forward ? 0.9 : -0.9) * axes.visible
        scroll(to: axis == .horizontal ? Point(to, y.destination) : Point(x.destination, to))
    }
}

/// A scroll bar that lies over the content and goes away when not in use.
final class Scroller: View {
    /// A finger on a bar that shows drags it, as the mouse does.
    override func takesTouchDrag(at point: Point) -> Bool { true }

    enum Axis { case horizontal, vertical }
    static let thickness = 15.0

    private let axis: Axis
    private unowned let owner: ScrollView
    private var state = ScrollAxis()
    private var strength = Spring(0, response: 0.25, damping: 1)
    private var width = Spring(0, response: 0.2, damping: 1)
    private var hide: EventLoop.Timer?
    private var isHovered = false
    private var grip: Double?

    init(_ axis: Axis, _ owner: ScrollView) {
        self.axis = axis; self.owner = owner
        super.init()
        isAccessibilityHidden = true
    }

    /// Shows it for a moment.
    func reveal() {
        guard state.canScroll || !owner.isLaidOut else { return }
        strength.target = 1
        hide?.cancel()
        hide = Application.shared.loop.schedule(after: 0.9) { [weak self] in self?.conceal() }
        setNeedsDisplay()
    }
    private func conceal() {
        guard !isHovered, grip == nil else { return reveal() }
        strength.target = 0
        width.target = 0
        setNeedsDisplay()
    }

    func update(_ new: ScrollAxis) {
        let before = knob
        state = new
        if knob != before { setNeedsDisplay() }
    }

    override func animate(by dt: Double) -> Bool {
        guard !strength.isSettled || !width.isSettled else { return false }
        strength.advance(by: dt); width.advance(by: dt)
        setNeedsDisplay()
        return !strength.isSettled || !width.isSettled
    }

    private var length: Double { max(0, (axis == .vertical ? bounds.height : bounds.width) - 4) }
    /// Where the knob starts and how long it is. Pulled over the end, it shrinks.
    private var knob: (at: Double, length: Double) {
        let whole = state.limit + state.visible
        guard state.canScroll, whole > 0 else { return (0, 0) }
        let over = max(0, -state.offset, state.offset - state.limit)
        let size = max(24, length * state.visible / whole)
        let shown = max(8, size * (1 - over / max(1, state.visible) * 2))
        let part = max(0, min(1, state.offset / state.limit))
        return (2 + (length - size) * part + (state.offset > state.limit ? size - shown : 0), shown)
    }

    override var acceptsMouse: Bool { state.canScroll && strength.target > 0 }
    override func mouseEntered() { isHovered = true; width.target = 1; reveal() }
    override func mouseExited() { isHovered = false; reveal() }

    private func along(_ p: Point) -> Double { axis == .vertical ? p.y : p.x }
    override func mouseDown(_ event: MouseEvent) {
        let at = along(event.location), knob = knob
        if at >= knob.at, at < knob.at + knob.length { grip = at - knob.at } else { owner.page(axis, forward: at > knob.at) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let grip else { return }
        let room = length - knob.length
        guard room > 0 else { return }
        owner.dragged(axis, to: (along(event.location) - grip - 2) / room * state.limit)
        reveal()
    }
    override func mouseUp(_ event: MouseEvent) { grip = nil; reveal() }

    override func draw(_ canvas: Canvas) {
        guard strength.value > 0.005, state.canScroll else { return }
        let dark = owner.isDark ?? (Theme.appearance == .dark), ink = dark ? Color(1, 1, 1) : Color(0, 0, 0)
        let wide = 7 + 4 * width.value, knob = knob
        func bar(_ at: Double, _ length: Double, _ thick: Double, _ inset: Double) -> Rect {
            if axis == .horizontal { return Rect(at, bounds.height - thick - inset, length, thick) }
            return Rect(Theme.isRightToLeft ? inset : bounds.width - thick - inset, at, thick, length)
        }
        if width.value > 0.01 {
            canvas.fill(bounds, ink.opacity(0.05 * width.value * strength.value))
        }
        canvas.fill(bar(knob.at, knob.length, wide, 2), radius: wide / 2, ink.opacity((grip == nil ? 0.42 : 0.58) * strength.value))
    }
}
