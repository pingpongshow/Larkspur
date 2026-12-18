import CGraphics
import CWayland
import Foundation

/// A surface on the screen with views on it: a window, or a menu that opens
/// from one. It draws them and gives them the mouse.
public class SurfaceHost {
    let surface: OpaquePointer
    /// Nil for what is neither a window nor a menu.
    let xdgSurface: OpaquePointer?
    private var viewport: OpaquePointer?
    private var fractionalScale: OpaquePointer?
    let root = View()
    private let materials: MaterialLayer

    public internal(set) var size: Size
    var pendingSize: Size?
    /// Pixels per point.
    @_spi(Shell) public private(set) var scale = 1.0
    var pixelScale: Double { scale }
    private(set) var isConfigured = false
    public private(set) var isClosed = false

    private var drawing: DrawingSurface?
    var needsLayout = true
    private var isAnimating = false
    var needsCommit = false
    private var dirty = Rect(0, 0, 0, 0)
    /// What each recent frame changed, newest first, to bring old buffers up to date.
    private var history: [Rect] = []
    private var frameCallback: OpaquePointer?
    private var lastFrameTime: Double?

    private var hovered: View?
    /// Gets the rest of a movement that it took the beginning of.
    private weak var scrolling: View?
    private var lastWheel = 0.0
    private weak var magnifying: View?
    private var pointer: Point?
    private var didScroll = false
    var pressed: View?

    // What differs between windows and menus.
    /// The window this is, or belongs to.
    var window: Window? { nil }
    /// The window or bar this is, or that a menu opened from.
    var base: BaseHost? { nil }
    var cornerRadius: Double { Theme.cornerRadius }
    /// How much of it shows, with all that lies behind its views. Costs no drawing.
    var opacity = 1.0 {
        didSet {
            guard opacity != oldValue, let manager = Application.shared.alphaModifier else { return }
            let object = alpha ?? wp_alpha_modifier_v1_get_surface(manager, surface)
            alpha = object
            wp_alpha_modifier_surface_v1_set_multiplier(object, UInt32(max(0, min(1, opacity)) * Double(UInt32.max)))
            needsCommit = true
        }
    }
    private var alpha: OpaquePointer?
    /// The window server draws its border, as that of glass.
    var hasGlassEdge: Bool { false }
    /// Only its views can be seen, with nothing behind them.
    var isTransparent: Bool { false }
    func placeViews() {}
    func contentChanged() {}
    func keyDown(_ event: KeyEvent) {}
    func keyUp(_ event: KeyEvent) {}
    func resizeEdges(at p: Point) -> UInt32 { 0 }
    func beginResize(at p: Point) -> Bool { false }

    init(size: Size, isXdg: Bool = true) {
        let app = Application.shared
        self.size = size
        surface = wl_compositor_create_surface(app.compositor)
        xdgSurface = isXdg ? xdg_wm_base_get_xdg_surface(app.wmBase, surface) : nil
        materials = MaterialLayer(surface: surface)
        root.rootHost = self
        // The app keeps the host alive until `destroy()` removes these objects.
        app.register(self)
        let me = Unmanaged.passUnretained(self).toOpaque()
        if let xdgSurface { xdg_surface_add_listener(xdgSurface, Self.surfaceListener, me) }
        if let viewporter = app.viewporter, let manager = app.fractionalScale {
            viewport = wp_viewporter_get_viewport(viewporter, surface)
            fractionalScale = wp_fractional_scale_manager_v1_get_fractional_scale(manager, surface)
            wp_fractional_scale_v1_add_listener(fractionalScale, Self.scaleListener, me)
        }
    }

    /// `role` removes the object that makes this a window or a menu.
    func destroy(role: () -> Void) {
        guard !isClosed else { return }
        isClosed = true
        Application.shared.unregister(self)
        releaseGPU()
        if let frameCallback { wl_callback_destroy(frameCallback) }
        if let alpha { wp_alpha_modifier_surface_v1_destroy(alpha) }
        if let fractionalScale { wp_fractional_scale_v1_destroy(fractionalScale) }
        if let viewport { wp_viewport_destroy(viewport) }
        materials.removeAll()
        role()
        if let xdgSurface { xdg_surface_destroy(xdgSurface) }
        wl_surface_destroy(surface)
    }

    // MARK: Drawing

