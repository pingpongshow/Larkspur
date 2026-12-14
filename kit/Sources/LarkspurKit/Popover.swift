import Foundation

/// A small panel that floats beside what it is about, with fields and buttons
/// in it. It closes after a click elsewhere, or with Escape.
@_spi(Shell) public final class Popover: Popup {
    public enum Side { case next, below }
    private let content: View, background = MaterialView(.menu), scroller: ScrollView
    private let rect: Rect, side: Side
    private weak var oldFocus: View?
    private var isEnding = false
    /// Escape closed it: what was changed in it shall not hold.
    public private(set) var wasCancelled = false
    /// It goes away, for whatever reason. What its fields have is still there.
    public var onClose: () -> Void = {}
    /// Return, when nothing in it wants that.
    public var onEnter: (() -> Void)?
    override var cornerRadius: Double { MenuPopup.radius }
    override var hasGlassEdge: Bool { true }

    /// Opens beside a part of a view. `content` has its natural size, at this width if there is one.
    public init(_ content: View, width: Double? = nil, beside rect: Rect? = nil, of view: View, _ side: Side = .next) {
        MenuSession.current?.close()
        (self.content, self.side) = (content, side)
        self.width = width
        scroller = ScrollView(content)
        let origin = view.convertToWindow(Point(0, 0)), host = view.host!
        // What is scrolled away in part is beside what can be seen of it.
        var seen = rect ?? view.bounds
        for v in sequence(first: view, next: { $0.superview }) {
            let edge = v.clipsToBounds ? v.bounds : nil, at = v.convertToWindow(Point(0, 0))
            if let edge { let cut = seen.offsetBy(origin.x - at.x, origin.y - at.y).intersection(edge); if !cut.isEmpty { seen = cut.offsetBy(at.x - origin.x, at.y - origin.y) } }
        }
        self.rect = seen.offsetBy(origin.x, origin.y)
        oldFocus = view.base?.focusedView
        super.init(parent: host, size: Self.fit(content, width), place: side == .next ? .next(self.rect) : .under(self.rect))
        root.addSubview(background)
        background.addSubview(scroller)
        root.frame = Rect(size: size)
        placeViews()
        root.forEachView { $0.layout() }
    }
    private let width: Double?
    private static func fit(_ content: View, _ width: Double?) -> Size {
        let size = content.naturalSize(forWidth: width)
        return Size(width ?? size.width, size.height)
    }
    /// Puts the keyboard into its first field. Without one it stays with the panel.
    public func start(in view: View? = nil) {
        var first = view
        if first == nil { content.forEachView { if first == nil, $0 is TextField { first = $0 } } }
        base?.focus(first)
        if let field = first as? EditableText { field.selectAll() }
    }
    /// Call after what is in it got larger or smaller.
    public func fit() {
        let new = Self.fit(content, width)
        guard new != size else { return setNeedsLayout() }
        place(side == .next ? .next(rect) : .under(rect), size: new)
    }
    override func placeViews() {
        background.frame = Rect(size: size)
        scroller.frame = Rect(size: size)
    }
    public override func close() {
        guard !isClosed, !isEnding else { return }
        isEnding = true
        MenuSession.current?.close()
        for popup in base?.popups.reversed() ?? [] where popup !== self && popup.isOn(self) { popup.close() }
        // A field that loses the keyboard says what is in it.
        if base?.focusedView?.isDescendant(of: root) == true || base?.focusedView == nil { base?.focus(oldFocus?.host === parent ? oldFocus : nil) }
        super.close()
        onClose()
    }
    static func closeAll(above host: SurfaceHost?) {
        guard let window = host?.base else { return }
        for popup in window.popups.reversed() { guard popup !== host, popup is Popover else { return }; popup.close() }
    }

    override func keyUp(_ event: KeyEvent) { base?.keyUp(event) }
    override func keyDown(_ event: KeyEvent) {
        guard let base else { return }
        if event.key == .character("w"), event.modifiers == .command { return close() }
        if event.modifiers.contains(.command), event.key != .character("."), Application.shared.menuBar.perform(event) { return }
        if base.focusedViewTakes(event) { return }
        switch event.key {
        case .tab where event.modifiers.isSubset(of: [.shift, .control]): base.moveFocus(backward: event.modifiers.contains(.shift))
        case .returnKey where event.modifiers.isEmpty && !event.isRepeat:
            var button: Button?
            content.forEachView { if let b = $0 as? Button, b.isDefault, b.isEnabled { button = button ?? b } }
            if let button { button.press() } else if let onEnter { onEnter() }
        case .escape, .character(".") where event.modifiers == .command: if !event.isRepeat { wasCancelled = true; close() }
        default: if !event.isRepeat, !event.characters.isEmpty { Sound.alert() }
        }
    }
}

extension Popup {
    /// Whether it opened from this one, or from one that did.
    fileprivate func isOn(_ other: Popup) -> Bool { sequence(first: parent, next: { ($0 as? Popup)?.parent }).contains { $0 === other } }
}
