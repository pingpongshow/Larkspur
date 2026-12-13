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

    func keyStatusChanged() {
        guard !isClosed else { return }
        root.forEachView { $0.windowActivityChanged() }
        accessibilityActivityChanged()
    }

    // MARK: Accessibility

    var accessibilityTitle: String { "" }
    var accessibilityFocus: UInt64? { nil }
    func accessibilityFocusRequested(_ view: View?) {}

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
