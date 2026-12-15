import Foundation
@_spi(Shell) @_spi(Compat) import LarkspurKit

/// Shows part of its document view: its bounds' origin is how far it has scrolled.
open class NSClipView: NSView, @unchecked Sendable {
    open var documentView: NSView? {
        didSet {
            guard documentView !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let d = documentView { addSubview(d); d.postsFrameChangedNotifications = true }
            observeDocument()
            scroll(to: .zero)
            (superview as? NSScrollView)?.tile()
        }
    }
    open var drawsBackground = true { didSet { needsDisplay = true } }
    open var backgroundColor = NSColor.controlBackgroundColor { didSet { needsDisplay = true } }
    open var copiesOnScroll = true
    open var contentInsets = NSEdgeInsets()
    open var automaticallyAdjustsContentInsets = true
    open var documentCursor: NSCursor?
    open override var isFlipped: Bool { documentView?.isFlipped ?? false }
    open override var isOpaque: Bool { drawsBackground }
    private var observer: NSObjectProtocol?

    public override init(frame: NSRect) { super.init(frame: frame); clipsToBounds = true; postsBoundsChangedNotifications = true }
    public required init?(coder: NSCoder) { super.init(coder: coder); clipsToBounds = true; postsBoundsChangedNotifications = true }

    private func observeDocument() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = documentView.map { d in
            NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: d, queue: nil) { [weak self] _ in self?.documentChanged() }
        }
    }
    private func documentChanged() {
        scroll(to: constrainBoundsRect(bounds).origin)
        (superview as? NSScrollView)?.tile()
    }
    open var documentRect: NSRect { documentView?.frame ?? .zero }
    open var documentVisibleRect: NSRect {
        guard let d = documentView else { return .zero }
        return convert(bounds, to: d).intersection(d.bounds)
    }
    /// Keeps the visible part within the document.
    open func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        let doc = documentRect
        var r = proposed
        r.origin.x = max(doc.minX, min(r.origin.x, doc.maxX - r.width))
        if isFlipped || doc.height >= r.height {
            r.origin.y = max(doc.minY, min(r.origin.y, doc.maxY - r.height))
        }
        if !isFlipped, doc.height < r.height { r.origin.y = doc.maxY - r.height }
        if doc.width < r.width { r.origin.x = doc.minX }
        if isFlipped, doc.height < r.height { r.origin.y = doc.minY }
        return r
    }
    open func scroll(to p: NSPoint) {
        let r = constrainBoundsRect(NSRect(origin: p, size: bounds.size))
        guard r.origin != bounds.origin else { return }
        setBoundsOrigin(r.origin)
        (superview as? NSScrollView)?.reflectScrolledClipView(self)
        documentView?.scrolled()
    }
    open override func scroll(_ point: NSPoint) { scroll(to: point) }
    func scrollRectToVisibleInDocument(_ r: NSRect) -> Bool {
        guard let d = documentView else { return false }
        let target = convert(r, from: d)
        var origin = bounds.origin
        if target.minX < bounds.minX { origin.x = target.minX } else if target.maxX > bounds.maxX { origin.x = target.maxX - bounds.width }
        if target.minY < bounds.minY { origin.y = target.minY } else if target.maxY > bounds.maxY { origin.y = target.maxY - bounds.height }
        guard origin != bounds.origin else { return false }
        scroll(to: origin)
        return true
    }
    open override func autoscroll(with event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        var origin = bounds.origin
        if p.y < bounds.minY { origin.y -= min(20, bounds.minY - p.y) } else if p.y > bounds.maxY { origin.y += min(20, p.y - bounds.maxY) }
        if p.x < bounds.minX { origin.x -= min(20, bounds.minX - p.x) } else if p.x > bounds.maxX { origin.x += min(20, p.x - bounds.maxX) }
        guard origin != bounds.origin else { return false }
        scroll(to: origin)
        return true
    }
    open func viewBoundsChanged(_ n: Notification) {}
    open func viewFrameChanged(_ n: Notification) {}
    open override func draw(_ dirtyRect: NSRect) {
        if drawsBackground { backgroundColor.setFill(); NSRectFill(bounds) }
    }
    open override func resizeSubviews(withOldSize old: NSSize) {
        super.resizeSubviews(withOldSize: old)
        scroll(to: constrainBoundsRect(bounds).origin)
    }
}