    /// The parts that the mouse meets; nil for all. Changes with the next frame.
    @_spi(Shell) public var touchable: [Rect]? {
        didSet {
            guard touchable != oldValue else { return }
            needsCommit = true
            touchChanged = true
        }
    }
    private var touchChanged = false
    private func updateTouch() {
        guard touchChanged else { return }
        touchChanged = false
        guard let touchable else { return wl_surface_set_input_region(surface, nil) }
        guard let region = wl_compositor_create_region(Application.shared.compositor) else { return }
        for r in touchable {
            let (left, top) = (r.x.rounded(.down), r.y.rounded(.down))
            let (right, bottom) = ((r.x + r.width).rounded(.up), (r.y + r.height).rounded(.up))
            wl_region_add(region, Int32(left), Int32(top), Int32(right - left), Int32(bottom - top))
        }
        wl_surface_set_input_region(surface, region)
        wl_region_destroy(region)
    }
    /// Runs before a frame is sent, for requests that belong to it. It can be
    /// one without new pixels.
    @_spi(Shell) public var willCommit: () -> Void = {}
    @_spi(Shell) public func setNeedsCommit() { needsCommit = true }

    func setNeedsLayout() { needsLayout = true }
    func invalidate(_ rect: Rect) {
        dirty = dirty.union(rect)
        contentChanged()
    }
    func themeChanged() {
        root.forEachView { $0.themeChanged() }
        invalidate(Rect(size: size))
    }

    func releaseGPU() {
        drawing = nil
        history.removeAll()
        invalidate(Rect(size: size))
    }

    private func makeSurface(_ width: Int, _ height: Int) -> DrawingSurface {
        if let gpu = Application.shared.gpu, let s = GPUSurface(gpu: gpu, surface: surface, width: width, height: height) {
            return s
        }
        return SoftwareSurface(surface: surface)
    }

    /// Draws at most once per displayed frame, and only what changed.
    func drawIfNeeded() {
        // A new size is drawn at once: the server asks for the next one only
        // after it has this one, so this cannot run ahead of the screen.
        guard isConfigured, frameCallback == nil || needsCommit, !isClosed else { return }
        guard needsLayout || isAnimating || needsCommit || !dirty.isEmpty else { return }
        let now = EventLoop.now
        // After a pause, start the clock again so animations do not skip ahead.
        let dt = lastFrameTime.map { min(now - $0, 1.0 / 20) } ?? 1.0 / 120

        let bounds = Rect(size: size)
        if needsLayout {
            needsLayout = false
            root.frame = bounds
            placeViews()
            root.forEachView { $0.layout() }
        }
        var animating = false
        root.forEachView { if $0.animate(by: dt) { animating = true } }
        isAnimating = animating
        // Something else is under the mouse now.
        if didScroll {
            didScroll = false
            if let pointer, pressed == nil { pointerMoved(to: pointer, Application.shared.modifiers) }
        }
        lastFrameTime = animating ? now : nil

        // A view may have closed it, such as one that has gone out of sight.
        guard !isClosed else { return }
        let changed = dirty.intersects(bounds)
        dirty = changed ? dirty : Rect(0, 0, 0, 0)
        guard changed else {
            // Accept a new configuration even when it changes no pixels.
            if needsCommit { updateTouch(); willCommit(); wl_surface_commit(surface); needsCommit = false }
            return
        }

        let (width, height) = (Int((size.width * scale).rounded()), Int((size.height * scale).rounded()))
        let target = drawing ?? makeSurface(width, height)
        drawing = target
        guard let (canvas, age) = target.begin(width: width, height: height) else {
            if target.isLost { Application.shared.gpuLost() } // Else a buffer will come free.
            return
        }
        // An older buffer also lacks what the frames since then changed.
        let redraw = age > 0 && age <= history.count + 1
            ? history.prefix(age - 1).reduce(dirty) { $0.union($1) } : bounds
        draw(on: canvas, bounds: bounds, redraw: redraw, width, height)
        materials.update(root, size: size, scale: scale, radius: cornerRadius, isTransparent: isTransparent)
        updateTouch()
        willCommit()

        if let frameCallback { wl_callback_destroy(frameCallback) }
        frameCallback = wl_surface_frame(surface)
        wl_callback_add_listener(frameCallback, Self.frameListener, Unmanaged.passUnretained(self).toOpaque())
        if let xdgSurface {
            // One that reaches past its frame gets no shadow from the server.
            let margin: Int32 = isTransparent ? 1 : 0
            xdg_surface_set_window_geometry(xdgSurface, margin, margin, Int32(size.width) - 2 * margin, Int32(size.height) - 2 * margin)
        }
        if let viewport { wp_viewport_set_destination(viewport, Int32(size.width), Int32(size.height)) }
        let damage = pixels(age == 0 || history.isEmpty ? bounds : dirty, width, height)
        history.insert(dirty, at: 0)
        if history.count > 4 { history.removeLast() }
        dirty = Rect(0, 0, 0, 0)
        needsCommit = false
        if !target.end(damage: damage) { return Application.shared.gpuLost() }
        FrameStats.record(seconds: EventLoop.now - now)
    }

