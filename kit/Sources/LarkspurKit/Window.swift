import CGraphics
import CWayland
import Foundation

public final class Window: BaseHost {
    public enum Kind {
        case document
        /// The settings of an app. It is as high as its contents, or as the
        /// screen allows, and is neither minimised nor zoomed.
        case settings
        /// A palette above the app's windows. It leaves the keyboard to them,
        /// except while typing into a text field of its own.
        case panel
        /// Must be closed before the app's other windows can be used.
        case modal
        /// Appears on another window, and must be closed before that can be used.
        case sheet(on: Window)
        /// Like a modal window, but without a title bar: it can be dragged by any
        /// part that does nothing else.
        case alert
    }
    public let kind: Kind
    public var title: String {
        didSet {
            guard title != oldValue else { return }
            xdg_toplevel_set_title(toplevel, title)
            titleBar.setNeedsDisplay()
            accessibilityNeedsUpdate()
        }
    }
    /// A second line under the title in the toolbar, as "Page 1 of 11". Screen readers hear it after the title.
    public var subtitle = "" {
        didSet {
            guard subtitle != oldValue else { return }
            titleBar.subtitleChanged()
            accessibilityNeedsUpdate()
        }
    }
    /// Holds the app's views; it fills the window below the title bar.
    public let content = View()
    public var onClose: () -> Void = {}
    /// The user wants to close the window. Return false to keep it open, for
    /// example to ask about unsaved changes first.
    public var shouldClose: () -> Bool = { true }
    /// While set, Command-W closes a tab, and the window with Shift.
    public var onCloseTab: (() -> Void)? {
        didSet {
            guard (onCloseTab == nil) != (oldValue == nil), let extended, larkspur_window_v1_get_version(extended) >= 3 else { return }
            larkspur_window_v1_set_tabs(extended, onCloseTab == nil ? 1 : 2)
        }
    }
    /// The size to open with, for windows whose contents come in whole pixels.
    /// Runs once the screen and its pixels for each point are known.
    public var firstSize: ((_ pixelScale: Double) -> Size)?
    /// Drawn as in use. Also true for the main window while a panel or sheet
    /// has the keyboard.
    public override var isActive: Bool { isActivated }
    private var isActivated = false
    /// The window the menu bar belongs to.
    public private(set) var isMain = false
    /// A sheet or modal window must be closed first.
    public private(set) var isBlocked = false
    /// The file shown, and whether it has changes that are not saved yet.
    public var document: (url: URL?, isEdited: Bool) = (nil, false) { didSet { rulesChanged(); if document.isEdited != oldValue.isEdited { titleBar.documentChanged() } } }
    public private(set) var isMaximized = false
    public private(set) var isFullscreen = false
    /// The bar with the toolbar is also there in full screen, for windows that can't be used without it.
    public var keepsToolbar = false { didSet { if keepsToolbar != oldValue, isFullscreen { rulesChanged(); needsLayout = true; invalidate(Rect(size: size)) } } }
    private var hidesBar: Bool { isFullscreen && !keepsToolbar }

    /// The user can change its size.
    public let isResizable: Bool
    /// Counts up, for the order in the Window menu.
    let number: Int
    private static var lastNumber = 0
    var isDocument: Bool {
        switch kind {
        case .document, .settings: true
        case .panel, .modal, .sheet, .alert: false
        }
    }
    var canMinimize: Bool { if case .document = kind { true } else { false } }
    /// Its buttons or the menu can close it.
    var canClose: Bool {
        switch kind {
        case .document, .settings: !isBlocked
        case .panel: true
        case .modal, .sheet, .alert: false
        }
    }
    /// Its place in the Window menu.
    private(set) lazy var menuItem = MenuItem(title) { [unowned self] in activate() }

    private var toplevel: OpaquePointer!
    private let titleBar: TitleBar
    /// The height of the title bar, which also holds the toolbar.
    public let titleBarHeight: Double
    /// The content also fills the area behind the title bar, as with a sidebar
    /// that reaches up to the window's buttons.
    public let isFullHeight: Bool
    /// In a window of full height, the content goes up to its edge, with only the buttons above it.
    public var hasClearTitleBar: Bool { get { titleBar.isClear } set { titleBar.isClear = newValue } }
    /// Of the title bar with its buttons, such as while a film plays.
    public var titleBarOpacity: Double { get { titleBar.opacity } set { titleBar.opacity = newValue } }
    public let toolbar: Toolbar?
    private let shade = Shade()
    private var extended: OpaquePointer?
    private var sheets: [Window] = []
    private var naturalSize: Size
    override var window: Window? { self }
    override var cornerRadius: Double { isFullscreen ? 0 : Theme.cornerRadius }

