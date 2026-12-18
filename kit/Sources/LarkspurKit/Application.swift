import CGraphics
import CWayland
import Foundation

/// The connection to the window server, shared by all windows of an app.
public final class Application {
    public static let shared = Application()

    @_spi(Shell) public let loop = EventLoop()
    @_spi(Shell) public let display: OpaquePointer
    /// Nil when drawing in software.
    private(set) var gpu: OpaquePointer?
    private(set) var compositor: OpaquePointer!
    @_spi(Shell) public private(set) var shm: OpaquePointer!
    private(set) var wmBase: OpaquePointer!
    private(set) var seat: OpaquePointer!
    private(set) var viewporter: OpaquePointer?
    private(set) var fractionalScale: OpaquePointer?
    private(set) var alphaModifier: OpaquePointer?
    private var cursorShapes: OpaquePointer?
    private(set) var idleInhibitor: OpaquePointer?
    private(set) var dataDevices: OpaquePointer?
    private var textInputs: OpaquePointer?
    private var appManager: OpaquePointer?
    private(set) var materialManager: OpaquePointer?
    private(set) var windowManager: OpaquePointer?
    private var appObject: OpaquePointer?
    private(set) var layerShell: OpaquePointer?
    private(set) var activation: OpaquePointer?
    private(set) var exporter: OpaquePointer?, importer: OpaquePointer?
    /// For the shell: what else the window server offers.
    var onGlobal: (_ registry: OpaquePointer, _ name: UInt32, _ interface: String) -> Void = { _, _, _ in }
    private var globals: [(registry: OpaquePointer, name: UInt32, interface: String)] = []

    /// The screens, in no particular order.
    public private(set) var screens: [Screen] = []
    @_spi(Shell) public var onScreensChange: () -> Void = {}

    /// Asked to quit, with Command-Q for example. Return false to stay open.
    public var shouldQuit: () -> Bool = { true }
    /// Chosen while no window is open.
    public var onReopen: () -> Void = {}
    /// The name in the menu bar.
    /// Set it before the app runs if it is not that of the program.
    public var name = ProcessInfo.processInfo.processName
    /// What the window server and the Dock know its windows by: the program,
    /// unless it runs as another one, such as a site that is an app of its own.
    /// Set it before the first window opens.
    public var id = ProcessInfo.processInfo.processName
    /// The name of its icon, as the Dock finds it: ours are org.larkspur and the program's name.
    public var iconName: String?
    /// Shown in the window about the app.
    public var version = "", copyright = ""
    /// Opens the app's settings. Adds an item for it to the app's menu.
    public var onSettings: (() -> Void)?
    /// Goes on when the last window closes, as document apps do. The user
    /// quits it from its menu, or opens a new window through `onReopen`.
    public var staysWithoutWindows = false
    /// Works unseen: neither the Dock nor the menu bar shows it. Set it before anything else.
    @_spi(Shell) public static var isService = false
    /// The shell never quits.
    @_spi(Shell) public var staysOpen = false

    private(set) var inputMethod: InputMethod?
    private let keyboard = Keyboard()
    private var keyboardHandle: OpaquePointer?
    private var pointerHandle: OpaquePointer?
    private var touchHandle: OpaquePointer?
    private lazy var touches = TouchTracker(app: self)
    /// Where the mouse is, while a finger stands in for it.
    private var mouseHost: SurfaceHost?
    private var mouseLocation = Point(0, 0)
    private var gestures: OpaquePointer?
    private var pinch: OpaquePointer?
    private var hold: OpaquePointer?
    private var axes = AxisFrame()
    private var fingersScroll = false
    /// The keys held down now.
    @_spi(Shell) public var modifiers: Modifiers { keyboard.modifiers }
    @_spi(Shell) public var isCapsLocked: Bool { keyboard.isCapsLocked }
    /// Runs after a modifier key was pressed, let go of or locked.
    @_spi(Shell) public var onModifiersChange: () -> Void = {}
    private var cursorDevice: OpaquePointer?
    private var pointerSerial: UInt32 = 0
    private var shownCursor: CursorShape?

