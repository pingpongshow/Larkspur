import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// The LarkspurKit view behind each NSView: it draws the NSView, and passes on what happens to it.
final class ViewHost: View {
    unowned(unsafe) let owner: NSView
    init(_ owner: NSView) { self.owner = owner; super.init() }

    override func draw(_ canvas: Canvas) { owner.drawInHost(canvas) }
    override func layout() { owner.hostLayout() }
    override var acceptsMouse: Bool { true }
    override var cursor: CursorShape { owner.window?.cursorShape ?? .arrow }
    override func mouseDown(_ e: MouseEvent) { owner.window?.hostMouse(.down, e, self) }
    override func mouseDragged(_ e: MouseEvent) { owner.window?.hostMouse(.dragged, e, self) }
    override func mouseUp(_ e: MouseEvent) { owner.window?.hostMouse(.up, e, self) }
    override func mouseMoved(_ e: MouseEvent) { owner.window?.hostMouse(.moved, e, self) }
    override func mouseExited() { owner.window?.hostMouseLeft() }
    override func contextPressed(_ e: MouseEvent) -> Bool { owner.window?.hostMouse(.context, e, self); return true }
    override func otherButton(_ button: OtherButton, pressed: Bool, _ e: MouseEvent) -> Bool {
        owner.window?.hostMouse(pressed ? .otherDown : .otherUp, e, self); return true
    }
    override func scroll(_ e: ScrollEvent) -> Bool {
        guard let window = owner.window else { return false }
        let event = NSEvent(type: .scrollWheel, location: window.windowPoint(convertToWindow(e.location)), modifiers: .init(e.modifiers), window: window,
                            scroll: (CGFloat(-e.delta.x), CGFloat(-e.delta.y), e.phase != .wheel,
                                     e.phase == .began ? .began : e.phase == .ended ? .ended : e.phase == .changed ? .changed : .none, .none))
        guard let monitored = NSEvent.monitored(event) else { return true }
        NSResponder.unhandled = false
        owner.scrollWheel(with: monitored)
        return !NSResponder.unhandled
    }
    override func magnify(_ e: MagnifyEvent) -> Bool {
        guard let window = owner.window else { return false }
        let event = NSEvent(type: .magnify, location: window.windowPoint(convertToWindow(e.location)), modifiers: [], window: window, magnification: CGFloat(e.scale - 1))
        NSResponder.unhandled = false
        owner.magnify(with: event)
        return !NSResponder.unhandled
    }
    override var acceptsFocus: Bool { owner.acceptsFirstResponder }
    override var takesFocusOnClick: Bool { false }
    override func focusChanged() { owner.window?.hostFocusChanged(self) }
    override func keyDown(_ e: KeyEvent) -> Bool {
        // Only the host nearest to what has the keyboard asks AppKit, so the event goes there once.
        guard let window = owner.window, let focused = base?.focusedView else { return false }
        var near: View? = focused
        while let v = near, !(v is ViewHost) { near = v.superview }
        guard near === self else { return false }
        return window.dispatchKey(e, down: true)
    }
    override func keyUp(_ e: KeyEvent) { _ = owner.window?.dispatchKey(e, down: false) }
    override func canPerform(_ command: EditCommand) -> Bool { owner.window?.canPerform(command) ?? false }
    override func perform(_ command: EditCommand) { owner.window?.perform(command) }
    override func themeChanged() { owner.appearanceChanged() }
    override func windowActivityChanged() { owner.windowActivityChanged() }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { owner.dropMoved(drop) }
    override var dropCanCopyOrMove: Bool { true }
    override func dropExited() { owner.dropExited() }
    override func dropped(_ files: [String], _ drop: Drop) { owner.dropped(files, drop) }
    override var accessibility: Accessibility? { owner.hostAccessibility }
}