extension NSView {
    /// Lets views that only make what can be seen, such as tables, catch up.
    func scrolled() { (self as? NSTableView)?.visibleChanged() }
}

/// Scroll bars that show over the content while it scrolls, as on the Mac and Larkspur.
open class NSScroller: NSControl, @unchecked Sendable {
    public enum Style: Int, Sendable { case legacy, overlay }
    public enum Part: UInt, Sendable { case noPart, decrementPage, knob, incrementPage, decrementLine, incrementLine, knobSlot }
    public enum KnobStyle: Int, Sendable { case `default`, dark, light }
    open class var preferredScrollerStyle: Style { .overlay }
    open class func scrollerWidth(for size: NSControl.ControlSize, scrollerStyle: Style) -> CGFloat { scrollerStyle == .overlay ? 0 : 12 }
    open var scrollerStyle = Style.overlay
    open var knobStyle = KnobStyle.default
    open var knobProportion: CGFloat = 1 { didSet { needsDisplay = true } }
    open override var doubleValue: Double { didSet { needsDisplay = true } }
    open var hitPart: Part = .noPart
    var isVertical: Bool { bounds.height >= bounds.width }
    weak var scrollView: NSScrollView?
    private var grab: CGFloat?
    open override var isFlipped: Bool { true }
    var shown: Bool { knobProportion < 1 && isEnabled }
    open override func draw(_ dirtyRect: NSRect) {
        guard shown else { return }
        let r = bounds.insetBy(dx: 2, dy: 2)
        let knob: NSRect
        if isVertical {
            let h = max(20, r.height * knobProportion)
            knob = NSRect(x: r.maxX - 7, y: r.minY + (r.height - h) * CGFloat(doubleValue), width: 6, height: h)
        } else {
            let w = max(20, r.width * knobProportion)
            knob = NSRect(x: r.minX + (r.width - w) * CGFloat(doubleValue), y: r.maxY - 7, width: w, height: 6)
        }
        NSColor.labelColor.withAlphaComponent(grab == nil ? 0.35 : 0.55).setFill()
        NSBezierPath(roundedRect: knob, xRadius: 3, yRadius: 3).fill()
    }
    open override func hitTest(_ point: NSPoint) -> NSView? {
        guard shown, let hit = super.hitTest(point) else { return nil }
        let local = convert(point, from: superview)
        return (isVertical ? local.x > bounds.maxX - 12 : local.y > bounds.maxY - 12) ? hit : nil
    }
    open override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        grab = isVertical ? p.y : p.x
        track(p)
    }
    open override func mouseDragged(with event: NSEvent) { track(convert(event.locationInWindow, from: nil)) }
    open override func mouseUp(with event: NSEvent) { grab = nil; needsDisplay = true }
    private func track(_ p: NSPoint) {
        let length = isVertical ? bounds.height : bounds.width
        let knob = max(20, length * knobProportion)
        let v = ((isVertical ? p.y : p.x) - knob / 2) / max(1, length - knob)
        doubleValue = Double(max(0, min(1, v)))
        hitPart = .knob
        scrollView?.scrollerMoved(self)
        sendAction(action, to: target)
    }
}

open class NSScrollView: NSView, @unchecked Sendable {
    public enum Elasticity: Int, Sendable { case automatic, none, allowed }
    public enum FindBarPosition: Int, Sendable { case aboveHorizontalRuler, aboveContent, belowContent }
    public static let willStartLiveScrollNotification = Notification.Name("NSScrollViewWillStartLiveScrollNotification")
    public static let didLiveScrollNotification = Notification.Name("NSScrollViewDidLiveScrollNotification")
    public static let didEndLiveScrollNotification = Notification.Name("NSScrollViewDidEndLiveScrollNotification")
    public static let willStartLiveMagnifyNotification = Notification.Name("NSScrollViewWillStartLiveMagnifyNotification")
    public static let didEndLiveMagnifyNotification = Notification.Name("NSScrollViewDidEndLiveMagnifyNotification")