    private var hosts: [OpaquePointer: SurfaceHost] = [:]
    public var windows: [Window] { hosts.values.compactMap { $0 as? Window } }
    private var pointerHost: SurfaceHost?
    /// What has the keyboard: a window, or a menu on it.
    private var keyHost: SurfaceHost? {
        didSet {
            if let window = keyWindow { (lastKeyWindow, lastFloor) = (window, nil) } else if let floor = keyBase as? ScreenFloor { lastFloor = floor }
            guard keyHost?.base !== oldValue?.base else { return }
            oldValue?.base?.keyStatusChanged()
            keyHost?.base?.keyStatusChanged()
        }
    }
    /// The window or bar with the keyboard.
    var keyBase: BaseHost? { keyHost?.base }
    private weak var lastKeyWindow: Window?, lastFloor: ScreenFloor?
    /// The window that commands are for. A menu of the menu bar may have the
    /// keyboard at the moment.
    @_spi(Shell) public var activeWindow: Window? { lastFloor != nil ? nil : keyWindow ?? lastKeyWindow.flatMap { $0.isActive && !$0.isClosed ? $0 : nil } }
    /// What commands are for: the window, or else the desktop.
    @_spi(Shell) public var commandBase: BaseHost? { lastFloor.flatMap { $0.isClosed ? nil : $0 } ?? activeWindow }
    /// The window with the keyboard.
    var keyWindow: Window? { keyHost?.window }
    /// The app's menus in the menu bar, whose shortcuts work in every window.
    /// The menu with the app's name and the standard ones are added to it. To
    /// extend those, use `MenuItem.file` and the like.
    public var mainMenu: Menu? { didSet { menuBar.changed() } }
    /// What the app adds to the menu of its icon in the Dock.
    public var dockMenu: Menu? { didSet { menuBar.changed() } }
    private(set) lazy var menuBar = AppMenuBar()
    private var pointerLocation = Point(0, 0)
    private var lastClick: (time: UInt32, location: Point, count: Int)?
    private(set) var lastSerial: UInt32 = 0
    /// Of the last press of a mouse button.
    private(set) var pressSerial: UInt32 = 0
    private var running = true

    private init() {
        // Writing to an app that closed its end must not kill this one.
        signal(SIGPIPE, SIG_IGN)
        guard let display = wl_display_connect(nil) else {
            // Nothing is wrong with the app, so this is no crash.
            FileHandle.standardError.write(Data("There is no window server to show this on. Is WAYLAND_DISPLAY set?\n".utf8))
            exit(69)
        }
        self.display = display
        let registry = wl_display_get_registry(display)
        wl_registry_add_listener(registry, Self.registryListener, me)
        wl_display_roundtrip(display)
        guard compositor != nil, shm != nil, wmBase != nil, seat != nil else {
            fatalError("The window server lacks a required interface")
        }
        // Before any window, so that the keyboard arrives unchanged from the start.
        if let appManager, !Self.isService {
            appObject = larkspur_app_manager_v1_create_app(appManager, Bundle.main.bundleIdentifier ?? name, name)
            larkspur_app_v1_add_listener(appObject, Self.appListener, me)
        }
        xdg_wm_base_add_listener(wmBase, Self.wmBaseListener, nil)
        wl_seat_add_listener(seat, Self.seatListener, me)
        if let dataDevices { Clipboard.shared.connect(manager: dataDevices, seat: seat) }
        if let textInputs { inputMethod = InputMethod(manager: textInputs, seat: seat) }
        if ProcessInfo.processInfo.environment["LARKSPUR_SOFTWARE"] == nil {
            gpu = mg_context_create(UnsafeMutableRawPointer(display))
        }
        wl_display_roundtrip(display)
    }

    /// `shared` is never freed, so C may hold on to it.
    private var me: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    /// For diagnostics: the GPU in use, or "software".
    public var rendererName: String { gpu.map { String(cString: mg_context_renderer($0)) } ?? "software" }

