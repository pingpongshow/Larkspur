import CWayland

/// The edges of a screen.
@_spi(Shell) public enum ScreenEdge: UInt32, Sendable, Codable { case bottom, left, right }

/// What the shell keeps at the edge of a screen, above all windows. Only the
/// shell may have such surfaces.
@_spi(Shell) public class LayerSurface: BaseHost {
    /// Holds the views; it fills the surface.
    public let content: View
    public let screen: Screen
    private let title: String
    private var layer: OpaquePointer!

    override var cornerRadius: Double { 0 }
    override var accessibilityTitle: String { title }
    /// How much of it shows, the glass included.
    public var shownPart: Double { get { opacity } set { opacity = newValue } }
    /// The size it has now.
    public var currentSize: Size { size }
    /// Keys that are typed while it has the keyboard.
    public var onKeyDown: (KeyEvent) -> Void = { _ in }
    public var onKeyUp: (KeyEvent) -> Void = { _ in }
    /// It got the keyboard, or lost it.
    public var onKeyChange: (Bool) -> Void = { _ in }

    /// A width or height of 0 fills the screen between the anchored edges.
    /// `isLoose` is for what floats above everything and takes no clicks.
    init?(_ title: String, on screen: Screen, size: Size, anchors: zwlr_layer_surface_v1_anchor, exclusive: Double, content: View, isLoose: Bool = false, isBehind: Bool = false) {
        guard let shell = Application.shared.layerShell else { return nil }
        (self.title, self.screen, self.content) = (title, screen, content)
        super.init(size: Size(max(1, size.width), max(1, size.height)), isXdg: false)
        let level = isBehind ? ZWLR_LAYER_SHELL_V1_LAYER_BACKGROUND : isLoose ? ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY : ZWLR_LAYER_SHELL_V1_LAYER_TOP
        layer = zwlr_layer_shell_v1_get_layer_surface(shell, surface, screen.output, level.rawValue, title)
        zwlr_layer_surface_v1_add_listener(layer, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        zwlr_layer_surface_v1_set_size(layer, UInt32(size.width), UInt32(size.height))
        zwlr_layer_surface_v1_set_anchor(layer, anchors.rawValue)
        zwlr_layer_surface_v1_set_exclusive_zone(layer, Int32(exclusive))
        root.addSubview(content)
    }
    /// The server answers with the size, and drawing starts.
    func begin() {
        wl_surface_commit(surface)
        startAccessibility()
    }

    public func close() {
        guard !isClosed else { return }
        MenuSession.current?.close(ifOn: self)
        for popup in popups.reversed() { popup.dismissed() }
        stopAccessibility()
        destroy { zwlr_layer_surface_v1_destroy(layer) }
    }

    /// A menu without a window above it has to be told where it belongs.
    func adopt(_ popup: OpaquePointer) { zwlr_layer_surface_v1_get_popup(layer, popup) }

    override func placeViews() { content.frame = Rect(size: size) }
    override func keyDown(_ event: KeyEvent) {
        if focusedViewTakes(event) { return }
        if event.key == .tab, focusedView != nil, event.modifiers.isSubset(of: [.shift]) { return moveFocus(backward: event.modifiers.contains(.shift)) }
        onKeyDown(event)
    }
    override func keyUp(_ event: KeyEvent) { if focusedView == nil { onKeyUp(event) } else { super.keyUp(event) } }
    override func keyStatusChanged() {
        super.keyStatusChanged()
        onKeyChange(isKey)
    }

    public func setSize(_ size: Size) {
        zwlr_layer_surface_v1_set_size(layer, UInt32(size.width), UInt32(size.height))
        needsCommit = true
    }
    func setExclusive(_ space: Double) {
        zwlr_layer_surface_v1_set_exclusive_zone(layer, Int32(space))
        needsCommit = true
    }
    func setMargin(top: Double = 0, left: Double = 0, right: Double = 0, bottom: Double) {
        zwlr_layer_surface_v1_set_margin(layer, Int32(top.rounded()), Int32(right.rounded()), Int32(bottom.rounded()), Int32(left.rounded()))
        needsCommit = true
    }
    /// Takes the keyboard from the window in use, or gives it back.
    public func setTakesKeyboard(_ takes: Bool) {
        zwlr_layer_surface_v1_set_keyboard_interactivity(layer, takes
            ? ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE.rawValue : ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE.rawValue)
        needsCommit = true
    }

    private static let listener = Listeners.make(zwlr_layer_surface_v1_listener(
        configure: { data, layer, serial, width, height in
            let bar = Unmanaged<LayerSurface>.fromOpaque(data!).takeUnretainedValue()
            zwlr_layer_surface_v1_ack_configure(layer, serial)
            if width > 0, height > 0 { bar.pendingSize = Size(Double(width), Double(height)) }
            bar.configured()
        },
        closed: { data, _ in Unmanaged<LayerSurface>.fromOpaque(data!).takeUnretainedValue().close() }))

    static func anchors(_ list: zwlr_layer_surface_v1_anchor...) -> zwlr_layer_surface_v1_anchor {
        zwlr_layer_surface_v1_anchor(rawValue: list.reduce(0) { $0 | $1.rawValue })
    }
}

/// A bar along the top of a screen that windows leave free.
@_spi(Shell) public final class ScreenBar: LayerSurface {
    override var isTransparent: Bool { true }
    public init?(_ title: String, on screen: Screen, height: Double, content: View) {
        super.init(title, on: screen, size: Size(0, height), anchors: Self.anchors(
            ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP, ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT, ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT),
            exclusive: height, content: content)
        begin()
    }
}

/// A transparent strip along another edge, for the Dock. The mouse only meets
/// the parts in `touchable`.
@_spi(Shell) public final class ScreenStrip: LayerSurface {
    public let edge: ScreenEdge
    override var isTransparent: Bool { true }
    /// For what the kit does not know, in requests of the shell's own.
    public var wlSurface: OpaquePointer { surface }