    private func draw(on canvas: Canvas, bounds: Rect, redraw: Rect, _ width: Int, _ height: Int) {
        let c = canvas.handle
        let clip = pixels(redraw, width, height)
        mg_canvas_save(c)
        mg_canvas_clip_pixels(c, clip)
        mg_canvas_clear(c, mg_color())
        mg_canvas_scale(c, Float(Double(width) / size.width), Float(Double(height) / size.height))
        let radius = cornerRadius
        // Views just outside the area may reach into it by a fraction of a pixel.
        let dirty = redraw.insetBy(-2)
        canvas.clipped(to: bounds, radius: radius) {
            if !isTransparent { canvas.fill(bounds, Theme.current.windowBackground) }
            root.drawTree(canvas, dirty: dirty)
        }
        if radius > 0, !(hasGlassEdge && Application.shared.materialManager != nil) { canvas.stroke(bounds, radius: radius, width: 1 / scale, Theme.current.windowEdge) }
        mg_canvas_restore(c)
    }

    /// Whole pixels covering a rectangle, within the buffer.
    private func pixels(_ r: Rect, _ width: Int, _ height: Int) -> mg_irect {
        let left = max(0, Int((r.x * scale).rounded(.down)) - 1), top = max(0, Int((r.y * scale).rounded(.down)) - 1)
        let right = min(width, Int(((r.x + r.width) * scale).rounded(.up)) + 1)
        let bottom = min(height, Int(((r.y + r.height) * scale).rounded(.up)) + 1)
        return mg_irect(x: Int32(left), y: Int32(top), width: Int32(max(0, right - left)), height: Int32(max(0, bottom - top)))
    }

    // MARK: Mouse

    private func event(_ view: View, _ p: Point, _ modifiers: Modifiers, _ clicks: Int) -> MouseEvent {
        var out = MouseEvent(location: view.convertFromWindow(p), modifiers: modifiers, clickCount: clicks)
        out.isTouch = Application.shared.isDeliveringTouch
        return out
    }

    func contentScrolled() { didScroll = true }

    func pointerMoved(to p: Point, _ modifiers: Modifiers) {
        pointer = p
        if let pressed { return pressed.mouseDragged(event(pressed, p, modifiers, 1)) }
        let target = root.hitTest(p)
        if target !== hovered {
            hovered?.mouseExited()
            hovered = target
            target?.mouseEntered()
        }
        var view = root.deepestView(at: p)
        passInside(view)
        while let v = view {
            v.mouseMoved(event(v, p, modifiers, 0))
            view = v.superview
        }
        let edges = resizeEdges(at: p)
        let shape: CursorShape = switch edges {
            case 0: target?.cursor ?? .arrow
            case 1, 2: .resizeVertical
            case 4, 8: .resizeHorizontal
            case 5, 10: .resizeDiagonalDown
            default: .resizeDiagonalUp
        }
        Application.shared.setCursor(shape)
    }

    func cursorChanged(_ view: View) {
        guard !isClosed, let pointer, hovered === view, pressed == nil, resizeEdges(at: pointer) == 0 else { return }
        Application.shared.setCursor(view.cursor)
    }

    /// Offers an event to the views at a point, from front to back.
    private func offer(at p: Point, _ take: (View, Point) -> Bool) -> View? {
        var view = root.deepestView(at: p)
        while let v = view, !take(v, v.convertFromWindow(p)) { view = v.superview }
        return view
    }

    func scroll(_ event: ScrollEvent) {
        let p = event.location
        func deliver(_ view: View, bounces: Bool) -> Bool {
            var event = event
            event.location = view.convertFromWindow(p)
            event.mayBounce = bounces
            return view.scroll(event)
        }
        func find() -> View? {
            offer(at: p) { view, _ in deliver(view, bounces: false) } ?? offer(at: p) { view, _ in deliver(view, bounces: true) }
        }
        switch event.phase {
        case .began: scrolling = find()
        case .changed: if let scrolling { _ = deliver(scrolling, bounces: true) }
        case .ended:
            if let scrolling { _ = deliver(scrolling, bounces: true) }
            scrolling = nil
        case .wheel:
            // Reaching the end of a list must not start to scroll the page.
            if event.time - lastWheel < 0.35, let scrolling { _ = deliver(scrolling, bounces: true) } else { scrolling = find() }
            lastWheel = event.time
        case .rested: haltScrolling()
        }
    }

    private func haltScrolling() { root.forEachView { ($0 as? ScrollView)?.halt() } }

    /// A view took the beginning of a movement and gets the rest.
    var isScrolling: Bool { scrolling != nil }

    /// A finger came down: content that glides stops, as a finger on it would stop it.
    /// Returns whether any did.
    func stopGliding() -> Bool {
        var any = false
        root.forEachView { view in
            if let scroller = view as? ScrollView, scroller.isGliding { any = true; scroller.halt() }
        }
        return any
    }