    /// Runs until every window has closed or `quit()` is called.
    public func run() {
        while running, staysOpen || staysWithoutWindows || hosts.values.contains(where: { $0 is Window }) {
            menuBar.exportIfChanged()
            // One may close another, or itself.
            for host in Array(hosts.values) where !host.isClosed {
                host.drawIfNeeded()
                if !host.isClosed { (host as? BaseHost)?.updateAccessibility() }
            }
            // Submitting a frame can read events ahead of us. Handle them and
            // draw again before sleeping, or their effect would go unseen.
            if wl_display_prepare_read(display) != 0 {
                check(wl_display_dispatch_pending(display))
                continue
            }
            // If the server is busy, wait until it can take more from us.
            var events = Int16(POLLIN)
            if wl_display_flush(display) < 0 {
                if errno == EAGAIN { events |= Int16(POLLOUT) } else { connectionLost() }
            }
            let ready = loop.wait(display: wl_display_get_fd(display), events: events)
            if ready & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                check(wl_display_read_events(display))
            } else {
                wl_display_cancel_read(display)
            }
            check(wl_display_dispatch_pending(display))
            loop.runTimers()
        }
        for window in windows { window.close() }
        wl_display_flush(display)
    }

    public func quit() { finish(); running = false }
    /// Does now what was to be done soon, such as saving settings.
    private func finish() { let last = endings; endings = []; for action in last { action() } }
    private var endings: [() -> Void] = []
    /// Runs when the app ends, unless it is stopped from outside.
    public func atEnd(_ action: @escaping () -> Void) { endings.append(action) }
    /// Quits unless the app objects, as with unsaved work.
    public func requestQuit() { if shouldQuit() { quit() } }

    /// Calls `found` for everything the window server offers, now and later.
    @_spi(Shell) public func forEachGlobal(_ found: @escaping (_ registry: OpaquePointer, _ name: UInt32, _ interface: String) -> Void) {
        for global in globals { found(global.registry, global.name, global.interface) }
        onGlobal = found
    }
    func sendMenu(_ fd: Int32, size: Int, serial: UInt32) {
        guard let appObject, larkspur_app_v1_get_version(appObject) >= 2 else { return }
        larkspur_app_v1_set_menu(appObject, fd, UInt32(size), serial)
    }
    /// All keys come here, also those that the window server has a use for.
    func captureKeys(_ active: Bool) {
        if let appObject, larkspur_app_v1_get_version(appObject) >= 3 { larkspur_app_v1_capture_keys(appObject, active ? 1 : 0) }
    }
    func menuUsed(_ item: UInt32) {
        if let appObject, larkspur_app_v1_get_version(appObject) >= 2 { larkspur_app_v1_menu_used(appObject, item) }
    }
    /// A short text on the app's icon in the Dock, such as a number of messages.
    public var badge: String? {
        didSet {
            guard badge != oldValue, let appObject, larkspur_app_v1_get_version(appObject) >= 2 else { return }
            larkspur_app_v1_set_badge(appObject, badge ?? "")
        }
    }
    /// Shows a drawing as the app's icon in the Dock while it runs, as Activity
    /// Monitor shows its graphs there. The canvas is 64 units square, the size
    /// of an icon with its margins. Nil gives back the usual icon.
    public func setDockIcon(_ draw: ((Canvas) -> Void)?) {
        guard let appObject, larkspur_app_v1_get_version(appObject) >= 5 else { return }
        let side = 256
        var pixels: [UInt32] = []
        if let draw {
            guard let drawn = Image.render(width: side, height: side, scale: Double(side) / 64, draw) else { return }
            pixels = drawn
        }
        let fd = cwl_shared_memory(max(1, pixels.count * 4))
        guard fd >= 0 else { return }
        defer { close(fd) }
        let sent = pixels.withUnsafeBytes { $0.isEmpty ? 0 : pwrite(fd, $0.baseAddress, $0.count, 0) }
        guard sent == pixels.count * 4 else { return }
        let n = pixels.isEmpty ? 0 : UInt32(side)
        larkspur_app_v1_set_icon(appObject, fd, n, n)
    }
    /// Only for the app with the files on the desktop: the wallpaper was clicked
    /// where no file lies, so the windows step aside, or come back.
    @_spi(Shell) public func desktopClicked() {
        if let appObject, larkspur_app_v1_get_version(appObject) >= 4 { larkspur_app_v1_desktop_clicked(appObject) }
    }
    /// Lets the app's icon jump in the Dock if the app is not in use.
    public func requestAttention() {
        if let appObject, larkspur_app_v1_get_version(appObject) >= 2 { larkspur_app_v1_request_attention(appObject) }
    }
    /// Hides every window of the app until it is chosen again.
    public func hide() { if let appObject { larkspur_app_v1_hide(appObject) } }

    private func check(_ result: Int32) { if result < 0 { connectionLost() } }
    private func connectionLost() -> Never {
        let code = wl_display_get_error(display)
        FileHandle.standardError.write(Data("Lost the window server: \(String(cString: strerror(code)))\n".utf8))
        finish()
        exit(1)
    }

    /// After a GPU reset every window carries on in software.
    func gpuLost() {
        guard let gpu else { return }
        FileHandle.standardError.write(Data("The GPU was reset; drawing in software\n".utf8))
        for host in hosts.values { host.releaseGPU() }
        mg_context_destroy(gpu)
        self.gpu = nil
    }

    func host(of surface: OpaquePointer?) -> SurfaceHost? { surface.flatMap { hosts[$0] } }
    func register(_ host: SurfaceHost) { hosts[host.surface] = host }
    func unregister(_ host: SurfaceHost) {
        hosts[host.surface] = nil
        if pointerHost === host { pointerHost = nil }
        if keyHost === host {
            keyHost = nil
            keyboard.focusLost()
            inputMethod?.setClient(nil)
        }
    }
    func themeChanged() { for host in hosts.values { host.themeChanged() } }

    /// The window whose view gets what is typed. In a menu, none does.
    private var typingHost: BaseHost? { keyHost as? BaseHost ?? (keyHost as? Popover)?.base }
    func textFocusChanged(in host: BaseHost) {
        if let client = typingHost, client === host { inputMethod?.setClient(host.focusedView as? TextInputClient) }
    }

    /// Typing hides the pointer so it does not cover the text; moving the
    /// mouse brings it back.
    func hideCursorUntilMoved() {
        guard pointerHost != nil, let pointerHandle else { return }
        wl_pointer_set_cursor(pointerHandle, pointerSerial, nil, 0, 0)
        shownCursor = nil
    }

    func setCursor(_ shape: CursorShape) {
        guard shape != shownCursor, let cursorDevice else { return }
        if shape == .hidden { hideCursorUntilMoved(); shownCursor = .hidden; return }
        shownCursor = shape
        let value = switch shape {
            case .arrow: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT
            case .text: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT
            case .pointingHand: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER
            case .resizeHorizontal: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_EW_RESIZE
            case .resizeVertical: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NS_RESIZE
            case .resizeDiagonalDown: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NWSE_RESIZE
            case .resizeDiagonalUp: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NESW_RESIZE
            case .crosshair: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CROSSHAIR
            case .openHand: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_GRAB
            case .closedHand: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_GRABBING
            case .hidden: WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT
        }
        wp_cursor_shape_device_v1_set_shape(cursorDevice, pointerSerial, value.rawValue)
    }

    // MARK: Events

    private func bind(_ registry: OpaquePointer?, _ name: UInt32, _ interface: String, _ version: UInt32) {
        func bind(_ type: UnsafePointer<wl_interface>, _ max: UInt32) -> OpaquePointer {
            OpaquePointer(wl_registry_bind(registry, name, type, min(version, max)))
        }
        if let registry { globals.append((registry, name, interface)); onGlobal(registry, name, interface) }
        switch interface {
        case "wl_output" where version >= 4:
            screens.append(Screen(bind(cwl_wl_output(), 4), global: name))
            onScreensChange()
        case "zwlr_layer_shell_v1": layerShell = bind(cwl_zwlr_layer_shell_v1(), 4)
        case "wl_compositor": compositor = bind(cwl_wl_compositor(), 4)
        case "wl_shm": shm = bind(cwl_wl_shm(), 1)
        case "xdg_wm_base": wmBase = bind(cwl_xdg_wm_base(), 5)
        case "wl_seat": seat = bind(cwl_wl_seat(), 8)
        case "wl_data_device_manager": dataDevices = bind(cwl_wl_data_device_manager(), 3)
        case "larkspur_app_manager_v1": appManager = bind(cwl_larkspur_app_manager_v1(), 5)
        case "larkspur_material_manager_v1": materialManager = bind(cwl_larkspur_material_manager_v1(), 1)
        case "larkspur_window_manager_v1": windowManager = bind(cwl_larkspur_window_manager_v1(), 4)
        case "zxdg_exporter_v2": exporter = bind(cwl_zxdg_exporter_v2(), 1)
        case "zxdg_importer_v2": importer = bind(cwl_zxdg_importer_v2(), 1)
        case "xdg_activation_v1": activation = bind(cwl_xdg_activation_v1(), 1)
        case "wp_viewporter": viewporter = bind(cwl_wp_viewporter(), 1)
        case "wp_alpha_modifier_v1": alphaModifier = bind(cwl_wp_alpha_modifier_v1(), 1)
        case "wp_fractional_scale_manager_v1": fractionalScale = bind(cwl_wp_fractional_scale_manager_v1(), 1)
        case "wp_cursor_shape_manager_v1": cursorShapes = bind(cwl_wp_cursor_shape_manager_v1(), 1)
        case "zwp_idle_inhibit_manager_v1": idleInhibitor = bind(cwl_zwp_idle_inhibit_manager_v1(), 1)
        case "zwp_pointer_gestures_v1": gestures = bind(cwl_zwp_pointer_gestures_v1(), 3)
        case "zwp_text_input_manager_v3": textInputs = bind(cwl_zwp_text_input_manager_v3(), 1)
        default: break
        }
    }

    /// A mouse or keyboard was plugged in or removed.
    private func devicesChanged(_ capabilities: UInt32) {
        let hasPointer = capabilities & WL_SEAT_CAPABILITY_POINTER.rawValue != 0
        if hasPointer, pointerHandle == nil {
            pointerHandle = wl_seat_get_pointer(seat)
            wl_pointer_add_listener(pointerHandle, Self.pointerListener, me)
            if let cursorShapes { cursorDevice = wp_cursor_shape_manager_v1_get_pointer(cursorShapes, pointerHandle) }
            if let gestures {
                pinch = zwp_pointer_gestures_v1_get_pinch_gesture(gestures, pointerHandle)
                zwp_pointer_gesture_pinch_v1_add_listener(pinch, Self.pinchListener, me)
                if zwp_pointer_gestures_v1_get_version(gestures) >= 3 {
                    hold = zwp_pointer_gestures_v1_get_hold_gesture(gestures, pointerHandle)
                    zwp_pointer_gesture_hold_v1_add_listener(hold, Self.holdListener, me)
                }
            }
        } else if !hasPointer, let pointer = pointerHandle {
            if let cursorDevice { wp_cursor_shape_device_v1_destroy(cursorDevice) }
            if let pinch { zwp_pointer_gesture_pinch_v1_destroy(pinch) }
            if let hold { zwp_pointer_gesture_hold_v1_destroy(hold) }
            (pinch, hold) = (nil, nil)
            wl_pointer_release(pointer)
            (pointerHandle, cursorDevice) = (nil, nil)
            pointerLeft()
        }
        let hasTouch = capabilities & WL_SEAT_CAPABILITY_TOUCH.rawValue != 0
        if hasTouch, touchHandle == nil {
            touchHandle = wl_seat_get_touch(seat)
            wl_touch_add_listener(touchHandle, Self.touchListener, me)
        } else if !hasTouch, let handle = touchHandle {
            touches.cancel()
            wl_touch_release(handle)
            touchHandle = nil
        }
        let hasKeyboard = capabilities & WL_SEAT_CAPABILITY_KEYBOARD.rawValue != 0
        if hasKeyboard, keyboardHandle == nil {
            keyboardHandle = wl_seat_get_keyboard(seat)
            wl_keyboard_add_listener(keyboardHandle, Self.keyboardListener, me)
        } else if !hasKeyboard, let handle = keyboardHandle {
            wl_keyboard_release(handle)
            keyboardHandle = nil
            keyboard.focusLost()
        }
    }

    private func pointerEntered(_ surface: OpaquePointer?, _ p: Point, _ serial: UInt32) {
        lastSerial = serial
        pointerSerial = serial
        shownCursor = nil
        mouseHost = surface.flatMap { hosts[$0] }
        mouseLocation = p
        guard !touches.isActive else { return }
        pointerHost = mouseHost
        pointerLocation = p
        pointerHost?.pointerMoved(to: p, keyboard.modifiers)
    }
    private func pointerMoved(_ p: Point) {
        mouseLocation = p
        guard !touches.isActive else { return }
        pointerLocation = p
        pointerHost?.pointerMoved(to: p, keyboard.modifiers)
    }
    /// What a mouse or trackpad says about scrolling at one moment.
    private struct AxisFrame {
        var delta = Point(0, 0), clicks = Point(0, 0)
        var time: UInt32 = 0
        var isWheel = false, hasStopped = false, hasMoved = false
    }

    private func pointerFrame() {
        let frame = axes
        axes = AxisFrame()
        guard frame.hasMoved || frame.hasStopped else { return }
        func send(_ phase: ScrollEvent.Phase, _ delta: Point) {
            pointerHost?.scroll(ScrollEvent(phase: phase, location: pointerLocation, delta: delta, modifiers: keyboard.modifiers,
                                              time: Double(frame.time) / 1000))
        }
        if frame.isWheel {
            var clicks = frame.clicks == Point(0, 0) ? Point(frame.delta.x / 15, frame.delta.y / 15) : frame.clicks
            // A wheel only turns one way; Shift makes it sideways.
            if keyboard.modifiers.contains(.shift), clicks.x == 0 { clicks = Point(clicks.y, 0) }
            return send(.wheel, clicks)
        }
        if frame.hasMoved, frame.delta != Point(0, 0) {
            send(fingersScroll ? .changed : .began, frame.delta)
            fingersScroll = true
        } else if frame.hasStopped, fingersScroll {
            fingersScroll = false
            send(.ended, Point(0, 0))
        }
    }

    private func pointerLeft() {
        mouseHost = nil
        guard !touches.isActive else { return }
        if fingersScroll {
            fingersScroll = false
            pointerHost?.scroll(ScrollEvent(phase: .ended, location: pointerLocation, delta: Point(0, 0), modifiers: [], time: .infinity))
        }
        pointerHost?.pointerLeft()
        pointerHost = nil
    }
    /// Whether a button of the mouse was used after the last key.
    @_spi(Shell) public private(set) var lastEventWasMouse = false
    private func pointerButton(_ button: UInt32, pressed: Bool, _ serial: UInt32, _ time: UInt32, clicks: Int? = nil) {
        lastSerial = serial
        lastEventWasMouse = true
        if pressed { pressSerial = serial }
        let isLeft = button == 0x110, isRight = button == 0x111
        // With a menu open, a click elsewhere only closes it.
        if pressed, let menu = MenuSession.current, !(pointerHost is MenuPopup) {
            // The menu bar itself knows whether to close it or open another.
            guard let bar = menu.bar, bar.host === pointerHost else { return menu.close() }
            pointerHost?.pointerButton(pressed: true, at: pointerLocation, keyboard.modifiers, clickCount: 1)
            return
        }
        // Beside a popover, it closes that and does what it does anyway.
        if pressed { Popover.closeAll(above: pointerHost) }
        if pressed, isRight || isLeft && keyboard.modifiers == .control, !(pointerHost is MenuPopup) {
            pointerHost?.contextClick(at: pointerLocation, keyboard.modifiers)
            return
        }
        // Linux counts them from the middle one on; a mouse may call those at its side either way.
        if let other: View.OtherButton = [0x112: .middle, 0x113: .back, 0x116: .back, 0x114: .forward, 0x115: .forward][button] {
            pointerHost?.otherButton(other, pressed: pressed, at: pointerLocation, keyboard.modifiers)
            return
        }
        guard isLeft || isRight && pointerHost is MenuPopup else { return }
        if let clicks {
            lastClick = (time, pointerLocation, clicks)
        } else if pressed {
            // Presses close together in time and place count as one click run.
            if let last = lastClick, time &- last.time < 400,
               abs(last.location.x - pointerLocation.x) < 4, abs(last.location.y - pointerLocation.y) < 4 {
                lastClick = (time, pointerLocation, last.count + 1)
            } else {
                lastClick = (time, pointerLocation, 1)
            }
        }
        pointerHost?.pointerButton(pressed: pressed, at: pointerLocation, keyboard.modifiers, clickCount: lastClick?.count ?? 1)
    }

    // MARK: Touch

    /// What a finger does in place of the mouse.
    enum TouchPointer { case pressed(clicks: Int), released, moved, secondary }

    func touchSerial(_ serial: UInt32) {
        lastSerial = serial
        pressSerial = serial
        lastEventWasMouse = true
    }

    /// The mouse events that are made now stand for a finger.
    private(set) var isDeliveringTouch = false

    func touchPointer(_ what: TouchPointer, on host: SurfaceHost, at p: Point) {
        isDeliveringTouch = true
        defer { isDeliveringTouch = false }
        if pointerHost !== host { pointerHost?.pointerLeft() }
        pointerHost = host
        pointerLocation = p
        host.pointerMoved(to: p, keyboard.modifiers)
        let left: UInt32 = 0x110, right: UInt32 = 0x111
        switch what {
        case .moved: break
        case .pressed(let clicks): pointerButton(left, pressed: true, lastSerial, 0, clicks: clicks)
        case .released: pointerButton(left, pressed: false, lastSerial, 0, clicks: lastClick?.count ?? 1)
        case .secondary:
            pointerButton(right, pressed: true, lastSerial, 0)
            pointerButton(right, pressed: false, lastSerial, 0)
        }
    }

    var hasMenuOpen: Bool { MenuSession.current != nil }

    /// What a key types in one of the user's layouts, for a keyboard drawn on the screen.
    @_spi(Shell) public func keyLabel(_ code: UInt32, layout: Int, shifted: Bool) -> String? {
        keyboard.label(of: code, layout: layout, shifted: shifted)
    }
    func closeMenus() { MenuSession.current?.close() }

    /// All fingers left: the mouse is where it was, if it is over the app at all.
    func touchEnded(on host: SurfaceHost) {
        if pointerHost === host, !host.isClosed { host.pointerLeft() }
        pointerHost = mouseHost
        pointerLocation = mouseLocation
    }

    private static let touchListener = Listeners.make({
        var l = wl_touch_listener()
        l.down = { data, _, serial, time, surface, id, x, y in
            let app = app(data)
            app.touches.down(id, on: surface.flatMap { app.hosts[$0] }, at: Point(wl_fixed_to_double(x), wl_fixed_to_double(y)),
                             serial: serial, time: Double(time) / 1000)
        }
        l.up = { data, _, _, time, id in app(data).touches.up(id, time: Double(time) / 1000) }
        l.motion = { data, _, time, id, x, y in
            app(data).touches.motion(id, to: Point(wl_fixed_to_double(x), wl_fixed_to_double(y)), time: Double(time) / 1000)
        }
        l.frame = { _, _ in }
        l.cancel = { data, _ in app(data).touches.cancel() }
        l.shape = { _, _, _, _, _ in }
        l.orientation = { _, _, _, _ in }
        return l
    }())

    private static func app(_ data: UnsafeMutableRawPointer?) -> Application {
        Unmanaged.fromOpaque(data!).takeUnretainedValue()
    }

    private static let registryListener = Listeners.make(wl_registry_listener(
        global: { data, registry, name, interface, version in
            app(data).bind(registry, name, String(cString: interface!), version)
        },
        global_remove: { data, _, name in
            let app = app(data)
            app.globals.removeAll { $0.name == name }
            guard let i = app.screens.firstIndex(where: { $0.global == name }) else { return }
            let screen = app.screens.remove(at: i)
            app.onScreensChange()
            screen.release()
        }))

    private static let wmBaseListener = Listeners.make(xdg_wm_base_listener(
        ping: { _, base, serial in xdg_wm_base_pong(base, serial) }))

    private static let appListener = Listeners.make(larkspur_app_v1_listener(
        reopen: { data, _ in app(data).onReopen() },
        quit: { data, _ in app(data).requestQuit() },
        update_menu: { data, _, serial in app(data).menuBar.export(serial: serial) },
        choose: { data, _, item in app(data).menuBar.choose(item) },
        shortcut: { data, _, key, modifiers, layout in
            let app = app(data)
            if let event = app.keyboard.event(for: key, modifiers: modifiers, layout: layout) { _ = app.menuBar.perform(event) }
        },
        preferences: { data, _, appearance, accent, motion in
            let colors = AccentColor.allCases
            Theme.set(appearance == LARKSPUR_APP_V1_APPEARANCE_DARK.rawValue ? .dark : .light,
                      Int(accent) < colors.count ? colors[Int(accent)] : .blue, reducesMotion: motion == LARKSPUR_APP_V1_MOTION_REDUCED.rawValue, in: app(data))
        }))

    private static let seatListener = Listeners.make(wl_seat_listener(
        capabilities: { data, _, capabilities in app(data).devicesChanged(capabilities) },
        name: { _, _, _ in }))

    private static let pointerListener = Listeners.make({
        var l = wl_pointer_listener()
        l.enter = { data, _, serial, surface, x, y in
            app(data).pointerEntered(surface, Point(wl_fixed_to_double(x), wl_fixed_to_double(y)), serial)
        }
        l.leave = { data, _, _, _ in app(data).pointerLeft() }
        l.motion = { data, _, _, x, y in
            app(data).pointerMoved(Point(wl_fixed_to_double(x), wl_fixed_to_double(y)))
        }
        l.button = { data, _, serial, time, button, state in
            app(data).pointerButton(button, pressed: state == WL_POINTER_BUTTON_STATE_PRESSED.rawValue, serial, time)
        }
        l.axis = { data, _, time, axis, value in
            let app = app(data), value = wl_fixed_to_double(value)
            if axis == WL_POINTER_AXIS_HORIZONTAL_SCROLL.rawValue { app.axes.delta.x += value } else { app.axes.delta.y += value }
            (app.axes.time, app.axes.hasMoved) = (time, true)
        }
        l.frame = { data, _ in app(data).pointerFrame() }
        l.axis_source = { data, _, source in
            app(data).axes.isWheel = source == WL_POINTER_AXIS_SOURCE_WHEEL.rawValue || source == WL_POINTER_AXIS_SOURCE_WHEEL_TILT.rawValue
        }
        l.axis_stop = { data, _, time, _ in (app(data).axes.time, app(data).axes.hasStopped) = (time, true) }
        l.axis_discrete = { data, _, axis, clicks in app(data).addClicks(axis, Double(clicks)) }
        l.axis_value120 = { data, _, axis, parts in app(data).addClicks(axis, Double(parts) / 120) }
        return l
    }())

    private func addClicks(_ axis: UInt32, _ clicks: Double) {
        if axis == WL_POINTER_AXIS_HORIZONTAL_SCROLL.rawValue { axes.clicks.x += clicks } else { axes.clicks.y += clicks }
    }

    private static let holdListener = Listeners.make(zwp_pointer_gesture_hold_v1_listener(
        begin: { data, _, _, time, _, _ in
            let app = app(data)
            app.pointerHost?.scroll(ScrollEvent(phase: .rested, location: app.pointerLocation, delta: Point(0, 0),
                                                  modifiers: app.keyboard.modifiers, time: Double(time) / 1000))
        },
        end: { _, _, _, _, _ in }))

    private static let pinchListener = Listeners.make(zwp_pointer_gesture_pinch_v1_listener(
        begin: { data, _, _, _, _, _ in app(data).magnify(.began, 1, 0) },
        update: { data, _, _, _, _, scale, rotation in
            app(data).magnify(.changed, wl_fixed_to_double(scale), wl_fixed_to_double(rotation))
        },
        end: { data, _, _, _, cancelled in app(data).magnify(cancelled != 0 ? .cancelled : .ended, 1, 0) }))

    private func magnify(_ phase: MagnifyEvent.Phase, _ scale: Double, _ rotation: Double) {
        pointerHost?.magnify(MagnifyEvent(phase: phase, location: pointerLocation, scale: scale, rotation: rotation))
    }

    private static let keyboardListener = Listeners.make({
        var l = wl_keyboard_listener()
        l.keymap = { data, _, format, fd, size in
            if format == WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1.rawValue {
                app(data).keyboard.setKeymap(fd: fd, size: Int(size))
            } else {
                close(fd)
            }
        }
        l.enter = { data, _, serial, surface, _ in
            let app = app(data)
            app.lastSerial = serial
            app.keyHost = surface.flatMap { app.hosts[$0] }
            app.inputMethod?.setClient(app.typingHost?.focusedView as? TextInputClient)
        }
        l.leave = { data, _, serial, _ in
            let app = app(data)
            app.lastSerial = serial
            app.keyboard.focusLost()
            app.keyHost = nil
            app.inputMethod?.setClient(nil)
        }
        l.key = { data, _, serial, _, key, state in
            let app = app(data)
            app.lastSerial = serial
            app.lastEventWasMouse = false
            app.keyboard.key(key, pressed: state == WL_KEYBOARD_KEY_STATE_PRESSED.rawValue, loop: app.loop, released: { app.keyHost?.keyUp($0) }) {
                app.keyHost?.keyDown($0)
            }
        }
        l.modifiers = { data, _, _, depressed, latched, locked, group in
            app(data).keyboard.updateModifiers(depressed: depressed, latched: latched, locked: locked, group: group)
            app(data).onModifiersChange()
        }
        l.repeat_info = { data, _, rate, delay in
            app(data).keyboard.repeatRate = Double(rate)
            app(data).keyboard.repeatDelay = Double(delay) / 1000
        }
        return l
    }())
}

