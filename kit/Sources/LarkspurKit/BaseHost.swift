/// A surface that stands on its own: a window, or a bar at the edge of the
/// screen. Menus open from it, and assistive software sees it as one thing.
public class BaseHost: SurfaceHost {
    /// Menus that are open on it, with submenus after their parents.
    var popups: [Popup] = []
    private var accessibilityBridge: AccessibilityBridge?
    private var accessibilityChanged = true

    override var base: BaseHost? { self }
    /// Whether keys go to this window.
    public var isKey: Bool { Application.shared.keyBase === self }

    /// Drawn as in use.
    public var isActive: Bool { isKey }

    /// Something is held over it with the mouse.
    public var isDropTarget: Bool { Clipboard.shared.drop?.host === self }
    /// Call after showing other views while something is held over the window.
    public func refreshDrop() {
        // They have their places after the next layout.
        Application.shared.loop.schedule(after: 0.03) { [weak self] in if self?.isDropTarget == true { Clipboard.shared.drop?.refresh() } }
    }

    // MARK: Focus

    /// The view that keys go to.
    public private(set) weak var focusedView: View?
    /// Where Tab looks for the next one, in this order.
    var focusRoots: [View] { [root] }
    /// Someone wants to type here.
    func textFieldFocused() {}

    public func focus(_ view: View?) { focus(view, byKeyboard: false) }
    func focus(_ view: View?, byKeyboard: Bool) {
        guard view !== focusedView, view.map({ $0.acceptsFocus && $0.base === self }) ?? true else { return }
        let old = focusedView
        focusedView = view
        old?.focusChanged()
        view?.focusChanged()
        if byKeyboard { view?.focusedByKeyboard() }
        if view is TextInputClient { textFieldFocused() }
        if byKeyboard { view?.scrollToVisible() }
        Application.shared.textFocusChanged(in: self)
        accessibilityNeedsUpdate()
    }
    func moveFocus(backward: Bool) {
        var order: [View] = []
        for view in (popups.last { $0 is Popover }).map({ [$0.root] }) ?? focusRoots { view.forEachView { if $0.acceptsFocus { order.append($0) } } }
        guard !order.isEmpty else { return }
        guard let i = order.firstIndex(where: { $0 === focusedView }) else {
            return focus(backward ? order.last : order.first, byKeyboard: true)
        }
        focus(order[(i + (backward ? order.count - 1 : 1)) % order.count], byKeyboard: true)
    }
    override func viewWillDisappear(_ view: View) {
        if focusedView?.isDescendant(of: view) == true { focus(nil) }
        super.viewWillDisappear(view)
    }
    func textInputChanged() { Application.shared.inputMethod?.update() }
    /// Asks the focused view first, then its parents.
    func focusedViewTakes(_ event: KeyEvent) -> Bool {
        var view = focusedView
        while let v = view {
            if v.keyDown(event) || isClosed { return true }
            view = v.superview
        }
        return false
    }

    override func keyUp(_ event: KeyEvent) { focusedView?.keyUp(event) }

    func keyStatusChanged() {
        guard !isClosed else { return }
        root.forEachView { $0.windowActivityChanged() }
        accessibilityActivityChanged()
    }

    // MARK: Accessibility

    var accessibilityTitle: String { "" }
    var accessibilityFocus: UInt64? { focusedView?.accessibilityFocus }
    func accessibilityFocusRequested(_ view: View?) { focus(view) }

    func startAccessibility() { accessibilityBridge = AccessibilityBridge(window: self) }
    func stopAccessibility() { accessibilityBridge = nil }
    func accessibilityActivityChanged() { accessibilityBridge?.windowActivityChanged() }

    override func contentChanged() { accessibilityChanged = true }
    /// Call when what `accessibility` tells has changed without anything moving.
    public func accessibilityNeedsUpdate() { accessibilityChanged = true }

    /// Also runs while minimised, when nothing is drawn.
    func updateAccessibility() {
        guard accessibilityChanged, isConfigured, !isClosed else { return }
        accessibilityChanged = false
        var layers = [(root, Point(0, 0))], at = Point(0, 0)
        for popup in popups {
            at = Point(at.x + popup.position.x, at.y + popup.position.y)
            layers.append((popup.root, at))
        }
        accessibilityBridge?.update(layers, focus: MenuSession.current?.accessibilityFocus(in: self) ?? accessibilityFocus)
    }

    func perform(_ request: AccessibilityBridge.Request) {
        var target: View?
        for root in [root] + popups.map(\.root) { root.forEachView { if $0.accessibilityID == request.target { target = $0 } } }
        guard let target, target.accessibility?.isEnabled == true else { return }
        switch request.kind {
        case .press: target.accessibilityPress()
        case .focus: accessibilityFocusRequested(target)
        case .blur: if target.accessibilityFocus == accessibilityFocus { accessibilityFocusRequested(nil) }
        case .edit(let edit): target.accessibilityEdit(edit)
        case .scroll(let direction): target.accessibilityScroll(direction)
        case .show: target.scrollToVisible()
        case .adjust(let up): target.accessibilityAdjust(up: up)
        case .setNumber(let value): target.accessibilitySet(value)
        case .select, .other: break
        }
    }
}