    open var contentView: NSClipView {
        didSet { oldValue.removeFromSuperview(); addSubview(contentView, positioned: .below, relativeTo: nil); contentView.autoresizingMask = []; tile() }
    }
    open var hasVerticalScroller = false { didSet { tile() } }
    open var hasHorizontalScroller = false { didSet { tile() } }
    open var autohidesScrollers = true
    open var scrollerStyle = NSScroller.Style.overlay
    open var scrollerKnobStyle = NSScroller.KnobStyle.default
    open var borderType = NSBorderType.noBorder { didSet { tile(); needsDisplay = true } }
    open var drawsBackground: Bool { get { contentView.drawsBackground } set { contentView.drawsBackground = newValue } }
    open var backgroundColor: NSColor { get { contentView.backgroundColor } set { contentView.backgroundColor = newValue } }
    open var verticalScroller: NSScroller? { didSet { setUpScroller(verticalScroller, old: oldValue) } }
    open var horizontalScroller: NSScroller? { didSet { setUpScroller(horizontalScroller, old: oldValue) } }
    open var horizontalLineScroll: CGFloat = 10, verticalLineScroll: CGFloat = 10, lineScroll: CGFloat = 10
    open var horizontalPageScroll: CGFloat = 10, verticalPageScroll: CGFloat = 10, pageScroll: CGFloat = 10
    open var scrollsDynamically = true
    open var usesPredominantAxisScrolling = true
    open var horizontalScrollElasticity = Elasticity.automatic, verticalScrollElasticity = Elasticity.automatic
    open var allowsMagnification = false
    open var magnification: CGFloat = 1
    open var minMagnification: CGFloat = 0.25, maxMagnification: CGFloat = 4
    open var automaticallyAdjustsContentInsets = true
    open var contentInsets = NSEdgeInsets() { didSet { tile() } }
    open var scrollerInsets = NSEdgeInsets()
    open var hasVerticalRuler = false, hasHorizontalRuler = false, rulersVisible = false
    open var verticalRulerView: NSRulerView?, horizontalRulerView: NSRulerView?
    open var findBarPosition = FindBarPosition.belowContent
    open var documentCursor: NSCursor?
    open var documentView: NSView? { get { contentView.documentView } set { contentView.documentView = newValue } }
    open var documentVisibleRect: NSRect { contentView.documentVisibleRect }
    open var contentSize: NSSize { contentView.frame.size }
    open override var isFlipped: Bool { true }

