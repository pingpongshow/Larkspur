import CWayland
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// An app that is running, as the window server tells it.
final class RunningApp {
    enum Kind: UInt32 { case native, linux, browser, terminal, raw = 5 }
    enum Command: UInt32 {
        case activate, hide, hideOthers, showAll, quit, forceQuit, closeWindow, minimize, zoom, fullscreen, bringAllToFront
    }
    fileprivate let object: OpaquePointer
    fileprivate(set) var kind = Kind.linux
    fileprivate(set) var id = "", ownName = "", pid: UInt32 = 0
    fileprivate(set) var isHidden = false, isBusy = false, windows = 0
    /// What a native app says its menu is, and the answer to which request.
    fileprivate(set) var menu = MenuDescription()
    /// A native app that offers no way to quit, such as the one with the desktop.
    var alwaysRuns: Bool { kind == .native && menu.menus.first?.items?.contains { $0.command == SystemCommand.quit.rawValue } == false }
    var onMenu: (_ serial: UInt32) -> Void = { _ in }
    var onMenuUsed: (_ item: UInt32) -> Void = { _ in }
    /// A short text for its icon.
    fileprivate(set) var badge = ""
    /// What it draws as its icon while it runs, such as a graph; nil for its usual one.
    fileprivate(set) var liveIcon: Image?
    /// It asked to be noticed since it was last in use.
    fileprivate(set) var wantsAttention = false

    fileprivate init(_ object: OpaquePointer) { self.object = object }

    /// The name as people know it.
    var name: String {
        if !ownName.isEmpty { return ownName }
        if let entry = DesktopEntry.find(id) { return entry.name }
        // The last part of a name such as org.example.Photos.
        let last = id.split(separator: ".").last.map(String.init) ?? id
        return last.isEmpty ? tr("App") : last.prefix(1).uppercased() + last.dropFirst()
    }
    /// The shell itself, which has windows now and then.
    fileprivate(set) var isShell = false

    func perform(_ command: Command) { larkspur_shell_app_v1_command(object, command.rawValue) }
    /// The mouse is at it in the switcher.
    func pointSwitcher(clicked: Bool) { larkspur_shell_app_v1_point_switcher(object, clicked ? 1 : 0) }
    func updateMenu(_ serial: UInt32) { larkspur_shell_app_v1_update_menu(object, serial) }
    func choose(_ item: UInt32) { larkspur_shell_app_v1_choose(object, item) }
    func press(_ shortcut: Shortcut) {
        if let key = shortcut.key.name { larkspur_shell_app_v1_press(object, key, UInt32(shortcut.modifiers.rawValue)) }
    }
}

/// An open window, as the window server tells it.
final class ShellWindow {
    fileprivate let object: OpaquePointer
    fileprivate(set) weak var app: RunningApp?
    fileprivate(set) var title = "", isMinimized = false, isMain = false
    /// Only known while it is minimized.
    fileprivate(set) var size = Size(4, 3)
    fileprivate var placed: Rect?
    /// Its place in the overview, seen from the top left of a screen.
    fileprivate(set) var thumbnail: (screen: String, frame: Rect)?

    fileprivate init(_ object: OpaquePointer) { self.object = object }
    /// The mouse takes it from there, and lets it go.
    func drag() { larkspur_shell_window_v1_drag(object) }
    func drop() { larkspur_shell_window_v1_drop(object) }
    func activate() { larkspur_shell_window_v1_activate(object) }
    /// The Dock has a new surface.
    func forgetPlace() { placed = nil }
    /// Where its picture goes on the surface of the Dock, with its next frame.
    func place(_ r: Rect?) {
        guard r != placed else { return }
        placed = r
        let r = r ?? Rect(0, 0, 0, 0), fixed = { (v: Double) in wl_fixed_from_double(v) }
        larkspur_shell_window_v1_place(object, fixed(r.x), fixed(r.y), fixed(r.width), fixed(r.height))
    }
}

/// A desktop, or a window that fills the screen, as the window server tells it.
final class Space {
    fileprivate let object: OpaquePointer
    fileprivate(set) var screen = "", index = 0
    /// What fills it.
    fileprivate(set) var isFull = false, title = ""
    fileprivate(set) weak var app: RunningApp?
    fileprivate(set) var isCurrent = false, isTarget = false
    private var placed: (Rect, Double)?