open class NSView: NSResponder, NSUserInterfaceItemIdentification, NSAppearanceCustomization, LayoutItem, NSAnimatablePropertyContainer {
    public struct AutoresizingMask: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let none: AutoresizingMask = [], minXMargin = AutoresizingMask(rawValue: 1), width = AutoresizingMask(rawValue: 2)
        public static let maxXMargin = AutoresizingMask(rawValue: 4), minYMargin = AutoresizingMask(rawValue: 8), height = AutoresizingMask(rawValue: 16)
        public static let maxYMargin = AutoresizingMask(rawValue: 32)
    }
    public enum LayerContentsRedrawPolicy: Int, Sendable { case never, onSetNeedsDisplay, duringViewResize, beforeViewResize, crossfade }
    public enum LayerContentsPlacement: Int, Sendable { case scaleAxesIndependently, scaleProportionallyToFit, scaleProportionallyToFill, center, top, topRight, right, bottomRight, bottom, bottomLeft, left, topLeft }
    public static let noIntrinsicMetric: CGFloat = -1
    public typealias ToolTipTag = Int

    lazy var host = ViewHost(self)
    /// What has the keyboard in Larkspur while this view is the first responder.
    var kitFocusTarget: View { host }
    /// What becomes the first responder when Larkspur gives this view the keyboard.
    var firstResponderTarget: NSResponder { self }
    let layoutVars = LayoutVars("view")
    var layoutOwner: NSView? { self }

    open var identifier: NSUserInterfaceItemIdentifier?
    open var tag: Int { -1 }
    public private(set) weak var superview: NSView?
    private var _subviews: [NSView] = []
    weak var _window: NSWindow?
    open var window: NSWindow? { _window }

    private var _frame: NSRect
    private var _bounds: NSRect

    public init(frame: NSRect) {
        _frame = frame
        _bounds = NSRect(origin: .zero, size: frame.size)
        super.init()
        Startup.once()
        syncHostFrame()
    }
    public convenience override init() { self.init(frame: .zero) }
    public required init?(coder: NSCoder) {
        _frame = .zero; _bounds = .zero
        super.init(coder: coder)
        Startup.once()
    }

    // MARK: Geometry

    open var frame: NSRect {
        get { _frame }
        set {
            let old = _frame
            guard newValue != old else { return }
            _frame = newValue
            if old.size != newValue.size {
                _bounds.size = newValue.size
                resizeSubviews(withOldSize: old.size)
                if postsFrameChangedNotifications { NotificationCenter.default.post(name: NSView.frameDidChangeNotification, object: self) }
                if !inLayoutPass { needsLayout = true }
                setNeedsDisplay(bounds)
                for t in trackingAreasList { t.viewResized() }
            } else if postsFrameChangedNotifications {
                NotificationCenter.default.post(name: NSView.frameDidChangeNotification, object: self)
            }
            syncHostFrame()
            if !isFlipped, old.size.height != newValue.size.height { for s in _subviews { s.syncHostFrame() } }
        }
    }
    open var bounds: NSRect {
        get { _bounds }
        set {
            guard newValue != _bounds else { return }
            _bounds = newValue
            for s in _subviews { s.syncHostFrame() }
            setNeedsDisplay(bounds)
            if postsBoundsChangedNotifications { NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: self) }
        }
    }
    open func setFrameOrigin(_ p: NSPoint) { frame.origin = p }
    open func setFrameSize(_ s: NSSize) { frame.size = s }
    open func setBoundsOrigin(_ p: NSPoint) { bounds.origin = p }
    open func setBoundsSize(_ s: NSSize) { bounds.size = s }
    open var frameRotation: CGFloat = 0
    open var frameCenterRotation: CGFloat = 0
    open var boundsRotation: CGFloat = 0
    open func translateOrigin(to p: NSPoint) { bounds.origin = NSPoint(x: bounds.minX - p.x, y: bounds.minY - p.y) }
    open func scaleUnitSquare(to size: NSSize) {}
    open func rotate(byDegrees angle: CGFloat) {}
    open var postsFrameChangedNotifications = true
    open var postsBoundsChangedNotifications = true
    public static let frameDidChangeNotification = Notification.Name("NSViewFrameDidChangeNotification")
    public static let boundsDidChangeNotification = Notification.Name("NSViewBoundsDidChangeNotification")
    public static let globalFrameDidChangeNotification = Notification.Name("NSViewGlobalFrameDidChangeNotification")
    var inLayoutPass = false

    open var isFlipped: Bool { false }
    open var isOpaque: Bool { false }
    open var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    open func alignmentRect(forFrame frame: NSRect) -> NSRect { frame }
    open func frame(forAlignmentRect rect: NSRect) -> NSRect { rect }
    open var baselineOffsetFromBottom: CGFloat { 0 }
    open var firstBaselineOffsetFromTop: CGFloat { 0 }
    open var lastBaselineOffsetFromBottom: CGFloat { baselineOffsetFromBottom }
    open var visibleRect: NSRect {
        guard let sup = superview else { return bounds }
        let r = convert(sup.visibleRect, from: sup).intersection(bounds)
        return r.isNull ? .zero : r
    }
    /// The host's place in its parent, from this view's frame.
    func syncHostFrame() {
        guard let sup = superview else { host.frame = Rect(0, 0, Double(_frame.width), Double(_frame.height)); return }
        let b = sup.bounds
        let y = sup.isFlipped ? _frame.minY - b.minY : b.maxY - _frame.maxY
        host.frame = Rect(Double(_frame.minX - b.minX), Double(y), Double(_frame.width), Double(_frame.height))
    }
    /// Where the layout engine puts the bounds' origin, in its coordinates.
    var layoutOrigin: CGPoint { CGPoint(x: layoutVars.x.value, y: layoutVars.y.value) }

    // MARK: The tree

    open var subviews: [NSView] {
        get { _subviews }
        set {
            for v in _subviews where !newValue.contains(where: { $0 === v }) { v.removeFromSuperview() }
            for v in newValue where v.superview !== self { addSubview(v) }
            _subviews = newValue
            host.arrangeSubviews(newValue.map(\.host) + host.subviews.filter { h in !(h is ViewHost) || !newValue.contains { $0.host === h } })
        }
    }
    open func addSubview(_ view: NSView) { addSubview(view, positioned: .above, relativeTo: nil) }
    open func addSubview(_ view: NSView, positioned place: NSWindow.OrderingMode, relativeTo other: NSView?) {
        if view.superview === self { view.detach(notify: false) } else { view.removeFromSuperview() }
        view.viewWillMove(toSuperview: self)
        if view._window !== _window { view.propagateWillMove(toWindow: _window) }
        var index = _subviews.count
        if let other, let i = _subviews.firstIndex(where: { $0 === other }) { index = place == .below ? i : i + 1 }
        else if place == .below { index = 0 }
        _subviews.insert(view, at: index)
        view.superview = self
        view.nextResponder = self
        // Kit controls behind this view stay at the back.
        let hosts = _subviews.map { $0.host as View }
        host.addSubview(view.host)
        host.arrangeSubviews(host.subviews.filter { h in !hosts.contains { $0 === h } } + hosts)
        view.syncHostFrame()
        let movedWindow = view._window !== _window
        if movedWindow { view.propagateDidMove(toWindow: _window) }
        view.viewDidMoveToSuperview()
        didAddSubview(view)
        constraintsChanged()
        needsLayout = true
    }
    open func removeFromSuperview() { detach(notify: true) }
    open func removeFromSuperviewWithoutNeedingDisplay() { removeFromSuperview() }
    private func detach(notify: Bool) {
        guard let sup = superview else { return }
        sup.willRemoveSubview(self)
        if notify { viewWillMove(toSuperview: nil); if _window != nil { propagateWillMove(toWindow: nil) } }
        if let w = _window, let r = w.firstResponder as? NSView, r === self || r.isDescendant(of: self) { _ = w.makeFirstResponder(nil) }
        // Constraints that tie this view to views outside it go with it.
        var s: NSView? = sup
        while let a = s {
            for c in a.constraints where (c.firstItem as? LayoutItem)?.layoutOwner?.isDescendant(of: self) == true || (c.secondItem as? LayoutItem)?.layoutOwner?.isDescendant(of: self) == true {
                a.removeConstraint(c)
            }
            s = a.superview
        }
        sup._subviews.removeAll { $0 === self }
        host.removeFromSuperview()
        superview = nil
        nextResponder = nil
        sup.constraintsChanged()
        sup.needsLayout = true
        if notify { if _window != nil { propagateDidMove(toWindow: nil) }; viewDidMoveToSuperview() }
    }
    open func replaceSubview(_ old: NSView, with new: NSView) {
        guard let i = _subviews.firstIndex(where: { $0 === old }) else { return }
        let next = i > 0 ? _subviews[i - 1] : nil
        old.removeFromSuperview()
        if let next { addSubview(new, positioned: .above, relativeTo: next) } else { addSubview(new, positioned: .below, relativeTo: nil) }
    }
    open func sortSubviews(_ compare: (NSView, NSView) -> ComparisonResult) {
        subviews = _subviews.sorted { compare($0, $1) == .orderedAscending }
    }
    open func isDescendant(of view: NSView) -> Bool {
        var v: NSView? = self
        while let c = v { if c === view { return true }; v = c.superview }
        return false
    }
    open func ancestorShared(with view: NSView) -> NSView? {
        var v: NSView? = self
        while let c = v { if view.isDescendant(of: c) { return c }; v = c.superview }
        return nil
    }
    open func viewWithTag(_ tag: Int) -> NSView? {
        if self.tag == tag { return self }
        for s in _subviews { if let found = s.viewWithTag(tag) { return found } }
        return nil
    }
    open var enclosingScrollView: NSScrollView? {
        var v = superview
        while let c = v { if let s = c as? NSScrollView { return s }; v = c.superview }
        return nil
    }
    open var opaqueAncestor: NSView? { var v: NSView? = self; while let c = v { if c.isOpaque { return c }; v = c.superview }; return nil }
    open var enclosingMenuItem: NSMenuItem? { nil }

    func propagateWillMove(toWindow w: NSWindow?) { viewWillMove(toWindow: w); for s in _subviews { s.propagateWillMove(toWindow: w) } }
    func propagateDidMove(toWindow w: NSWindow?) {
        _window = w
        viewDidMoveToWindow()
        if w != nil { updateTrackingAreas() }
        for s in _subviews { s.propagateDidMove(toWindow: w) }
    }
    open func viewWillMove(toWindow newWindow: NSWindow?) {}
    open func viewDidMoveToWindow() {}
    open func viewWillMove(toSuperview newSuperview: NSView?) {}
    open func viewDidMoveToSuperview() {}
    open func didAddSubview(_ subview: NSView) {}
    open func willRemoveSubview(_ subview: NSView) {}
    open func viewDidHide() {}
    open func viewDidUnhide() {}
    open func viewDidChangeBackingProperties() {}
    open func viewDidChangeEffectiveAppearance() {}
    open func viewWillStartLiveResize() {}
    open func viewDidEndLiveResize() {}
    open var inLiveResize: Bool { false }
    open var preservesContentDuringLiveResize: Bool { false }
    func windowActivityChanged() {}
    func appearanceChanged() { viewDidChangeEffectiveAppearance(); needsDisplay = true }

    // MARK: Resizing by the autoresizing mask

    open var autoresizesSubviews = true
    open var autoresizingMask: AutoresizingMask = [] { didSet { if autoresizingMask != oldValue { superview?.constraintsChanged() } } }
    open func resizeSubviews(withOldSize old: NSSize) {
        guard autoresizesSubviews else { return }
        for s in _subviews where s.translatesAutoresizingMaskIntoConstraints { s.resize(withOldSuperviewSize: old) }
    }
    open func resize(withOldSuperviewSize old: NSSize) {
        guard let sup = superview else { return }
        let new = sup.bounds.size
        var f = frame
        func spread(_ delta: CGFloat, _ lo: Bool, _ mid: Bool, _ hi: Bool, _ start: inout CGFloat, _ length: inout CGFloat, _ whole: CGFloat) {
            let parts = [lo, mid, hi].filter { $0 }.count
            guard parts > 0, delta != 0 else { return }
            // Shared in proportion to the sizes, as AppKit does.
            let sizes = (lo ? start : 0) + (mid ? length : 0) + (hi ? whole - start - length : 0)
            func share(_ part: CGFloat) -> CGFloat { sizes > 0 ? delta * part / sizes : delta / CGFloat(parts) }
            let dLo = lo ? share(start) : 0, dMid = mid ? share(length) : 0
            start += dLo
            length += dMid
        }
        let m = autoresizingMask
        var x = f.minX, w = f.width
        spread(new.width - old.width, m.contains(.minXMargin), m.contains(.width), m.contains(.maxXMargin), &x, &w, old.width)
        var y = f.minY, h = f.height
        if sup.isFlipped {
            spread(new.height - old.height, m.contains(.maxYMargin), m.contains(.height), m.contains(.minYMargin), &y, &h, old.height)
        } else {
            spread(new.height - old.height, m.contains(.minYMargin), m.contains(.height), m.contains(.maxYMargin), &y, &h, old.height)
        }
        f = NSRect(x: x, y: y, width: max(0, w), height: max(0, h))
        frame = f
    }

    // MARK: Showing

    open var isHidden = false {
        didSet {
            guard isHidden != oldValue else { return }
            host.isHidden = isHidden
            if isHidden, let w = _window, let r = w.firstResponder as? NSView, r.isDescendant(of: self) { _ = w.makeFirstResponder(nil) }
            isHidden ? viewDidHide() : viewDidUnhide()
            superview?.constraintsChanged()
            superview?.needsLayout = true
        }
    }
    open var isHiddenOrHasHiddenAncestor: Bool { var v: NSView? = self; while let c = v { if c.isHidden { return true }; v = c.superview }; return false }
    var isHiddenOrCollapsedForLayout: Bool { isHidden && !(superview is NSStackView && (superview as! NSStackView).detachesHiddenViews == false) }
    open var alphaValue: CGFloat = 1 { didSet { updateHostOpacity() } }
    func updateHostOpacity() { host.opacity = Double(alphaValue * CGFloat(layer?.opacity ?? 1)) }
    open var shadow: NSShadow? { didSet { needsDisplay = true } }
    open var toolTip: String? { didSet { host.accessibilityLabel = host.accessibilityLabel } }
    open var focusRingType = NSFocusRingType.default
    open var focusRingMaskBounds: NSRect { bounds }
    open func drawFocusRingMask() { NSBezierPath(rect: bounds).fill() }
    open func noteFocusRingMaskChanged() { needsDisplay = true }
    open var canDrawConcurrently = false
    open var canDrawSubviewsIntoLayer = false
    open var clipsToBounds = false { didSet { host.clipsToBounds = clipsToBounds } }
    open var allowsVibrancy: Bool { false }
    open var mouseDownCanMoveWindow: Bool { isOpaque == false }
    open var needsPanelToBecomeKey: Bool { false }
    open var userInterfaceLayoutDirection = NSUserInterfaceLayoutDirection.leftToRight
    open var compositingFilter: Any?
    open var contentFilters: [Any] = []
    open var backgroundFilters: [Any] = []
    open var allowedTouchTypes: NSTouch.TouchTypeMask = []
    open var wantsRestingTouches = false
    open var pressureConfiguration: Any?
    open var isInFullScreenMode: Bool { false }

    // MARK: Layers

    open var wantsLayer = false { didSet { if wantsLayer, _layer == nil { _layer = makeBackingLayer(); observe(_layer) } } }
    private var _layer: CALayer?
    open var layer: CALayer? {
        get { _layer }
        set { _layer = newValue; observe(newValue); needsDisplay = true }
    }
    private func observe(_ layer: CALayer?) {
        layer?.changed = { [weak self] in self?.updateHostOpacity(); self?.host.clipsToBounds = (self?.layer?.masksToBounds ?? false) || (self?.clipsToBounds ?? false); self?.needsDisplay = true }
    }
    open func makeBackingLayer() -> CALayer { CALayer() }
    open var wantsUpdateLayer: Bool { false }
    open func updateLayer() {}
    open var layerContentsRedrawPolicy = LayerContentsRedrawPolicy.duringViewResize
    open var layerContentsPlacement = LayerContentsPlacement.scaleAxesIndependently
    open var layerUsesCoreImageFilters = false

    // MARK: Drawing

    open var needsDisplay: Bool {
        get { needsDisplayFlag }
        set { needsDisplayFlag = newValue; if newValue { host.setNeedsDisplay() } }
    }
    private var needsDisplayFlag = false
    open func setNeedsDisplay(_ rect: NSRect) { needsDisplay = true }
    open func setKeyboardFocusRingNeedsDisplay(_ rect: NSRect) { needsDisplay = true }
    open func display() { needsDisplay = true }
    open func displayIfNeeded() {}
    open func displayIfNeededIgnoringOpacity() {}
    open func display(_ rect: NSRect) { needsDisplay = true }
    open func displayIgnoringOpacity(_ rect: NSRect) { needsDisplay = true }
    open func viewWillDraw() {}
    open func draw(_ dirtyRect: NSRect) {}
    open func lockFocus() {}
    open func unlockFocus() {}
    open func lockFocusIfCanDraw() -> Bool { false }
    open var canDraw: Bool { _window != nil }
    open func getRectsBeingDrawn(_ rects: UnsafeMutablePointer<UnsafePointer<NSRect>>?, count: UnsafeMutablePointer<Int>?) { count?.pointee = 0 }
    open func needsToDraw(_ rect: NSRect) -> Bool { true }
    open var wantsDefaultClipping: Bool { true }
    open var preparedContentRect = NSRect.zero
    open func prepareContent(in rect: NSRect) { preparedContentRect = rect }

    /// The transform from this view's bounds to its host's coordinates.
    var hostTransform: CGAffineTransform {
        let b = bounds
        return isFlipped ? CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: -b.minX, ty: -b.minY) : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -b.minX, ty: b.maxY)
    }
    func context(for canvas: Canvas) -> NSGraphicsContext {
        let cg = CGContext(backend: KitBackend(canvas), base: hostTransform, size: bounds.size)
        return NSGraphicsContext(cgContext: cg, flipped: isFlipped)
    }
    func drawInHost(_ canvas: Canvas) {
        needsDisplayFlag = false
        viewWillDraw()
        let context = context(for: canvas)
        context.making {
            if let layer {
                drawLayer(layer, context)
                if wantsUpdateLayer { updateLayer() }
            }
            if let shadow { shadow.set() }
            if !wantsUpdateLayer || layer == nil { draw(bounds) }
            if let w = _window, w.firstResponder === self, focusRingType != .none, showsFocusRing {
                NSGraphicsContext.saveGraphicsState()
                NSColor.keyboardFocusIndicatorColor.setStroke()
                let ring = NSBezierPath(roundedRect: focusRingMaskBounds.insetBy(dx: -1.5, dy: -1.5), xRadius: 4, yRadius: 4)
                ring.lineWidth = 3
                ring.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }
    var showsFocusRing: Bool { false }
    private func drawLayer(_ layer: CALayer, _ g: NSGraphicsContext) {
        let c = g.cgContext
        let r = bounds
        if layer.shadowOpacity > 0, let color = layer.shadowColor {
            c.saveGState()
            c.setShadow(offset: layer.shadowOffset, blur: layer.shadowRadius, color: color.copy(alpha: color.alpha * CGFloat(layer.shadowOpacity)))
        }
        if let bg = layer.backgroundColor {
            c.setFillColor(bg)
            if layer.cornerRadius > 0 { c.addPath(CGPath(roundedRect: r, cornerWidth: layer.cornerRadius, cornerHeight: layer.cornerRadius, transform: nil)); c.fillPath() } else { c.fill(r) }
        }
        if layer.shadowOpacity > 0, layer.shadowColor != nil { c.restoreGState() }
        if let contents = layer.contents {
            let image: CGImage? = (contents as? NSImage)?.cgImage ?? (contents as! AnyObject as? CGImage)
            if let image {
                let size = CGSize(width: image.width, height: image.height)
                c.draw(image, in: Self.place(size, in: r, layer.contentsGravity))
            }
        }
        if layer.borderWidth > 0, let border = layer.borderColor {
            c.setStrokeColor(border)
            c.setLineWidth(layer.borderWidth)
            let inset = r.insetBy(dx: layer.borderWidth / 2, dy: layer.borderWidth / 2)
            c.addPath(CGPath(roundedRect: inset, cornerWidth: max(0, layer.cornerRadius - layer.borderWidth / 2), cornerHeight: max(0, layer.cornerRadius - layer.borderWidth / 2), transform: nil))
            c.strokePath()
        }
    }
    static func place(_ size: CGSize, in r: CGRect, _ gravity: CALayerContentsGravity) -> CGRect {
        guard size.width > 0, size.height > 0 else { return r }
        switch gravity {
        case .resizeAspect:
            let s = min(r.width / size.width, r.height / size.height)
            return CGRect(x: r.midX - size.width * s / 2, y: r.midY - size.height * s / 2, width: size.width * s, height: size.height * s)
        case .resizeAspectFill:
            let s = max(r.width / size.width, r.height / size.height)
            return CGRect(x: r.midX - size.width * s / 2, y: r.midY - size.height * s / 2, width: size.width * s, height: size.height * s)
        case .center: return CGRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height)
        default: return r
        }
    }

    /// The view drawn into pixels, as for a drag image or a snapshot.
    open func bitmapImageRepForCachingDisplay(in rect: NSRect) -> NSBitmapImageRep? {
        guard let image = Drawing.render(width: max(1, Int(rect.width * 2)), height: max(1, Int(rect.height * 2)), { canvas in
            canvas.scaled(2, around: Point(0, 0)) { self.drawContent(canvas, rect) }
        }) else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = rect.size
        return rep
    }
    open func cacheDisplay(in rect: NSRect, to rep: NSBitmapImageRep) {
        if let made = bitmapImageRepForCachingDisplay(in: rect) { rep.cgImage = made.cgImage }
    }
    /// The part `rect` of the view, in its own coordinates, drawn with its top left at the canvas's origin.
    func drawContent(_ canvas: Canvas, _ rect: NSRect) {
        let host = rectToHost(rect)
        canvas.translated(-host.x, -host.y) { self.drawTree(canvas) }
    }
    /// This view and those in it, drawn into a canvas in its host's coordinates.
    func drawTree(_ canvas: Canvas) { host.drawSnapshot(canvas) }
    func drawForPrinting(_ canvas: Canvas, _ rect: NSRect) { drawContent(canvas, rect) }
    open func dataWithPDF(inside rect: NSRect) -> Data {
        guard let maker = PDFMaker(title: window?.title ?? "") else { return Data() }
        maker.page(Size(Double(rect.width), Double(rect.height))) { canvas in self.drawContent(canvas, rect) }
        return maker.finish() ?? Data()
    }
    open func dataWithEPS(inside rect: NSRect) -> Data { Data() }
    open func print(_ sender: Any?) { NSPrintOperation(view: self).run() }
    // Views that print in pages of their own say so with these.
    open func knowsPageRange(_ range: NSRangePointer) -> Bool { false }
    open func rectForPage(_ page: Int) -> NSRect { bounds }
    open var pageHeader: NSAttributedString { NSAttributedString(string: "") }
    open var pageFooter: NSAttributedString { NSAttributedString(string: "") }
    open func beginDocument() {}
    open func endDocument() {}

    // MARK: Coordinates

    /// A point in this view, from a point in its host's coordinates.
    func pointFromHost(_ p: Point) -> NSPoint {
        let b = bounds
        return isFlipped ? NSPoint(x: CGFloat(p.x) + b.minX, y: CGFloat(p.y) + b.minY) : NSPoint(x: CGFloat(p.x) + b.minX, y: b.maxY - CGFloat(p.y))
    }
    func pointToHost(_ p: NSPoint) -> Point {
        let b = bounds
        return isFlipped ? Point(Double(p.x - b.minX), Double(p.y - b.minY)) : Point(Double(p.x - b.minX), Double(b.maxY - p.y))
    }
    func rectToHost(_ r: NSRect) -> Rect {
        let a = pointToHost(NSPoint(x: r.minX, y: r.minY)), b = pointToHost(NSPoint(x: r.maxX, y: r.maxY))
        return Rect(min(a.x, b.x), min(a.y, b.y), abs(b.x - a.x), abs(b.y - a.y))
    }
    func rectFromHost(_ r: Rect) -> NSRect {
        let a = pointFromHost(Point(r.x, r.y)), b = pointFromHost(Point(r.x + r.width, r.y + r.height))
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
    /// A point in the window's content, top left first, from this view.
    func toWindowContent(_ p: NSPoint) -> Point { host.convertToWindow(pointToHost(p)) }
    func fromWindowContent(_ p: Point) -> NSPoint { pointFromHost(host.convertFromWindow(p)) }

    open func convert(_ point: NSPoint, from view: NSView?) -> NSPoint {
        guard let view else {
            guard let w = window ?? rootWindowFallback else { return point }
            return fromWindowContent(w.contentPoint(point))
        }
        if view === self { return point }
        if host.base != nil, host.base === view.host.base { return fromWindowContent(view.toWindowContent(point)) }
        return pointFromHost(Self.convertDetached(view.pointToHost(point), from: view.host, to: host))
    }
    open func convert(_ point: NSPoint, to view: NSView?) -> NSPoint {
        guard let view else {
            guard let w = window ?? rootWindowFallback else { return point }
            return w.windowPoint(toWindowContent(point))
        }
        return view.convert(point, from: self)
    }
    open func convert(_ size: NSSize, from view: NSView?) -> NSSize { size }
    open func convert(_ size: NSSize, to view: NSView?) -> NSSize { size }
    open func convert(_ rect: NSRect, from view: NSView?) -> NSRect {
        let a = convert(NSPoint(x: rect.minX, y: rect.minY), from: view), b = convert(NSPoint(x: rect.maxX, y: rect.maxY), from: view)
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
    open func convert(_ rect: NSRect, to view: NSView?) -> NSRect {
        let a = convert(NSPoint(x: rect.minX, y: rect.minY), to: view), b = convert(NSPoint(x: rect.maxX, y: rect.maxY), to: view)
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
    private var rootWindowFallback: NSWindow? { nil }
    /// Between views not yet in a window: through the hosts' frames.
    static func convertDetached(_ p: Point, from: View, to: View) -> Point {
        func toRoot(_ v: View, _ p: Point) -> Point { var q = p; var c: View? = v; while let cur = c, let sup = cur.superview { q = Point(q.x + cur.frame.x, q.y + cur.frame.y); c = sup }; return q }
        let a = toRoot(from, p), zero = toRoot(to, Point(0, 0))
        return Point(a.x - zero.x, a.y - zero.y)
    }
    open func convertToBacking(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x * backingScale, y: p.y * backingScale) }
    open func convertFromBacking(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x / backingScale, y: p.y / backingScale) }
    open func convertToBacking(_ s: NSSize) -> NSSize { NSSize(width: s.width * backingScale, height: s.height * backingScale) }
    open func convertFromBacking(_ s: NSSize) -> NSSize { NSSize(width: s.width / backingScale, height: s.height / backingScale) }
    open func convertToBacking(_ r: NSRect) -> NSRect { NSRect(origin: convertToBacking(r.origin), size: convertToBacking(r.size)) }
    open func convertFromBacking(_ r: NSRect) -> NSRect { NSRect(origin: convertFromBacking(r.origin), size: convertFromBacking(r.size)) }
    open func backingAlignedRect(_ r: NSRect, options: AlignmentOptions) -> NSRect {
        NSRect(x: r.minX.rounded(), y: r.minY.rounded(), width: r.width.rounded(), height: r.height.rounded())
    }
    public struct AlignmentOptions: OptionSet, Sendable { public let rawValue: UInt64; public init(rawValue: UInt64) { self.rawValue = rawValue }
        public static let alignAllEdgesNearest = AlignmentOptions(rawValue: 0xF00), alignAllEdgesInward = AlignmentOptions(rawValue: 1), alignAllEdgesOutward = AlignmentOptions(rawValue: 2) }
    var backingScale: CGFloat { CGFloat(host.pixelScale) }
    open func centerScanRect(_ r: NSRect) -> NSRect { backingAlignedRect(r, options: .alignAllEdgesNearest) }
    open func convertToLayer(_ p: NSPoint) -> NSPoint { p }
    open func convertFromLayer(_ p: NSPoint) -> NSPoint { p }

    // MARK: Events

    /// The deepest view at a point in the superview's coordinates.
    open func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        for s in _subviews.reversed() {
            if let hit = s.hitTest(local) { return hit }
        }
        return self
    }
    open func mouse(_ point: NSPoint, in rect: NSRect) -> Bool { rect.contains(point) }
    open func isMousePoint(_ point: NSPoint, in rect: NSRect) -> Bool { rect.contains(point) }
    open func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    open func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { false }
    open override func scrollWheel(with event: NSEvent) { NSResponder.unhandled = true }
    open override func magnify(with event: NSEvent) { NSResponder.unhandled = true }
    open override func menu(for event: NSEvent) -> NSMenu? { menu ?? (type(of: self).defaultMenu) }
    open class var defaultMenu: NSMenu? { nil }
    open func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {}
    open func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {}
    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        for s in _subviews where !s.isHidden { if s.performKeyEquivalent(with: event) { return true } }
        return false
    }
    open var canBecomeKeyView: Bool { acceptsFirstResponder && !isHiddenOrHasHiddenAncestor }
    open var nextKeyView: NSView?
    open var previousKeyView: NSView? { nil }
    open var nextValidKeyView: NSView? { nextKeyView }
    open var previousValidKeyView: NSView? { nil }
    open override var acceptsFirstResponder: Bool { false }
    open var allowsVibrancy_: Bool { false }
    /// Whether the window gives this view mouse-moved events.
    open override func mouseDown(with event: NSEvent) {
        if let m = menu, event.modifierFlags.contains(.control) { NSMenu.popUpContextMenu(m, with: event, for: self); return }
        super.mouseDown(with: event)
    }
    open override func rightMouseDown(with event: NSEvent) {
        if let m = menu(for: event) {
            willOpenMenu(m, with: event)
            NSMenu.popUpContextMenu(m, with: event, for: self)
            return
        }
        super.rightMouseDown(with: event)
    }

    // MARK: Tracking areas and cursors

    var trackingAreasList: [NSTrackingArea] = []
    open var trackingAreas: [NSTrackingArea] { trackingAreasList }
    open func addTrackingArea(_ area: NSTrackingArea) { area.view = self; trackingAreasList.append(area) }
    open func removeTrackingArea(_ area: NSTrackingArea) { trackingAreasList.removeAll { $0 === area } }
    open func updateTrackingAreas() {}
    open func addTrackingRect(_ rect: NSRect, owner: Any, userData: UnsafeMutableRawPointer?, assumeInside: Bool) -> ToolTipTag {
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: owner as AnyObject, userInfo: nil)
        addTrackingArea(area)
        return trackingAreasList.count
    }
    open func removeTrackingRect(_ tag: ToolTipTag) { if tag > 0, tag <= trackingAreasList.count { trackingAreasList.remove(at: tag - 1) } }
    var cursorRects: [(NSRect, NSCursor)] = []
    open func addCursorRect(_ rect: NSRect, cursor: NSCursor) { cursorRects.append((rect, cursor)) }
    open func removeCursorRect(_ rect: NSRect, cursor: NSCursor) { cursorRects.removeAll { $0.0 == rect && $0.1 === cursor } }
    open func discardCursorRects() { cursorRects = [] }
    open func resetCursorRects() {}
    open func addToolTip(_ rect: NSRect, owner: Any, userData: UnsafeMutableRawPointer?) -> ToolTipTag { 0 }
    open func removeToolTip(_ tag: ToolTipTag) {}
    open func removeAllToolTips() {}

    // MARK: Scrolling

    open func scroll(_ point: NSPoint) { (superview as? NSClipView)?.scroll(to: point) }
    @discardableResult open func scrollToVisible(_ rect: NSRect) -> Bool {
        guard let clip = superview as? NSClipView ?? enclosingScrollView?.contentView else { return false }
        let r = convert(rect, to: clip.documentView ?? clip)
        return clip.scrollRectToVisibleInDocument(r)
    }
    open func scrollRectToVisible(_ rect: NSRect) -> Bool { scrollToVisible(rect) }
    open func autoscroll(with event: NSEvent) -> Bool {
        guard let clip = enclosingScrollView?.contentView else { return false }
        return clip.autoscroll(with: event)
    }
    open func adjustScroll(_ proposed: NSRect) -> NSRect { proposed }
    open func reflectScrolledClipView(_ clip: NSClipView) {}

    // MARK: Dragging

    var draggedTypes: [NSPasteboard.PasteboardType] = []
    open var registeredDraggedTypes: [NSPasteboard.PasteboardType] { draggedTypes }
    open func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) { draggedTypes = types }
    open func unregisterDraggedTypes() { draggedTypes = [] }
    /// The view under a drag that takes it, and what it said when the drag came in.
    nonisolated(unsafe) static var dragTarget: (view: NSView, op: NSDragOperation)?
    private var takesFileDrops: Bool {
        draggedTypes.contains(.fileURL) || draggedTypes.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) || draggedTypes.contains(.URL) || draggedTypes.contains(.string)
    }
    func dropMoved(_ drop: Drop) -> Drop.Operation {
        guard takesFileDrops else { return superview?.dropMoved(drop) ?? .none }
        let info = DraggingInfo(drop, self)
        let op: NSDragOperation
        if let t = NSView.dragTarget, t.view === self { op = draggingUpdated(info) }
        else {
            NSView.dragTarget.map { $0.view.draggingExited(info) }
            let entered = draggingEntered(info)
            NSView.dragTarget = (self, entered)
            op = entered
        }
        NSView.dragTarget?.op = op
        return op.isEmpty ? .none : op.contains(.copy) || op.contains(.generic) ? .copy : op.contains(.move) ? .move : .copy
    }
    func dropExited() {
        guard let t = NSView.dragTarget else { return }
        NSView.dragTarget = nil
        t.view.draggingExited(nil)
    }
    func dropped(_ files: [String], _ drop: Drop) {
        guard takesFileDrops else { superview?.dropped(files, drop); return }
        let info = DraggingInfo(drop, self, files: files)
        NSView.dragTarget = nil
        if prepareForDragOperation(info), performDragOperation(info) { concludeDragOperation(info) }
        draggingEnded(info)
    }
    // A view takes drags by overriding these, as on the Mac.
    open func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    open func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { NSView.dragTarget.map { $0.view === self ? $0.op : [] } ?? [] }
    open func draggingExited(_ sender: NSDraggingInfo?) {}
    open func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    open func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    open func concludeDragOperation(_ sender: NSDraggingInfo?) {}
    open func draggingEnded(_ sender: NSDraggingInfo) {}
    open func wantsPeriodicDraggingUpdates() -> Bool { true }
    open func updateDraggingItemsForDrag(_ sender: NSDraggingInfo?) {}
    open func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: NSDraggingSource) -> NSDraggingSession {
        let session = NSDraggingSession(items, source: source)
        session.start(from: self, event: event)
        return session
    }
    open func dragImage(_ image: NSImage, at p: NSPoint, offset: NSSize, event: NSEvent, pasteboard: NSPasteboard, source: Any, slideBack: Bool) {}
    open func dragFile(_ path: String, from rect: NSRect, slideBack: Bool, event: NSEvent) -> Bool { false }

    // MARK: Appearance

    open var appearance: NSAppearance? { didSet { appearanceChanged(); for s in _subviews { s.appearanceChanged() } } }
    open var effectiveAppearance: NSAppearance { appearance ?? superview?.effectiveAppearance ?? window?.effectiveAppearance ?? NSApp?.effectiveAppearance ?? NSAppearance.current }

    // MARK: Layout

    var _translates = true
    open var translatesAutoresizingMaskIntoConstraints: Bool {
        get { _translates }
        set { if newValue != _translates { _translates = newValue; superview?.constraintsChanged() } }
    }
    public private(set) var constraints: [NSLayoutConstraint] = []
    open func addConstraint(_ c: NSLayoutConstraint) {
        guard c.holder !== self else { return }
        c.holder?.removeConstraint(c)
        constraints.append(c)
        c.holder = self
        constraintsChanged()
    }
    open func addConstraints(_ cs: [NSLayoutConstraint]) { for c in cs { addConstraint(c) } }
    open func removeConstraint(_ c: NSLayoutConstraint) {
        guard c.holder === self else { return }
        constraints.removeAll { $0 === c }
        c.holder = nil
        constraintsChanged()
    }
    open func removeConstraints(_ cs: [NSLayoutConstraint]) { for c in cs { removeConstraint(c) } }
    func constraintsChanged() { _window?.layoutChanged() ?? { needsLayoutFlag = true }() }

    var layoutGuides: [NSLayoutGuide] = []
    open func addLayoutGuide(_ g: NSLayoutGuide) { g.owningView = self; layoutGuides.append(g) }
    open func removeLayoutGuide(_ g: NSLayoutGuide) { layoutGuides.removeAll { $0 === g }; g.owningView = nil; constraintsChanged() }
    public private(set) lazy var safeAreaLayoutGuide: NSLayoutGuide = { let g = NSLayoutGuide(); g.edges = NSEdgeInsets(); addLayoutGuide(g); return g }()
    public private(set) lazy var layoutMarginsGuide: NSLayoutGuide = { let g = NSLayoutGuide(); g.edges = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20); addLayoutGuide(g); return g }()
    open var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
    open var additionalSafeAreaInsets = NSEdgeInsets()
    open var safeAreaRect: NSRect { bounds }

    public var leadingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .leading) }
    public var trailingAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .trailing) }
    public var leftAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .left) }
    public var rightAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .right) }
    public var topAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .top) }
    public var bottomAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .bottom) }
    public var widthAnchor: NSLayoutDimension { NSLayoutDimension(self, .width) }
    public var heightAnchor: NSLayoutDimension { NSLayoutDimension(self, .height) }
    public var centerXAnchor: NSLayoutXAxisAnchor { NSLayoutXAxisAnchor(self, .centerX) }
    public var centerYAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .centerY) }
    public var firstBaselineAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .firstBaseline) }
    public var lastBaselineAnchor: NSLayoutYAxisAnchor { NSLayoutYAxisAnchor(self, .lastBaseline) }

    open var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
    open func invalidateIntrinsicContentSize() { superview?.constraintsChanged(); constraintsChanged() }
    private var hugging: (Float, Float) = (250, 250)
    private var resistance: (Float, Float) = (750, 750)
    open func contentHuggingPriority(for o: NSLayoutConstraint.Orientation) -> NSLayoutConstraint.Priority { .init(o == .horizontal ? hugging.0 : hugging.1) }
    open func setContentHuggingPriority(_ p: NSLayoutConstraint.Priority, for o: NSLayoutConstraint.Orientation) {
        if o == .horizontal { hugging.0 = p.rawValue } else { hugging.1 = p.rawValue }
        constraintsChanged()
    }
    open func contentCompressionResistancePriority(for o: NSLayoutConstraint.Orientation) -> NSLayoutConstraint.Priority { .init(o == .horizontal ? resistance.0 : resistance.1) }
    open func setContentCompressionResistancePriority(_ p: NSLayoutConstraint.Priority, for o: NSLayoutConstraint.Orientation) {
        if o == .horizontal { resistance.0 = p.rawValue } else { resistance.1 = p.rawValue }
        constraintsChanged()
    }
    open class var requiresConstraintBasedLayout: Bool { false }

    var needsLayoutFlag = true
    open var needsLayout: Bool {
        get { needsLayoutFlag }
        set { needsLayoutFlag = newValue; if newValue { _window?.layoutChanged(); host.setNeedsLayout() } }
    }
    private var needsUpdateConstraintsFlag = true
    open var needsUpdateConstraints: Bool {
        get { needsUpdateConstraintsFlag }
        set { needsUpdateConstraintsFlag = newValue; if newValue { _window?.layoutChanged() } }
    }
    open func updateConstraints() { needsUpdateConstraintsFlag = false }
    open func updateConstraintsForSubtreeIfNeeded() {
        for s in _subviews { s.updateConstraintsForSubtreeIfNeeded() }
        if needsUpdateConstraintsFlag { updateConstraints(); needsUpdateConstraintsFlag = false }
    }
    /// Sets the frames of the subviews; AppKit's layout engine has already placed those it places.
    open func layout() { needsLayoutFlag = false }
    open func layoutSubtreeIfNeeded() {
        if let w = _window { w.layoutIfNeeded(); return }
        LayoutEngine().solve(root: self, size: frame.size, strength: 1000)
        layoutTree()
    }
    /// Calls `layout()` on views that need it, from the top down.
    func layoutTree() {
        if needsLayoutFlag { inLayoutPass = true; layout(); inLayoutPass = false; needsLayoutFlag = false }
        for s in _subviews where !s.isHidden { s.layoutTree() }
    }
    func setFrameFromLayout(_ f: NSRect) { inLayoutPass = true; frame = f; inLayoutPass = false; needsLayoutFlag = true }
    func hostLayout() {}
    /// Called before the layout engine reads the constraints, for views that make their own.
    func prepareForLayout() {}
    open var fittingSize: NSSize {
        let engine = LayoutEngine()
        engine.solve(root: self, size: .zero, strength: NSLayoutConstraint.Priority.fittingSizeCompression.rawValue, apply: false)
        return NSSize(width: CGFloat(layoutVars.w.value).rounded(.up), height: CGFloat(layoutVars.h.value).rounded(.up))
    }
    open var hasAmbiguousLayout: Bool { false }
    open func exerciseAmbiguityInLayout() {}
    open func constraintsAffectingLayout(for o: NSLayoutConstraint.Orientation) -> [NSLayoutConstraint] { constraints }
    open var horizontalContentSizeConstraintActive = false
    open var verticalContentSizeConstraintActive = false

    // MARK: Animation

    open func animator() -> Self { self }
    open var animations: [NSAnimatablePropertyKey: Any] = [:]
    open func animation(forKey key: NSAnimatablePropertyKey) -> Any? { nil }
    open class func defaultAnimation(forKey key: NSAnimatablePropertyKey) -> Any? { nil }

    // MARK: Accessibility

    var accessibilityStore: [String: Any] = [:]
    var hostAccessibility: Accessibility? { nil }
    open func setAccessibilityLabel(_ s: String?) { accessibilityStore["label"] = s; host.accessibilityLabel = s }
    open func accessibilityLabel() -> String? { accessibilityStore["label"] as? String }
    open func setAccessibilityIdentifier(_ s: String) { accessibilityStore["identifier"] = s }
    open func accessibilityIdentifier() -> String { accessibilityStore["identifier"] as? String ?? "" }
    open func setAccessibilityRole(_ r: NSAccessibility.Role?) { accessibilityStore["role"] = r }
    open func accessibilityRole() -> NSAccessibility.Role? { accessibilityStore["role"] as? NSAccessibility.Role }
    open func setAccessibilityElement(_ on: Bool) { accessibilityStore["element"] = on; host.isAccessibilityHidden = !on }
    open func isAccessibilityElement() -> Bool { accessibilityStore["element"] as? Bool ?? false }
    open func setAccessibilityHelp(_ s: String?) { accessibilityStore["help"] = s }
    open func setAccessibilityValue(_ v: Any?) { accessibilityStore["value"] = v }
    open func setAccessibilityTitle(_ s: String?) { accessibilityStore["title"] = s; host.accessibilityLabel = s }
    open func setAccessibilityHidden(_ on: Bool) { host.isAccessibilityHidden = on }
    open func setAccessibilityEnabled(_ on: Bool) {}
    open func setAccessibilitySubrole(_ r: NSAccessibility.Subrole?) {}
    open func setAccessibilityRoleDescription(_ s: String?) {}
    open func setAccessibilityChildren(_ c: [Any]?) {}
    open func setAccessibilityParent(_ p: Any?) {}
    open func setAccessibilityFrame(_ r: NSRect) {}
    open func setAccessibilityFocused(_ on: Bool) {}
    open func setAccessibilitySelected(_ on: Bool) {}
    open func setAccessibilityPlaceholderValue(_ s: String?) {}
    open func setAccessibilityCustomActions(_ a: [Any]?) {}
}