    /// `size` is the content area, without the title bar.
    public init(title: String, size: Size, minimumSize: Size = Size(240, 120), kind: Kind = .document,
                toolbar: Toolbar? = nil, isFullHeight: Bool = false) {
        let app = Application.shared
        self.title = title
        self.kind = kind
        self.toolbar = toolbar
        self.isFullHeight = isFullHeight
        let isSettings = if case .settings = kind { true } else { false }
        isResizable = minimumSize != size && !isSettings
        Self.lastNumber += 1
        number = Self.lastNumber
        switch kind {
        case .document, .settings:
            titleBarHeight = toolbar == nil ? Theme.titleBarHeight : Theme.toolbarHeight
            titleBar = TitleBar([.close, .minimize, .zoom], toolbar, isFullHeight: isFullHeight)
        case .panel: (titleBarHeight, titleBar) = (Theme.panelTitleBarHeight, TitleBar([.close]))
        case .modal: (titleBarHeight, titleBar) = (toolbar == nil ? Theme.titleBarHeight : Theme.toolbarHeight, TitleBar([], toolbar, isFullHeight: isFullHeight))
        case .sheet, .alert: (titleBarHeight, titleBar) = (0, TitleBar([]))
        }
        naturalSize = Size(size.width, size.height + titleBarHeight)
        super.init(size: naturalSize)
        toplevel = xdg_surface_get_toplevel(xdgSurface)
        root.addSubview(content)
        if titleBarHeight > 0 { root.addSubview(titleBar) }
        root.addSubview(shade)

        let me = Unmanaged.passUnretained(self).toOpaque()
        xdg_toplevel_add_listener(toplevel, Self.toplevelListener, me)
        xdg_toplevel_set_title(toplevel, title)
        xdg_toplevel_set_app_id(toplevel, Application.shared.id)
        xdg_toplevel_set_min_size(toplevel, Int32(minimumSize.width), Int32(minimumSize.height + titleBarHeight))
        if !isResizable {
            xdg_toplevel_set_max_size(toplevel, Int32(self.size.width), Int32(self.size.height))
        }
        if let manager = app.windowManager {
            extended = larkspur_window_manager_v1_get_window(manager, toplevel)
            larkspur_window_v1_add_listener(extended, Self.extendedListener, me)
        }
        setUpKind()
        rulesChanged()
        wl_surface_commit(surface)
        startAccessibility()
    }

    /// Gives the content another size, such as for another mode. Where the user
    /// cannot change the size, this one is the only one then.
    public func resizeContent(to new: Size) {
        let whole = Size(new.width, new.height + titleBarHeight)
        guard !isClosed, whole != naturalSize || whole != size else { return }
        naturalSize = whole
        if !isResizable {
            xdg_toplevel_set_min_size(toplevel, Int32(whole.width), Int32(whole.height))
            xdg_toplevel_set_max_size(toplevel, Int32(whole.width), Int32(whole.height))
        }
        guard isConfigured, !isFullscreen, !isMaximized else { return }
        pendingSize = whole
        configured()
    }

    /// While it can be seen, the screen does not turn off, such as for a film.
    public var keepsScreenOn = false {
        didSet {
            guard keepsScreenOn != oldValue, !isClosed, let manager = Application.shared.idleInhibitor else { return }
            if let inhibitor { zwp_idle_inhibitor_v1_destroy(inhibitor) }
            inhibitor = keepsScreenOn ? zwp_idle_inhibit_manager_v1_create_inhibitor(manager, surface) : nil
        }
    }
    private var inhibitor: OpaquePointer?

    /// Closes the window as its close button does.
    public func requestClose() { if shouldClose() { close() } }

    public func close() {
        guard !isClosed else { return }
        for sheet in sheets { sheet.close() }
        if case .sheet(let parent) = kind { parent.sheets.removeAll { $0 === self } }
        MenuSession.current?.close(ifOn: self)
        stopAccessibility()
        focus(nil)
        destroy {
            if let inhibitor { zwp_idle_inhibitor_v1_destroy(inhibitor) }
            if let exported { zxdg_exported_v2_destroy(exported) }
            if let imported { zxdg_imported_v2_destroy(imported) }
            if let extended { larkspur_window_v1_destroy(extended) }
            xdg_toplevel_destroy(toplevel)
        }
        onClose()
    }