    public init?(_ title: String, on screen: Screen, edge: ScreenEdge, depth: Double, content: View) {
        self.edge = edge
        let along = edge == .bottom
            ? Self.anchors(ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM, ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT, ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT)
            : Self.anchors(edge == .left ? ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT : ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT,
                           ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP, ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM)
        super.init(title, on: screen, size: edge == .bottom ? Size(0, depth) : Size(depth, 0), anchors: along, exclusive: 0, content: content)
    }
    /// Shows it. Say first what else belongs to the first picture.
    public func show() { begin() }
    public func setDepth(_ depth: Double) { setSize(edge == .bottom ? Size(0, depth) : Size(depth, 0)) }
    /// How much space windows leave free.
    public func setReserved(_ space: Double) { setExclusive(space) }
}

/// Covers a screen, below the Dock and above windows, and shows them through.
@_spi(Shell) public final class ScreenCover: LayerSurface {
    override var isTransparent: Bool { true }
    /// For what the kit does not know, in requests of the shell's own.
    public var wlSurface: OpaquePointer { surface }
    public init?(_ title: String, on screen: Screen, content: View) {
        super.init(title, on: screen, size: Size(0, 0), anchors: Self.anchors(
            ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP, ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM, ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT, ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT),
            exclusive: -1, content: content)
    }
    /// Shows it. Say first what else belongs to the first picture.
    public func show() { begin() }
}

/// Covers a screen below all windows, right above the wallpaper. Only the app
/// with the files on the desktop may have it. A click gives it the keyboard.
@_spi(Shell) public final class ScreenFloor: LayerSurface {
    override var isTransparent: Bool { true }
    public init?(_ title: String, on screen: Screen, content: View) {
        super.init(title, on: screen, size: Size(0, 0), anchors: Self.anchors(
            ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP, ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM, ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT, ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT),
            exclusive: -1, content: content, isBehind: true)
        begin()
    }
    /// As in a window, the menus of the app come first.
    override func keyDown(_ event: KeyEvent) {
        let menuBar = Application.shared.menuBar
        if event.modifiers.contains(.command), menuBar.perform(event) { return }
        if focusedViewTakes(event) { return }
        if !event.modifiers.contains(.command), menuBar.perform(event) { return }
        if event.key == .character("q"), event.modifiers == .command { return Application.shared.quit() }
        onKeyDown(event)
    }
}

/// A panel in the middle of a screen, or at a distance from its top, above
/// everything. It has the keyboard only if it asks.
@_spi(Shell) public final class ScreenPanel: LayerSurface {
    override var isTransparent: Bool { true }
    public init?(_ title: String, on screen: Screen, size: Size, fromTop: Double? = nil, content: View) {
        super.init(title, on: screen, size: size, anchors: fromTop == nil ? Self.anchors() : Self.anchors(ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP), exclusive: -1, content: content, isLoose: true)
        if let fromTop { setMargin(top: fromTop, bottom: 0) }
    }
    /// In a corner at the top: where languages that run from left to right end,
    /// or the other one. A height of 0 reaches down to the bottom.
    public init?(_ title: String, atEndOf screen: Screen, size: Size, fromTop: Double, fromSide: Double = 0, content: View) {
        let side = Theme.isRightToLeft ? ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT : ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT
        let anchors = size.height > 0 ? Self.anchors(ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP, side)
            : Self.anchors(ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP, side, ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM)
        super.init(title, on: screen, size: size, anchors: anchors, exclusive: -1, content: content, isLoose: true)
        setMargin(top: fromTop, left: Theme.isRightToLeft ? fromSide : 0, right: Theme.isRightToLeft ? 0 : fromSide, bottom: 0)
    }
    /// In the corner at the bottom where languages that run from left to right
    /// end, or the other one.
    public init?(_ title: String, atBottomEndOf screen: Screen, size: Size, fromBottom: Double, fromSide: Double, content: View) {
        let side = Theme.isRightToLeft ? ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT : ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT
        super.init(title, on: screen, size: size, anchors: Self.anchors(ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM, side), exclusive: -1, content: content, isLoose: true)
        setMargin(left: Theme.isRightToLeft ? fromSide : 0, right: Theme.isRightToLeft ? 0 : fromSide, bottom: fromBottom)
    }
    /// Shows it. Say first which parts the mouse meets.
    public func show() { begin() }
}

/// A picture that hangs on the mouse, above everything. It is placed by the
/// coordinates of a strip, as that is where the mouse is followed.
@_spi(Shell) public final class LoosePicture: LayerSurface {
    private let strip: ScreenStrip
    override var isTransparent: Bool { true }
    public init?(over strip: ScreenStrip, size: Size, at p: Point, content: View) {
        self.strip = strip
        super.init("", on: strip.screen, size: size, anchors: Self.anchors(ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM,
            strip.edge == .right ? ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT : ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT),
            exclusive: -1, content: content, isLoose: true)
        touchable = []
        move(to: p)
        wl_surface_commit(surface)
    }
    /// Moves its top left corner.
    public func move(to p: Point) {
        let size = currentSize, bottom = strip.currentSize.height - p.y - size.height
        if strip.edge == .right { setMargin(right: strip.currentSize.width - p.x - size.width, bottom: bottom) }
        else { setMargin(left: p.x, bottom: bottom) }
    }
}