/// Wayland keeps pointers to listener tables, so they live for ever on the heap.
@_spi(Shell) public enum Listeners {
    public static func make<T>(_ value: T) -> UnsafeMutablePointer<T> {
        let p = UnsafeMutablePointer<T>.allocate(capacity: 1)
        p.initialize(to: value)
        return p
    }
}

/// For modal loops, as `NSApplication.runModal` in compat/AppKit: what `run` does,
/// one turn at a time, inside another turn.
@_spi(Compat) extension Application {
    /// Draws what changed, waits for something to happen and handles it.
    public func runOnce() {
        menuBar.exportIfChanged()
        for host in Array(hosts.values) where !host.isClosed {
            host.drawIfNeeded()
            if !host.isClosed { (host as? BaseHost)?.updateAccessibility() }
        }
        if wl_display_prepare_read(display) != 0 {
            check(wl_display_dispatch_pending(display))
            return
        }
        var events = Int16(POLLIN)
        if wl_display_flush(display) < 0 {
            if errno == EAGAIN { events |= Int16(POLLOUT) } else { connectionLost() }
        }
        let ready = loop.wait(display: wl_display_get_fd(display), events: events)
        if ready & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
            check(wl_display_read_events(display))
        } else {
            wl_display_cancel_read(display)
        }
        check(wl_display_dispatch_pending(display))
        loop.runTimers()
    }
    /// Turns until `done` is true or the app quits.
    public func run(until done: () -> Bool) { while running, !done() { runOnce() } }
    public var isRunning: Bool { running }
}