    fileprivate init(_ object: OpaquePointer) { self.object = object }
    func activate() { larkspur_shell_space_v1_activate(object) }
    func remove() { larkspur_shell_space_v1_remove(object) }
    func move(to index: Int) { larkspur_shell_space_v1_move(object, UInt32(index)) }
    func forgetPlace() { placed = nil }
    /// Where its picture goes on that surface, with its next frame.
    func place(_ r: Rect, radius: Double, on cover: ScreenCover) {
        if let placed, placed == (r, radius) { return }
        placed = (r, radius)
        let fixed = { (v: Double) in wl_fixed_from_double(v) }
        larkspur_shell_space_v1_place(object, cover.wlSurface, fixed(r.x), fixed(r.y), fixed(r.width), fixed(r.height), fixed(radius))
    }
}

/// The connection to the window server for what only the shell may know and do.
final class WindowServer {
    /// The only one there is.
    nonisolated(unsafe) private(set) static weak var current: WindowServer?
    struct Window: Equatable {
        var title = ""
        var exists = false, canClose = false, canMinimize = false, canZoom = false, isFullscreen = false
    }
    enum ExportedMenu: Equatable {
        case none(rank: Int, count: Int)
        case gtk(GtkMenuAddress)
        case dbus(name: String, path: String)
    }

    private(set) var apps: [RunningApp] = []
    /// The oldest first.
    private(set) var windows: [ShellWindow] = []
    enum Overview: UInt32 { case none, windows, app, desktop }
    /// What can be seen in place of the desktop. While `isLeaving`, it goes.
    private(set) var overview: (kind: Overview, isLeaving: Bool) = (.none, false)
    private var allSpaces: [Space] = []
    /// The app in use. Without one it is the shell itself.
    private(set) var front: RunningApp?
    private(set) var window = Window()
    private(set) var exported = ExportedMenu.none(rank: 0, count: 0)
    /// The name of the screen in use.
    private(set) var screen = ""
    /// The row of Command-Tab, while it is in use.
    private(set) var switcher: (apps: [RunningApp], chosen: RunningApp?) = ([], nil)
    private var nextRow: [RunningApp] = []
    var onSwitcher: () -> Void = {}
    /// Before that, when it opens.
    var onSwitcherOpen: () -> Void = {}
    var onChange: () -> Void = {}
    var onFocusMenuBar: () -> Void = {}
    var onForceQuit: () -> Void = {}
    var onLogOut: () -> Void = {}
    /// Where there is a lock screen to ask for the password.
    let canLock = ProcessInfo.processInfo.environment["LARKSPUR_LOCK"].map { !$0.isEmpty } ?? false
    func lock() { larkspur_shell_v1_lock(object) }
    /// A key of the keyboard on the screen, numbered as the kernel numbers keys.
    func pressKey(_ code: UInt32, _ pressed: Bool) { larkspur_shell_v1_press_key(object, code, pressed ? 1 : 0) }
    /// What an app that was let control the computer does with the pointer and the keyboard.
    enum Remote {
        /// To a place of a picture of a screen that was so large.
        case point(screen: String, x: Double, y: Double, width: Int, height: Int)
        case move(dx: Double, dy: Double)
        case button(UInt32, pressed: Bool)
        /// By so much as a trackpad, or by steps of a wheel.
        case scroll(dx: Double, dy: Double, finished: Bool)
        case steps(x: Int32, y: Int32)
        /// Numbered as the kernel numbers keys, or an xkb key symbol.
        case key(UInt32, isSymbol: Bool, pressed: Bool)
    }
    func remote(_ what: Remote) {
        switch what {
        case let .point(screen, x, y, width, height): larkspur_shell_v1_remote_point(object, screen, wl_fixed_from_double(x), wl_fixed_from_double(y), UInt32(clamping: width), UInt32(clamping: height))
        case let .move(dx, dy): larkspur_shell_v1_remote_move(object, wl_fixed_from_double(dx), wl_fixed_from_double(dy))
        case let .button(button, pressed): larkspur_shell_v1_remote_button(object, button, pressed ? 1 : 0)
        case let .scroll(dx, dy, finished): larkspur_shell_v1_remote_scroll(object, wl_fixed_from_double(dx), wl_fixed_from_double(dy), 0, 0, finished ? 1 : 0)
        case let .steps(x, y): larkspur_shell_v1_remote_scroll(object, 0, 0, x, y, 0)
        case let .key(key, isSymbol, pressed): larkspur_shell_v1_remote_key(object, key, isSymbol ? 1 : 0, pressed ? 1 : 0)
        }
    }
    /// Displays come on for something urgent.
    func wake() { larkspur_shell_v1_wake(object) }
    /// Everything ends, and the login screen comes back.
    func endSession() { larkspur_shell_v1_end_session(object) }
    var onFocusDock: () -> Void = {}
    var onToggleDockHiding: () -> Void = {}
    var onSearch: () -> Void = {}
    /// As in the protocol.
    enum StatusPart: UInt32 { case menus, notifications, controlCenter, focus }
    enum MediaKey: UInt32 { case volumeUp, volumeDown, mute, muteMicrophone, brightnessUp, brightnessDown, play, stop, next, previous, keyboardLightUp, keyboardLightDown }
    var onStatus: (StatusPart) -> Void = { _ in }
    var onMediaKey: (MediaKey, _ pressed: Bool, _ fine: Bool) -> Void = { _, _, _ in }
    /// A finger touched the screen, or the mouse is used again.
    var onTouched: (Bool) -> Void = { _ in }
    /// The keyboard was folded away or taken off; whether a keyboard with letters is there at all.
    var onTabletMode: (_ on: Bool, _ keyboard: Bool) -> Void = { _, _ in }
    /// A place to type is in use, and whether a finger put it there.
    var onTyping: (_ active: Bool, _ touched: Bool) -> Void = { _, _ in }
    var onMoveDock: (_ screen: String) -> Void = { _ in }
    /// The keyboard layouts, and the one in use.
    private(set) var layouts: [KeyboardLayout] = [], layout = 0
    var onLayout: () -> Void = {}
    /// A film is being made of the screen.
    private(set) var isRecording = false
    var onRecording: () -> Void = {}
    /// The screens whose wallpaper is dark enough for white text at the top.
    private(set) var darkWallpapers: Set<String> = []
    func stopRecording() { larkspur_shell_v1_stop_recording(object) }
    /// Lets the user choose what to take a picture of.
    func showCapturePanel() { larkspur_shell_v1_take_picture(object, LARKSPUR_SHELL_V1_PICTURE_PANEL.rawValue) }
    /// Another app asks to see the screen. SharePortal tells which.
    func share() { larkspur_shell_v1_take_picture(object, LARKSPUR_SHELL_V1_PICTURE_SHARE.rawValue) }
    func useLayout(_ index: Int) { larkspur_shell_v1_use_layout(object, UInt32(index)) }
    private var object: OpaquePointer?