extension NSView: @unchecked Sendable {}

public protocol NSAnimatablePropertyContainer: AnyObject {}
public typealias NSAnimatablePropertyKey = String

/// A part of a view where the mouse is followed.
open class NSTrackingArea: NSObject, NSCopying, @unchecked Sendable {
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let mouseEnteredAndExited = Options(rawValue: 1), mouseMoved = Options(rawValue: 2), cursorUpdate = Options(rawValue: 4)
        public static let activeWhenFirstResponder = Options(rawValue: 0x10), activeInKeyWindow = Options(rawValue: 0x20), activeInActiveApp = Options(rawValue: 0x40)
        public static let activeAlways = Options(rawValue: 0x80), assumeInside = Options(rawValue: 0x100), inVisibleRect = Options(rawValue: 0x200)
        public static let enabledDuringMouseDrag = Options(rawValue: 0x400)
    }
    public private(set) var rect: NSRect
    public let options: Options
    public private(set) weak var owner: AnyObject?
    public let userInfo: [AnyHashable: Any]?
    weak var view: NSView?
    var isInside = false
    public init(rect: NSRect, options: Options, owner: AnyObject?, userInfo: [AnyHashable: Any]? = nil) {
        (self.rect, self.options, self.owner, self.userInfo) = (rect, options, owner, userInfo)
    }
    public func copy(with zone: NSZone? = nil) -> Any { NSTrackingArea(rect: rect, options: options, owner: owner, userInfo: userInfo) }
    func viewResized() {}
    /// The part of the view it covers now.
    var area: NSRect { options.contains(.inVisibleRect) ? (view?.visibleRect ?? rect) : rect }
}

