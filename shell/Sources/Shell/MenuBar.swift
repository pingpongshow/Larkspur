import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The menu bar of every screen, and what is in it.
final class MenuBar {
    static let height = 24.0
    /// A menu opens without the latest changes if the app takes longer.
    private static let patience = 0.15

    private let server: WindowServer
    private let registrar = MenuRegistrar()
    private let clock = Clock()
    private let system: SystemMenu
    private let status: StatusArea
    func themeChanged() { status.tray.themeChanged() }
    private var bars: [(bar: ScreenBar, view: BarView)] = []
    private var source: (key: SourceKey, menus: MenuSource)?

    private enum SourceKey: Equatable {
        case native(ObjectIdentifier), basic(ObjectIdentifier), gtk(GtkMenuAddress), dbus(String, String), none
    }

    init(_ server: WindowServer) {
        self.server = server
        system = SystemMenu(server)
        status = StatusArea(server)
        status.measure = { [unowned self] in measure($0) }
        status.banners.announce = { [unowned self] in announce($0) }
        Levels.shared.announce = { [unowned self] in announce($0) }
        server.onFocusMenuBar = { [unowned self] in
            let active = bars.first { $0.bar.screen.name == server.screen } ?? bars.first
            active?.view.menus.openFirst()
        }
        server.onForceQuit = { [unowned self] in system.showForceQuit() }
        server.onLogOut = { [unowned self] in system.logOut() }
        registrar.onChange = { [unowned self] in refresh() }
        clock.onChange = { [unowned self] in for (_, view) in bars { view.status.time = $0 } }
        updateScreens()
        clock.start()
    }

    /// Screens came or went.
    func updateScreens() {
        let screens = Application.shared.screens
        for (bar, _) in bars where !screens.contains(where: { $0 === bar.screen }) { bar.close() }
        bars.removeAll { entry in !screens.contains { $0 === entry.bar.screen } }
        for screen in screens where !bars.contains(where: { $0.bar.screen === screen }) {
            let view = BarView()
            view.status.time = clock.text
            guard let bar = ScreenBar(tr("Menu Bar"), on: screen, height: Self.height, content: view) else { continue }
            view.menus.prepare = { [unowned self] in prepare($0, $1) }
            view.menus.didClose = { [unowned self] in if let i = sourceIndex($0) { source?.menus.didClose(i) } }
            bars.append((bar, view))
            status.add(view.status, bar)
        }
        status.updateScreens()
        refresh()
    }

    /// How wide a screen is, and its scale.
    func measure(_ screen: Screen) -> (width: Double, scale: Double) {
        bars.first { $0.bar.screen === screen }.map { ($0.bar.currentSize.width, $0.bar.scale) } ?? (1280, 2)
    }

    var systemActions: [SystemAction] { system.actions }

    /// Lets a screen reader say something that is not in any window.
    func announce(_ text: String) { bars.first?.view.announcer.text = text }

    // MARK: Contents

    /// How many titles come before those from the source.
    private var isNative: Bool { server.current?.kind == .native }
    private func sourceIndex(_ index: Int) -> Int? {
        let first = isNative ? 1 : 2
        return index >= first ? index - first : nil
    }

    private func updateSource() {
        guard let app = server.current else { source = nil; return }
        let key: SourceKey
        if app.kind == .native { key = .native(ObjectIdentifier(app)) } else {
            switch server.exported {
            case .gtk(let address): key = .gtk(address)
            case .dbus(let name, let path): key = .dbus(name, path)
            case .none(let rank, _):
                key = registrar.menu(of: app, rank: rank).map { .dbus($0.name, $0.path) } ?? .basic(ObjectIdentifier(app))
            }
        }
        guard source?.key != key else { return }
        let menus: MenuSource
        switch key {
        case .native:
            let native = NativeMenus(app)
            native.onUse = { [unowned self] index in flash(index + 1) }
            menus = native
        case .gtk(let address): menus = GtkMenus(address)
        case .dbus(let name, let path): menus = DBusMenus(name, path)
        case .basic, .none: menus = MenuSource()
        }
        menus.onChange = { [unowned self] in refresh() }
        source = (key, menus)
    }