    func connect() {
        Self.current = self
        Application.shared.forEachGlobal { [unowned self] registry, name, interface in
            guard interface == "larkspur_shell_v1", object == nil else { return }
            object = OpaquePointer(wl_registry_bind(registry, name, cwl_larkspur_shell_v1(), 4))
            larkspur_shell_v1_add_listener(object, Self.listener, Unmanaged.passUnretained(self).toOpaque())
        }
    }

    /// The app that menus are for.
    var current: RunningApp? { front ?? apps.first(where: \.isShell) }

    private func app(_ object: OpaquePointer?) -> RunningApp? { object.flatMap { object in apps.first { $0.object == object } } }

    private func readMenu(_ object: OpaquePointer?, _ fd: Int32, _ size: UInt32, _ serial: UInt32) {
        defer { close(fd) }
        guard let app = app(object), size > 0, size <= 1 << 20 else { return }
        var data = Data(count: Int(size)), done = 0
        data.withUnsafeMutableBytes {
            while done < $0.count {
                let n = pread(fd, $0.baseAddress! + done, $0.count - done, off_t(done))
                if n <= 0 { break }
                done += n
            }
        }
        if done == data.count, let menu = try? JSONDecoder().decode(MenuDescription.self, from: data) { app.menu = menu }
        app.onMenu(serial)
    }

    func setDock(_ strip: ScreenStrip, thickness: Double, hides: Bool) {
        larkspur_shell_v1_set_dock(object, strip.wlSurface, strip.edge.rawValue, UInt32(thickness.rounded(.up)), hides ? 1 : 0)
    }

    // MARK: The overview

    /// Those of a screen, from left to right.
    func spaces(on screen: String) -> [Space] { allSpaces.filter { $0.screen == screen }.sorted { $0.index < $1.index } }
    func showOverview(_ kind: Overview) { larkspur_shell_v1_show_overview(object, kind.rawValue) }
    /// Windows leave the first `top` points free.
    func setOverviewPart(_ cover: ScreenCover, top: Double) { larkspur_shell_v1_set_overview_part(object, cover.wlSurface, wl_fixed_from_double(top)) }
    func addSpace(on screen: String) { larkspur_shell_v1_add_space(object, screen) }
    /// Where windows are dropped for a desktop of their own.
    func placeNewSpace(_ r: Rect, on cover: ScreenCover) {
        let fixed = { (v: Double) in wl_fixed_from_double(v) }
        larkspur_shell_v1_place_new_space(object, cover.wlSurface, fixed(r.x), fixed(r.y), fixed(r.width), fixed(r.height))
    }
    private func space(_ object: OpaquePointer?) -> Space? { object.flatMap { object in allSpaces.first { $0.object == object } } }