public struct NSTouch {
    public struct TouchTypeMask: OptionSet, Sendable { public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let direct = TouchTypeMask(rawValue: 1), indirect = TouchTypeMask(rawValue: 2) }
}

public enum NSAccessibility {
    public struct Role: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let button = Role(rawValue: "AXButton"), staticText = Role(rawValue: "AXStaticText"), group = Role(rawValue: "AXGroup"), image = Role(rawValue: "AXImage")
        public static let textField = Role(rawValue: "AXTextField"), list = Role(rawValue: "AXList"), row = Role(rawValue: "AXRow"), cell = Role(rawValue: "AXCell")
        public static let table = Role(rawValue: "AXTable"), scrollArea = Role(rawValue: "AXScrollArea"), window = Role(rawValue: "AXWindow"), checkBox = Role(rawValue: "AXCheckBox")
        public static let menuButton = Role(rawValue: "AXMenuButton"), popUpButton = Role(rawValue: "AXPopUpButton"), slider = Role(rawValue: "AXSlider"), unknown = Role(rawValue: "AXUnknown") }
    public struct Subrole: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }
    public struct Notification: RawRepresentable, Hashable, Sendable { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue }
        public static let valueChanged = Notification(rawValue: "AXValueChanged"), layoutChanged = Notification(rawValue: "AXLayoutChanged"), announcementRequested = Notification(rawValue: "AXAnnouncementRequested")
        public static let selectedRowsChanged = Notification(rawValue: "AXSelectedRowsChanged"), focusedUIElementChanged = Notification(rawValue: "AXFocusedUIElementChanged"), titleChanged = Notification(rawValue: "AXTitleChanged") }
    public static func post(element: Any, notification: Notification, userInfo: [AnyHashable: Any]? = nil) {}
}