    // MARK: Dialogs of other programs

    private var exported: OpaquePointer?, imported: OpaquePointer?
    /// What another program needs to show a dialog for this window. Nil if that
    /// cannot be had.
    public private(set) var handle: String?
    private var handleWanted: [(String?) -> Void] = []
    public func withHandle(_ done: @escaping (String?) -> Void) {
        guard !isClosed, handle == nil, let exporter = Application.shared.exporter else { return done(handle) }
        handleWanted.append(done)
        guard exported == nil else { return }
        exported = zxdg_exporter_v2_export_toplevel(exporter, surface)
        zxdg_exported_v2_add_listener(exported, Self.exportedListener, Unmanaged.passUnretained(self).toOpaque())
    }
    private static let exportedListener = Listeners.make(zxdg_exported_v2_listener(handle: { data, _, handle in
        let window = from(data)
        window.handle = String(cString: handle!)
        let wanted = window.handleWanted
        window.handleWanted = []
        for done in wanted { done(window.handle) }
    }))
    /// Makes this a dialog of a window in another program.
    public func belong(to handle: String) {
        guard let importer = Application.shared.importer, imported == nil else { return }
        imported = zxdg_importer_v2_import_toplevel(importer, handle)
        zxdg_imported_v2_add_listener(imported, Self.importedListener, nil)
        zxdg_imported_v2_set_parent_of(imported, surface)
        wl_surface_commit(surface)
    }
    private static let importedListener = Listeners.make(zxdg_imported_v2_listener(destroyed: { _, _ in }))

    /// Brings it in front of the app's other windows, also from the Dock.
    public func activate() {
        if let extended, larkspur_window_v1_get_version(extended) >= 2 { larkspur_window_v1_activate(extended) }
    }
    /// Brings it in front of other apps too, with the pass that the app in use
    /// gave out for that. Without one it can only ask for attention.
    public func activate(token: String?) {
        activate()
        guard let token, !token.isEmpty, let activation = Application.shared.activation else { return }
        xdg_activation_v1_activate(activation, token, surface)
    }
    public func minimize() { xdg_toplevel_set_minimized(toplevel) }
    public func toggleMaximized() {
        isMaximized ? xdg_toplevel_unset_maximized(toplevel) : xdg_toplevel_set_maximized(toplevel)
    }
    public func toggleFullscreen() {
        isFullscreen ? xdg_toplevel_unset_fullscreen(toplevel) : xdg_toplevel_set_fullscreen(toplevel, nil)
    }

    // MARK: Place among other windows

    private var toolbarHoles: [Rect] = []
    private var alertHoles: [Rect] = []
    /// Where an alert reacts to the mouse itself.
    func setAlertHoles(_ holes: [Rect]) { if holes != alertHoles { alertHoles = holes; rulesChanged() } }
    /// The title starts beside a sidebar that reaches up to the top.
    func setSidebarWidth(_ width: Double) { titleBar.sidebar = width }

    /// Stays in front of all normal windows, also while the app is not in use,
    /// as the user asked, such as for Activity Monitor's CPU windows.
    public var keepsOnTop = false {
        didSet {
            guard keepsOnTop != oldValue, let extended, larkspur_window_v1_get_version(extended) >= 4 else { return }
            let usual: larkspur_window_v1_level
            switch kind { case .document: usual = LARKSPUR_WINDOW_V1_LEVEL_NORMAL; case .panel: usual = LARKSPUR_WINDOW_V1_LEVEL_FLOATING; default: return }
            larkspur_window_v1_set_level(extended, (keepsOnTop ? LARKSPUR_WINDOW_V1_LEVEL_ABOVE : usual).rawValue)
            wl_surface_commit(surface)
        }
    }

    private func setUpKind() {
        if case .sheet(let parent) = kind {
            parent.sheets.append(self)
            xdg_toplevel_set_parent(toplevel, parent.toplevel)
        }
        guard let extended else { return }
        switch kind {
        case .document:
            if keepsOnTop, larkspur_window_v1_get_version(extended) >= 4 { larkspur_window_v1_set_level(extended, LARKSPUR_WINDOW_V1_LEVEL_ABOVE.rawValue) }
        case .settings: break
        case .panel:
            larkspur_window_v1_set_level(extended, (keepsOnTop && larkspur_window_v1_get_version(extended) >= 4 ? LARKSPUR_WINDOW_V1_LEVEL_ABOVE : LARKSPUR_WINDOW_V1_LEVEL_FLOATING).rawValue)
            larkspur_window_v1_set_role(extended, LARKSPUR_WINDOW_V1_ROLE_PANEL.rawValue)
        case .modal, .alert: larkspur_window_v1_set_level(extended, LARKSPUR_WINDOW_V1_LEVEL_MODAL.rawValue)
        case .sheet(let parent): larkspur_window_v1_set_sheet_parent(extended, parent.extended)
        }
    }