    /// The files with the user's choices have changed.
    /// Every key comes here while a shortcut is recorded.

    private func window(_ object: OpaquePointer?) -> ShellWindow? { object.flatMap { object in windows.first { $0.object == object } } }

    private static func from(_ data: UnsafeMutableRawPointer?) -> WindowServer {
        Unmanaged<WindowServer>.fromOpaque(data!).takeUnretainedValue()
    }
    private static func text(_ s: UnsafePointer<CChar>?) -> String { s.map { String(cString: $0) } ?? "" }

    private static let listener = Listeners.make(larkspur_shell_v1_listener(
        recording: { data, _, on in from(data).isRecording = on != 0; from(data).onRecording() },
        space_added: { data, _, id in
            from(data).allSpaces.append(Space(id!))
            larkspur_shell_space_v1_add_listener(id, spaceListener, data)
        },
        overview: { data, _, kind, leaving in from(data).overview = (.init(rawValue: kind) ?? .none, leaving != 0) },
        app: { data, _, id in
            let app = RunningApp(id!)
            from(data).apps.append(app)
            larkspur_shell_app_v1_add_listener(id, appListener, data)
        },
        front: { data, _, app in
            from(data).front = from(data).app(app)
            from(data).front?.wantsAttention = false
            RecentApps.note(from(data).front)
        },
        window: { data, _, title, state in
            func has(_ flag: larkspur_shell_v1_window_state) -> Bool { state & flag.rawValue != 0 }
            from(data).window = Window(
                title: text(title), exists: has(LARKSPUR_SHELL_V1_WINDOW_STATE_EXISTS),
                canClose: has(LARKSPUR_SHELL_V1_WINDOW_STATE_CLOSABLE), canMinimize: has(LARKSPUR_SHELL_V1_WINDOW_STATE_MINIMIZABLE),
                canZoom: has(LARKSPUR_SHELL_V1_WINDOW_STATE_ZOOMABLE), isFullscreen: has(LARKSPUR_SHELL_V1_WINDOW_STATE_FULLSCREEN))
        },
        gtk_menu: { data, _, bus, menuBar, appMenu, appActions, windowActions in
            from(data).exported = .gtk(GtkMenuAddress(bus: text(bus), menuBar: text(menuBar), appMenu: text(appMenu),
                appActions: text(appActions), windowActions: text(windowActions)))
        },
        dbus_menu: { data, _, name, path in from(data).exported = .dbus(name: text(name), path: text(path)) },
        no_menu: { data, _, rank, count in from(data).exported = .none(rank: Int(rank), count: Int(count)) },
        screen: { data, _, name in from(data).screen = text(name) },
        wallpaper_tone: { data, _, screen, isDark in
            let name = String(cString: screen!)
            if isDark != 0 { from(data).darkWallpapers.insert(name) } else { from(data).darkWallpapers.remove(name) }
        },
        focus_menu_bar: { data, _ in from(data).onFocusMenuBar() },
        show_force_quit: { data, _ in from(data).onForceQuit() },
        window_added: { data, _, id in
            from(data).windows.append(ShellWindow(id!))
            larkspur_shell_window_v1_add_listener(id, windowListener, data)
        },
        focus_dock: { data, _ in from(data).onFocusDock() },
        toggle_dock_hiding: { data, _ in from(data).onToggleDockHiding() },
        search: { data, _ in from(data).onSearch() },
        status: { data, _, part in StatusPart(rawValue: part).map(from(data).onStatus) },
        log_out: { data, _ in from(data).onLogOut() },
        layouts: { data, _, names, index in
            let server = from(data)
            (server.layouts, server.layout) = (text(names).split(separator: ",").map { KeyboardLayout.find(String($0)) }, Int(index))
            server.onLayout()
        },
        media_key: { data, _, key, pressed, fine in if let key = MediaKey(rawValue: key) { from(data).onMediaKey(key, pressed != 0, fine != 0) } },
        move_dock: { data, _, screen in from(data).onMoveDock(text(screen)) },
        bell: { _, _ in Sound.alert() },
        switcher_app: { data, _, app in if let app = from(data).app(app) { from(data).nextRow.append(app) } },
        switcher: { data, _, chosen in
            let server = from(data), chosen = server.app(chosen)
            if !server.nextRow.isEmpty { server.switcher.apps = server.nextRow }
            server.nextRow = []
            if server.switcher.chosen == nil, chosen != nil { server.onSwitcherOpen() }
            server.switcher = (chosen == nil ? [] : server.switcher.apps, chosen)
            server.onSwitcher()
        },
        done: { data, _ in from(data).onChange() },
        touched: { data, _, on in from(data).onTouched(on != 0) },
        tablet_mode: { data, _, on, keyboard in from(data).onTabletMode(on != 0, keyboard != 0) },
        typing: { data, _, active, touched in from(data).onTyping(active != 0, touched != 0) }))

