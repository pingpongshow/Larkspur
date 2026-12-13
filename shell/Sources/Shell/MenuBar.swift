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
        status.openSound = { [unowned self] in system.showSound() }
        status.banners.announce = { [unowned self] in announce($0) }
        Levels.shared.announce = { [unowned self] in announce($0) }
        server.onFocusMenuBar = { [unowned self] in
            let active = bars.first { $0.bar.screen.name == server.screen } ?? bars.first
            active?.view.menus.openFirst()
        }
        server.onForceQuit = { [unowned self] in system.showForceQuit() }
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
            guard let bar = ScreenBar("Menu Bar", on: screen, height: Self.height, content: view) else { continue }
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
        var entries = [MenuBarView.Entry("System", symbol: .larkspur, menu: system.menu)]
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
                if !has("Window") {
                    let window = ("Window", BasicMenus.window(app, server.window, withFullscreen: self.source?.key != .basic(ObjectIdentifier(app))))
                    menus.insert(window, at: menus.last?.title == "Help" ? menus.count - 1 : menus.count)
                }
                menus.insert((app.name, BasicMenus.app(app, source.appItems)), at: 0)
            }
            entries += menus.enumerated().map { .init($0.element.title, isBold: $0.offset == 0, menu: $0.element.menu) }
        }
        for (bar, view) in bars {
            view.menus.show(entries)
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
    private let background = MaterialView(.menuBar)
    let menus = MenuBarView(), announcer = Announcer()
    let status = StatusView()
    var isDimmed = false { didSet { (menus.isDimmed, status.isDimmed) = (isDimmed, isDimmed) } }

    init() {
        super.init()
        addSubview(background)
        addSubview(announcer)
        background.addSubview(menus)
        background.addSubview(status)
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
    private let date = DateFormatter(), time = DateFormatter()
    private var changes: [Bus.Subscription] = []

    func start() {
        date.setLocalizedDateFormatFromTemplate("EEEdMMM")
        time.setLocalizedDateFormatFromTemplate("jmm")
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
        (date.timeZone, time.timeZone) = (.current, .current)
        let now = Date()
        // Short, without the comma that some languages put after the day.
        let new = date.string(from: now).replacingOccurrences(of: ",", with: "") + "  " + time.string(from: now)
        if new != text { text = new; onChange(new) }
    }
    private func tick() {
        update()
        // Never long past the full minute, also when the clock was set.
        let second = Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
        Application.shared.loop.schedule(after: min(60.02 - second, 15)) { [weak self] in self?.tick() }
    }
}

extension Symbol {
    /// The flower that gives the system its name.
    static let larkspur = Symbol(path: "M10 10.2 C7.4 8.6 7.2 4.6 10 2.4 C12.8 4.6 12.6 8.6 10 10.2 Z "
        + "M10 10.2 C11 7.4 14.7 5.9 17.5 7.6 C16.3 11 12.7 12.2 10 10.2 Z M10 10.2 C13 10.3 15.5 13.3 14.6 16.6 C11.1 16.4 9.1 13.2 10 10.2 Z "
        + "M10 10.2 C10.9 13.2 8.9 16.4 5.4 16.6 C4.5 13.3 7 10.3 10 10.2 Z M10 10.2 C7.3 12.2 3.7 11 2.5 7.6 C5.3 5.9 9 7.4 10 10.2 Z")
}