    /// Takes effect with the next commit.
    private func rulesChanged() {
        guard let extended else { return }
        var height = hidesBar ? 0 : titleBarHeight
        titleBar.frame = Rect(0, height - titleBarHeight, size.width, titleBarHeight)
        titleBar.layout()
        let region = wl_compositor_create_region(Application.shared.compositor)
        let buttons = titleBar.controls
        for hole in [buttons] + (toolbar?.controls ?? []) {
            wl_region_add(region, Int32(hole.x), Int32(hole.y), Int32(hole.width), Int32(hole.height))
        }
        if case .alert = kind {
            height = size.height
            for hole in alertHoles { wl_region_add(region, Int32(hole.x), Int32(hole.y), Int32(hole.width), Int32(hole.height)) }
        }
        larkspur_window_v1_set_title_bar(extended, Int32(height), region)
        wl_region_destroy(region)

        var which: UInt32 = 0
        switch kind {
        case .document:
            which = LARKSPUR_WINDOW_V1_BUTTONS_CLOSE.rawValue | LARKSPUR_WINDOW_V1_BUTTONS_MINIMIZE.rawValue
                | LARKSPUR_WINDOW_V1_BUTTONS_ZOOM.rawValue
        case .settings, .panel: which = LARKSPUR_WINDOW_V1_BUTTONS_CLOSE.rawValue
        case .modal, .sheet, .alert: break
        }
        larkspur_window_v1_set_buttons(extended, which, Int32(buttons.x) + 10, Int32(buttons.y) + 10, 20)
        larkspur_window_v1_set_document(extended, document.url?.absoluteString, document.isEdited ? 1 : 0)
        titleBar.setNeedsDisplay()
        needsCommit = true
    }

    /// Lets the window follow the mouse until its button is let go.
    @_spi(Shell) public func beginMove() {
        pressed = nil // The server owns the mouse until the drag ends.
        xdg_toplevel_move(toplevel, Application.shared.seat, Application.shared.lastSerial)
    }

    // MARK: Focus

    override var focusRoots: [View] { [toolbar, content].compactMap { $0 } }
    override func textFieldFocused() {
        if !isKey, case .panel = kind, let extended { larkspur_window_v1_request_keyboard(extended) }
    }

    override func keyDown(_ event: KeyEvent) {
        if let view = focusedView, view.recordsKeys, view.keyDown(event) { return }
        // Shortcuts belong to the menus first, as these show what is possible.
        if event.modifiers.contains(.command), !isBlocked, Application.shared.menuBar.perform(event) { return }
        if focusedViewTakes(event) { return }
        if !event.modifiers.contains(.command), !isBlocked, Application.shared.menuBar.perform(event) { return }
        switch event.key {
        case .tab where event.modifiers.isSubset(of: [.shift, .control]):
            moveFocus(backward: event.modifiers.contains(.shift))
        case .returnKey where event.modifiers.isEmpty && !event.isRepeat:
            var button: Button?
            content.forEachView { if let b = $0 as? Button, b.isDefault, b.isEnabled { button = button ?? b } }
            button?.press()
        case .escape where event.modifiers.isEmpty && cancelButton != nil, .character(".") where event.modifiers == .command && cancelButton != nil:
            if !event.isRepeat { cancelButton?.press() }
        case .escape where isFullscreen: toggleFullscreen()
        case .character("q") where event.modifiers == .command: Application.shared.quit()
        case .escape: break
        // Nobody wants this key.
        default: if !event.isRepeat, !event.characters.isEmpty || event.modifiers.contains(.command) { Sound.alert() }
        }
    }

    private var cancelButton: Button? {
        var button: Button?
        content.forEachView { if let b = $0 as? Button, b.isCancel, b.isEnabled { button = button ?? b } }
        return button
    }

    // MARK: Accessibility

    override var accessibilityTitle: String { title }
    override func updateAccessibility() {
        titleBar.isAccessibilityHidden = hidesBar
        super.updateAccessibility()
    }