    public override init(frame: NSRect) {
        contentView = NSClipView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        addSubview(contentView)
        setUpScrollers()
        tile()
    }
    public required init?(coder: NSCoder) {
        contentView = NSClipView(frame: .zero)
        super.init(coder: coder)
        addSubview(contentView)
        setUpScrollers()
    }
    private func setUpScrollers() {
        verticalScroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 12, height: 100))
        horizontalScroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 100, height: 12))
    }
    private func setUpScroller(_ s: NSScroller?, old: NSScroller?) {
        old?.removeFromSuperview()
        guard let s else { return }
        s.scrollView = self
        addSubview(s)
        tile()
    }
    open class func frameSize(forContentSize size: NSSize, horizontalScrollerClass: AnyClass?, verticalScrollerClass: AnyClass?, borderType: NSBorderType, controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> NSSize {
        let b: CGFloat = borderType == .noBorder ? 0 : 2
        return NSSize(width: size.width + b, height: size.height + b)
    }
    open class func contentSize(forFrameSize size: NSSize, horizontalScrollerClass: AnyClass?, verticalScrollerClass: AnyClass?, borderType: NSBorderType, controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> NSSize {
        let b: CGFloat = borderType == .noBorder ? 0 : 2
        return NSSize(width: size.width - b, height: size.height - b)
    }

    /// Places the clip view and the scrollers.
    open func tile() {
        let inset: CGFloat = borderType == .noBorder ? 0 : 1
        let r = bounds.insetBy(dx: inset, dy: inset)
        let header = (documentView as? NSTableView)?.headerView
        var content = NSRect(x: r.minX + contentInsets.left, y: r.minY + contentInsets.top, width: max(0, r.width - contentInsets.left - contentInsets.right), height: max(0, r.height - contentInsets.top - contentInsets.bottom))
        if let header, header.superview === self || header.superview == nil {
            if header.superview == nil { addSubview(header) }
            let h = header.frame.height > 0 ? header.frame.height : 28
            header.frame = NSRect(x: content.minX, y: content.minY, width: content.width, height: h)
            content.origin.y += h
            content.size.height = max(0, content.height - h)
        }
        if contentView.frame != content { contentView.frame = content }
        verticalScroller?.frame = NSRect(x: content.maxX - 14, y: content.minY, width: 14, height: content.height)
        horizontalScroller?.frame = NSRect(x: content.minX, y: content.maxY - 14, width: max(0, content.width - (hasVerticalScroller ? 14 : 0)), height: 14)
        reflectScrolledClipView(contentView)
    }
    open override func resizeSubviews(withOldSize old: NSSize) { super.resizeSubviews(withOldSize: old); tile() }
    open override func reflectScrolledClipView(_ clip: NSClipView) {
        guard clip === contentView else { return }
        let doc = contentView.documentRect, visible = contentView.bounds
        if let v = verticalScroller {
            v.isHidden = !hasVerticalScroller
            v.knobProportion = doc.height > 0 ? min(1, visible.height / doc.height) : 1
            let range = doc.height - visible.height
            let offset = contentView.isFlipped ? visible.minY - doc.minY : doc.maxY - visible.maxY
            v.doubleValue = range > 0 ? Double(offset / range) : 0
        }
        if let h = horizontalScroller {
            h.isHidden = !hasHorizontalScroller
            h.knobProportion = doc.width > 0 ? min(1, visible.width / doc.width) : 1
            let range = doc.width - visible.width
            h.doubleValue = range > 0 ? Double((visible.minX - doc.minX) / range) : 0
        }
        if let header = (documentView as? NSTableView)?.headerView { header.scrollOffset = visible.minX }
    }
    func scrollerMoved(_ s: NSScroller) {
        let doc = contentView.documentRect, visible = contentView.bounds
        var origin = visible.origin
        if s === verticalScroller {
            let offset = CGFloat(s.doubleValue) * max(0, doc.height - visible.height)
            origin.y = contentView.isFlipped ? doc.minY + offset : doc.maxY - visible.height - offset
        } else {
            origin.x = doc.minX + CGFloat(s.doubleValue) * max(0, doc.width - visible.width)
        }
        contentView.scroll(to: origin)
    }
    private var live = false
    open override func scrollWheel(with event: NSEvent) {
        var dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas { dx *= verticalLineScroll * 4; dy *= verticalLineScroll * 4 }
        if usesPredominantAxisScrolling { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
        let doc = contentView.documentRect, visible = contentView.bounds
        let canX = doc.width > visible.width + 0.5, canY = doc.height > visible.height + 0.5
        if (dx == 0 || !canX) && (dy == 0 || !canY) { NSResponder.unhandled = true; return }
        if !live { live = true; NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: self) }
        var origin = visible.origin
        if canX { origin.x -= dx }
        if canY { origin.y += contentView.isFlipped ? -dy : dy }
        contentView.scroll(to: origin)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: self)
        if event.phase == .ended || event.phase == .none {
            live = false
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: self)
        }
    }
    open func flashScrollers() {}
    open func magnify(toFit rect: NSRect) {}
    open func setMagnification(_ m: CGFloat, centeredAt p: NSPoint) { magnification = m }
    open func addFloatingSubview(_ view: NSView, for axis: NSEvent.GestureAxis) { addSubview(view) }
    open override func draw(_ dirtyRect: NSRect) {
        guard borderType != .noBorder else { return }
        NSColor.separatorColor.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
    open override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}
public enum NSBorderType: UInt, Sendable { case noBorder, lineBorder, bezelBorder, grooveBorder }

open class NSRulerView: NSView, @unchecked Sendable {
    public enum Orientation: UInt, Sendable { case horizontalRuler, verticalRuler }
    open weak var scrollView: NSScrollView?
    open var orientation = Orientation.verticalRuler
    open var ruleThickness: CGFloat = 16
    open var clientView: NSView?
    public init(scrollView: NSScrollView?, orientation: Orientation) { self.scrollView = scrollView; self.orientation = orientation; super.init(frame: .zero) }
    public required init?(coder: NSCoder) { super.init(coder: coder) }
    open func drawHashMarksAndLabels(in rect: NSRect) {}
    open override func draw(_ dirtyRect: NSRect) { drawHashMarksAndLabels(in: dirtyRect) }
}