    private static let spaceListener = Listeners.make(larkspur_shell_space_v1_listener(
        position: { data, object, screen, index in
            guard let space = from(data).space(object) else { return }
            (space.screen, space.index) = (text(screen), Int(index))
        },
        full_screen: { data, object, app, title in
            guard let space = from(data).space(object) else { return }
            (space.isFull, space.app, space.title) = (true, from(data).app(app), text(title))
        },
        state: { data, object, state in
            guard let space = from(data).space(object) else { return }
            space.isCurrent = state & LARKSPUR_SHELL_SPACE_V1_STATE_CURRENT.rawValue != 0
            space.isTarget = state & LARKSPUR_SHELL_SPACE_V1_STATE_TARGET.rawValue != 0
        },
        closed: { data, object in
            from(data).allSpaces.removeAll { $0.object == object }
            larkspur_shell_space_v1_destroy(object)
        }))

    private static let windowListener = Listeners.make(larkspur_shell_window_v1_listener(
        thumbnail: { data, object, screen, x, y, width, height in
            let number = { (v: wl_fixed_t) in wl_fixed_to_double(v) }
            let frame = Rect(number(x), number(y), number(width), number(height))
            from(data).window(object)?.thumbnail = frame.width > 0 && frame.height > 0 ? (text(screen), frame) : nil
        },
        app: { data, object, app in from(data).window(object)?.app = from(data).app(app) },
        title: { data, object, title in from(data).window(object)?.title = text(title) },
        state: { data, object, state in
            guard let window = from(data).window(object) else { return }
            window.isMinimized = state & LARKSPUR_SHELL_WINDOW_V1_STATE_MINIMIZED.rawValue != 0
            window.isMain = state & LARKSPUR_SHELL_WINDOW_V1_STATE_MAIN.rawValue != 0
        },
        size: { data, object, width, height in from(data).window(object)?.size = Size(Double(max(1, width)), Double(max(1, height))) },
        closed: { data, object in
            from(data).windows.removeAll { $0.object == object }
            larkspur_shell_window_v1_destroy(object)
        }))

    private static let appListener = Listeners.make(larkspur_shell_app_v1_listener(
        identity: { data, object, kind, id, name, pid in
            guard let app = from(data).app(object) else { return }
            app.isShell = kind == LARKSPUR_SHELL_APP_V1_KIND_SHELL.rawValue
            (app.kind, app.id, app.ownName, app.pid) = (app.isShell ? .native : .init(rawValue: kind) ?? .linux, text(id), text(name), pid)
        },
        state: { data, object, hidden, busy, windows in
            guard let app = from(data).app(object) else { return }
            (app.isHidden, app.isBusy, app.windows) = (hidden != 0, busy != 0, Int(windows))
        },
        menu: { data, object, fd, size, serial in from(data).readMenu(object, fd, size, serial) },
        menu_used: { data, object, item in from(data).app(object)?.onMenuUsed(item) },
        badge: { data, object, badge in from(data).app(object)?.badge = String(text(badge).prefix(12)) },
        attention: { data, object in from(data).app(object)?.wantsAttention = true },
        closed: { data, object in
            let server = from(data)
            if server.front?.object == object { server.front = nil }
            server.apps.removeAll { $0.object == object }
            server.switcher.apps.removeAll { $0.object == object }
            larkspur_shell_app_v1_destroy(object)
        },
        icon: { data, object, fd, width, height in
            defer { close(fd) }
            guard let app = from(data).app(object) else { return }
            app.liveIcon = readIcon(fd, Int(width), Int(height))
        }))
    /// Pixels that come from an app. Read, not mapped, as the app could make the file shorter meanwhile.
    private static func readIcon(_ fd: Int32, _ width: Int, _ height: Int) -> Image? {
        guard (1...512).contains(width), (1...512).contains(height) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let read = pixels.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
        guard read == pixels.count else { return nil }
        return pixels.withUnsafeBytes { Image(pixels: $0, width: width, height: height) }
    }
}

extension RunningApp {
    /// For its icon.
    var subject: Icons.Subject {
        let entry = DesktopEntry.find(id)
        return .app(id: entry?.id ?? id, icon: entry?.icon ?? id, name: name)
    }
}