    func refresh() {
        updateSource()
        system.update()
        var entries = [MenuBarView.Entry(tr("System"), symbol: .larkspur, menu: system.menu)]
        if let app = server.current, let source = source?.menus {
            source.rules = KeyboardSettings.store.settings.rules(for: app.id)
            var menus = source.menus
            if app.kind == .native {
                // Until it has said more, at least the name shows.
                if menus.isEmpty { menus = [(app.name, BasicMenus.app(app, []))] }
            } else {
                // One that says nothing useful gets the basic ones after all.
                if menus.isEmpty { menus = BasicMenus.menus(for: app, server.window) }
                // Quitting is in the menu with the app's name.
                for (_, menu) in menus where menu.items.last?.shortcut == Shortcut("q") {
                    menu.items.removeLast()
                    if menu.items.last?.isSeparator == true { menu.items.removeLast() }
                }
                let has = { (title: String) in menus.contains { $0.title == title } }
                if !has(tr("Window")) {
                    let window = (tr("Window"), BasicMenus.window(app, server.window, withFullscreen: self.source?.key != .basic(ObjectIdentifier(app))))
                    menus.insert(window, at: [tr("Help"), tr("Help")].contains(menus.last?.title ?? "") ? menus.count - 1 : menus.count)
                }
                menus.insert((app.name, BasicMenus.app(app, source.appItems)), at: 0)
            }
            entries += menus.enumerated().map { .init($0.element.title, isBold: $0.offset == 0, menu: $0.element.menu) }
        }
        for (bar, view) in bars {
            view.menus.show(entries)
            // A window that fills the screen has nothing to write on.
            let isCovered = server.spaces(on: bar.screen.name).contains { $0.isCurrent && $0.isFull }
            view.isOnWallpaper = !isCovered
            view.hasDarkWallpaper = server.darkWallpapers.contains(bar.screen.name)
            view.isDimmed = bars.count > 1 && bar.screen.name != server.screen
        }
    }

    // MARK: Use

    private func prepare(_ index: Int, _ ready: @escaping () -> Void) {
        guard let i = sourceIndex(index), let source = source?.menus else { return ready() }
        var isReady = false
        let once = { if !isReady { isReady = true; ready() } }
        source.prepare(i, once)
        if !isReady { Application.shared.loop.schedule(after: Self.patience, once) }
    }

    private func flash(_ index: Int) {
        let active = bars.first { $0.bar.screen.name == server.screen } ?? bars.first
        active?.view.menus.flash(index)
    }
}

/// The menus at one side; the time and how the computer stands at the other.
final class BarView: View {
    /// Only where the bar lies on a window; on the wallpaper it has none.
    private let background = MaterialView(.menuBar)
    var isOnWallpaper = false { didSet { if isOnWallpaper != oldValue { update() } } }
    var hasDarkWallpaper = false { didSet { if hasDarkWallpaper != oldValue { update() } } }
    private func update() {
        background.isHidden = isOnWallpaper
        let ink = isOnWallpaper ? hasDarkWallpaper ? Color(1, 1, 1) : Color(hex: 0x15181D) : nil
        (menus.ink, status.ink) = (ink, ink)
        setNeedsDisplay()
    }
    let menus = MenuBarView(), announcer = Announcer()
    let status = StatusView()
    var isDimmed = false { didSet { (menus.isDimmed, status.isDimmed) = (isDimmed, isDimmed) } }

    init() {
        super.init()
        addSubview(background)
        addSubview(announcer)
        addSubview(menus)
        addSubview(status)
    }
    override func layout() {
        background.frame = bounds
        let width = status.naturalSize().width, side = 4.0, gap = 16.0
        let rtl = Theme.isRightToLeft
        status.frame = Rect(rtl ? side : bounds.width - side - width, 0, width, bounds.height)
        let room = bounds.width - side - width - gap - 8
        menus.frame = Rect(rtl ? bounds.width - 8 - room : 8, 0, room, bounds.height)
    }
}

/// Cannot be seen. Screen readers say its text when it changes.
final class Announcer: View {
    var text = "" { didSet { if text != oldValue { setNeedsDisplay(); accessibilityLabel = nil } } }
    override var accessibility: Accessibility? {
        guard !text.isEmpty else { return nil }
        var out = Accessibility(.label, value: text)
        out.isAnnounced = true
        return out
    }
}

/// The date and time as text, in the user's language.
final class Clock {
    private(set) var text = ""
    var onChange: (String) -> Void = { _ in }
    private var changes: [Bus.Subscription] = [], next: EventLoop.Timer?

    func start() {
        RegionSettings.store.onChange = { [weak self] in self?.tick() }
        tick()
        // The time zone or the clock itself may be set, also after sleep.
        for (path, interface, signal) in [
            ("/org/freedesktop/timedate1", "org.freedesktop.DBus.Properties", "PropertiesChanged"),
            ("/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep"),
        ] {
            changes.append(Bus.system.subscribe(nil, path, interface, signal) { [weak self] _ in
                NSTimeZone.resetSystemTimeZone()
                self?.update()
            })
        }
    }
    private func update() {
        let new = RegionSettings.store.settings.clock(Date())
        Icons.shared.checkDay()
        if new != text { text = new; onChange(new) }
    }
    private func tick() {
        update()
        // Never long past the full minute, also when the clock was set.
        let step = RegionSettings.store.settings.showsSeconds ? 1.0 : 60.0, past = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: step)
        next?.cancel()
        next = Application.shared.loop.schedule(after: min(step + 0.02 - past, 15)) { [weak self] in self?.tick() }
    }
}