    // MARK: Drawing

    override func placeViews() {
        let bar = hidesBar ? 0 : titleBarHeight
        titleBar.frame = Rect(0, bar - titleBarHeight, size.width, titleBarHeight)
        shade.frame = Rect(size: size)
        content.frame = isFullHeight ? Rect(size: size) : Rect(0, bar, size.width, size.height - bar)
        // The server needs to know where the toolbar's controls are now.
        titleBar.layout()
        if (toolbar?.controls ?? []) != toolbarHoles { toolbarHoles = toolbar?.controls ?? []; rulesChanged() }
    }

    /// Combines xdg_toplevel's edge values: top 1, bottom 2, left 4, right 8.
    override func resizeEdges(at p: Point) -> UInt32 {
        // Larkspur does this itself, so that a busy app can be resized too.
        guard extended == nil, !isFullscreen, Rect(size: size).contains(p) else { return 0 }
        let near = 4.0, corner = 14.0
        let (left, right) = (p.x, size.width - p.x), (top, bottom) = (p.y, size.height - p.y)
        guard min(left, right, top, bottom) < near else { return 0 }
        var edges: UInt32 = 0
        // Near a corner, a wider reach makes both edges easy to grab.
        if top < near || (top < corner && min(left, right) < near) { edges |= 1 }
        else if bottom < near || (bottom < corner && min(left, right) < near) { edges |= 2 }
        if left < near || (left < corner && min(top, bottom) < near) { edges |= 4 }
        else if right < near || (right < corner && min(top, bottom) < near) { edges |= 8 }
        return edges
    }
    override func beginResize(at p: Point) -> Bool {
        let edges = resizeEdges(at: p)
        if edges != 0 { xdg_toplevel_resize(toplevel, Application.shared.seat, Application.shared.lastSerial, edges) }
        return edges != 0
    }

    // MARK: Server events

    private func stateChanged(width: Int32, height: Int32, states: Set<UInt32>) {
        pendingSize = width > 0 && height > 0 ? Size(Double(width), Double(height)) : isConfigured ? nil : firstSize.map { let s = $0(pixelScale); return Size(s.width, s.height + titleBarHeight) } ?? naturalSize
        let fullscreen = states.contains(XDG_TOPLEVEL_STATE_FULLSCREEN.rawValue)
        if fullscreen != isFullscreen {
            isFullscreen = fullscreen
            rulesChanged()
            needsLayout = true
            invalidate(Rect(size: size))
        }
        isMaximized = states.contains(XDG_TOPLEVEL_STATE_MAXIMIZED.rawValue)
        let active = states.contains(XDG_TOPLEVEL_STATE_ACTIVATED.rawValue)
        if active != isActivated {
            isActivated = active
            root.forEachView { $0.windowActivityChanged() }
            accessibilityActivityChanged()
        }
    }

    private static func from(_ data: UnsafeMutableRawPointer?) -> Window {
        Unmanaged.fromOpaque(data!).takeUnretainedValue()
    }

    private static let toplevelListener = Listeners.make({
        var l = xdg_toplevel_listener()
        l.configure = { data, _, width, height, states in
            let list = states!.pointee
            let values = UnsafeBufferPointer(start: list.data?.assumingMemoryBound(to: UInt32.self), count: list.size / 4)
            from(data).stateChanged(width: width, height: height, states: Set(values))
        }
        l.close = { data, _ in from(data).requestClose() }
        l.configure_bounds = { _, _, _, _ in }
        l.wm_capabilities = { _, _, _ in }
        return l
    }())

    private static let extendedListener = Listeners.make(larkspur_window_v1_listener(
        state: { data, _, main, blocked in
            let window = from(data)
            window.isMain = main != 0
            window.isBlocked = blocked != 0
            window.shade.isOn = blocked != 0
        }))

}

/// Dims a window that has to wait for another one.
private final class Shade: View {
    private var amount = Spring(0, response: 0.3, damping: 1)
    override var isOverlay: Bool { true }
    var isOn = false {
        didSet {
            amount.target = isOn ? 1 : 0
            setNeedsDisplay()
        }
    }
    override func animate(by dt: Double) -> Bool {
        guard !amount.isSettled else { return false }
        amount.advance(by: dt)
        setNeedsDisplay()
        return !amount.isSettled
    }
    override func draw(_ canvas: Canvas) {
        if amount.value > 0.001 { canvas.fill(bounds, Color(0, 0, 0, 0.14 * amount.value)) }
    }
}