    func magnify(_ event: MagnifyEvent) {
        func deliver(_ view: View) -> Bool {
            var event = event
            event.location = view.convertFromWindow(event.location)
            return view.magnify(event)
        }
        if event.phase == .began { magnifying = offer(at: event.location) { view, _ in deliver(view) } }
        else if let magnifying { _ = deliver(magnifying) }
    }

    /// The right button, or two fingers: the front-most view that has a menu shows it.
    func contextClick(at p: Point, _ modifiers: Modifiers) {
        var menu: Menu?
        let view = offer(at: p) { view, _ in
            if view.contextPressed(event(view, p, modifiers, 1)) { return true }
            menu = view.menu(for: event(view, p, modifiers, 1))
            return menu != nil
        }
        if let menu, let view { menu.open(at: view.convertFromWindow(p), in: view) }
    }

    func pointerLeft() {
        pointer = nil
        hovered?.mouseExited()
        hovered = nil
        pressed = nil
        passInside(nil)
    }
    /// The view under the mouse and all that it lies in.
    private var inside: [View] = []
    private func passInside(_ deepest: View?) {
        let new = Array(sequence(state: deepest) { view in defer { view = view?.superview }; return view })
        guard new.count != inside.count || zip(new, inside).contains(where: { $0 !== $1 }) else { return }
        let old = inside
        inside = new
        for view in old where !new.contains(where: { $0 === view }) { view.mouseInside(false) }
        for view in new where !old.contains(where: { $0 === view }) { view.mouseInside(true) }
    }

    func otherButton(_ button: View.OtherButton, pressed isDown: Bool, at p: Point, _ modifiers: Modifiers) {
        var next = root.hitTest(p)
        while let view = next {
            if view.otherButton(button, pressed: isDown, event(view, p, modifiers, 1)) { return }
            next = view.superview
        }
    }
    func pointerButton(pressed isDown: Bool, at p: Point, _ modifiers: Modifiers, clickCount: Int) {
        if isDown {
            haltScrolling()
            if beginResize(at: p) { return }
            let target = root.hitTest(p)
            pressed = target
            if let target, target.takesFocusOnClick { base?.focus(target) }
            if let target { target.mouseDown(event(target, p, modifiers, clickCount)) }
        } else if let view = pressed {
            pressed = nil
            view.mouseUp(event(view, p, modifiers, clickCount))
            if !isClosed { pointerMoved(to: p, modifiers) }
        }
    }

    func viewWillDisappear(_ view: View) {
        if hovered?.isDescendant(of: view) == true { hovered = nil }
        inside.removeAll { $0.isDescendant(of: view) }
        if pressed?.isDescendant(of: view) == true { pressed = nil }
        if scrolling?.isDescendant(of: view) == true { scrolling = nil }
        if magnifying?.isDescendant(of: view) == true { magnifying = nil }
    }

    // MARK: Server events

    /// The server said how large to be; the size is in `pendingSize`.
    func configured() {
        if let new = pendingSize, new != size {
            size = new
            needsLayout = true
            history.removeAll()
            invalidate(Rect(size: size))
        }
        pendingSize = nil
        if !isConfigured {
            isConfigured = true
            invalidate(Rect(size: size))
        }
        needsCommit = true
    }

    private static func from(_ data: UnsafeMutableRawPointer?) -> SurfaceHost {
        Unmanaged.fromOpaque(data!).takeUnretainedValue()
    }

    private static let surfaceListener = Listeners.make(xdg_surface_listener(
        configure: { data, surface, serial in
            xdg_surface_ack_configure(surface, serial)
            from(data).configured()
        }))

    private static let scaleListener = Listeners.make(wp_fractional_scale_v1_listener(
        preferred_scale: { data, _, scale in
            let window = from(data)
            let new = Double(scale) / 120
            guard new > 0, new != window.scale else { return }
            window.scale = new
            window.history.removeAll()
            window.invalidate(Rect(size: window.size))
        }))

    private static let frameListener = Listeners.make(wl_callback_listener(
        done: { data, callback, _ in
            wl_callback_destroy(callback)
            from(data).frameCallback = nil
        }))
}

/// Draw times, printed at exit when LARKSPUR_KIT_STATS is set.
public enum FrameStats {
    private static let enabled = ProcessInfo.processInfo.environment["LARKSPUR_KIT_STATS"] != nil
    private static var samples: [Double] = []

    static func record(seconds: Double) { if enabled { samples.append(seconds * 1000) } }

    public static func report() {
        guard enabled, !samples.isEmpty else { return }
        let sorted = samples.sorted()
        let at = { (p: Double) in sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))] }
        print(String(format: "app draw time: n=%d median=%.2f p95=%.2f p99=%.2f max=%.2f ms (%@)",
                     sorted.count, at(0.5), at(0.95), at(0.99), at(1), Application.shared.rendererName))
    }
}
