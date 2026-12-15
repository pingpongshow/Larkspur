import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The menu behind the flower: what concerns the whole computer.
final class SystemMenu {
    private let server: WindowServer
    let menu = Menu([])
    private var can: Set<Power> = []
    private lazy var forceQuit = ForceQuitWindow(server)
    private weak var aboutWindow: Window?
    private weak var question: Window?
    private var ending: Ending?

    enum Power: String, CaseIterable {
        case sleep = "Suspend", restart = "Reboot", shutDown = "PowerOff"
        /// That is not for logind, but for the window server.
        case logOut = ""
        var title: String {
            switch self {
            case .sleep: tr("Sleep")
            case .restart: tr("Restart")
            case .shutDown: tr("Shut Down")
            case .logOut: tr("Log Out")
            }
        }
        var question: (title: String, message: String) {
            switch self {
            case .logOut: (tr("Are you sure you want to quit all apps and log out now?"), tr("If you do nothing, you will be logged out in 60 seconds."))
            case .restart: (tr("Are you sure you want to restart your computer now?"), tr("If you do nothing, the computer will restart in 60 seconds."))
            case .shutDown: (tr("Are you sure you want to shut down your computer now?"), tr("If you do nothing, the computer will shut down in 60 seconds."))
            case .sleep: (tr("Are you sure you want to sleep your computer now?"), tr("If you do nothing, the computer will sleep in 60 seconds."))
            }
        }
    }
    private static let logind = ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager")

    init(_ server: WindowServer) {
        self.server = server
        KeyboardSettings.store.onChange = { [unowned self] in update() }
        serve()
        for power in Power.allCases where power != .logOut {
            let (name, path, interface) = Self.logind
            Bus.system.call(name, path, interface, "Can" + power.rawValue) { [weak self] result in
                guard let self, case .success(let values) = result, let answer = values.first?.string else { return }
                if answer == "yes" || answer == "challenge" { can.insert(power) }
                update()
            }
        }
        update()
    }

    func update() {
        func item(_ power: Power, _ title: String, _ action: @escaping () -> Void) -> MenuItem {
            MenuItem(title, isEnabled: can.contains(power), action: action)
        }
        menu.items = [
            MenuItem(tr("About This Computer")) { [unowned self] in showAbout() },
            .separator,
            MenuItem(tr("Settings…")) { SettingsApp.open() },
            .separator,
            MenuItem(tr("Recent Items"), submenu: RecentItems.menu(server)),
            .separator,
            MenuItem(tr("Force Quit…"), shortcut: Shortcut(.escape, [.command, .option])) { [unowned self] in showForceQuit() },
            .separator,
            item(.sleep, tr("Sleep")) { [unowned self] in carryOut(.sleep) },
            item(.restart, tr("Restart…")) { [unowned self] in ask(.restart) },
            item(.shutDown, tr("Shut Down…")) { [unowned self] in ask(.shutDown) },
            .separator,
            MenuItem(tr("Lock Screen", context: "action"), shortcut: KeyboardSettings.store.settings.shortcut(for: .lock), isEnabled: server.canLock) { [unowned self] in server.lock() },
            MenuItem(tr("Log Out \(Self.me)…"), shortcut: KeyboardSettings.store.settings.shortcut(for: .logOut)) { [unowned self] in logOut() },
        ]
    }

    func showForceQuit() { forceQuit.show() }
    func logOut() { ask(.logOut) }
    private static let me: String = {
        let full = NSFullUserName().split(separator: ",").first.map(String.init) ?? ""
        return full.isEmpty ? NSUserName() : full
    }()

    /// The same for the search, with other words for each.
    var actions: [SystemAction] {
        func power(_ power: Power, _ symbol: Symbol, _ words: [String], _ action: @escaping () -> Void) -> [SystemAction] {
            can.contains(power) ? [SystemAction(title: power.title, symbol: symbol, keywords: words, run: action)] : []
        }
        // About has a window of its own here.
        return SettingsApp.Page.allCases.filter { $0 != .about }.map { page in
            SystemAction(title: page.title, symbol: page.symbol, keywords: page.keywords + [tr("Settings"), tr("Preferences")]) { SettingsApp.open(page) }
        } + [
            SystemAction(title: tr("Do Not Disturb"), symbol: .moon, keywords: [tr("Focus"), tr("Notifications"), tr("Quiet")]) { Notifications.shared.setFocused(!Notifications.shared.isFocused) },
            SystemAction(title: tr("About This Computer"), symbol: .computer, keywords: [tr("System Information"), tr("Version"), tr("Memory"), tr("Processor")]) { [unowned self] in showAbout() },
            SystemAction(title: tr("Force Quit"), symbol: .cross, keywords: [tr("Kill"), tr("Not Responding")]) { [unowned self] in showForceQuit() },
        ] + power(.sleep, .moon, [tr("Suspend"), tr("Standby")]) { [unowned self] in carryOut(.sleep) }
            + power(.restart, .restart, [tr("Reboot")]) { [unowned self] in ask(.restart) }
            + power(.shutDown, .power, [tr("Power Off"), tr("Turn Off")]) { [unowned self] in ask(.shutDown) }
            + (server.canLock ? [SystemAction(title: tr("Lock Screen", context: "action"), symbol: .lock, keywords: [tr("Password"), tr("Away")]) { [unowned self] in server.lock() }] : [])
            + [SystemAction(title: tr("Log Out"), symbol: .user, keywords: [tr("Sign Out"), tr("Leave"), tr("End Session")]) { [unowned self] in logOut() }]
    }

    // MARK: Power

    /// Other programs may ask for a restart, but a person has to say yes to it here.
    private func serve() {
        Bus.session.serve("org.larkspur.Shell", "/org/larkspur/Shell") { [unowned self] call in
            guard call.interface == "org.larkspur.Shell", call.member == "AskToRestart" else { return nil }
            ask(.restart)
            return []
        }
    }

    private func carryOut(_ power: Power) {
        if power == .logOut { return server.endSession() }
        let (name, path, interface) = Self.logind
        Bus.system.call(name, path, interface, power.rawValue, [.bool(true)], timeout: 60, canAsk: true) { result in
            guard case .failure(let error) = result else { return }
            let problem = switch power {
            case .sleep: tr("The computer could not sleep.")
            case .restart: tr("The computer could not restart.")
            case .shutDown: tr("The computer could not shut down.")
            case .logOut: tr("The computer could not log out.")
            }
            Alert(problem, message: error.message, style: .warning).show()
        }
    }

    /// Asks first, and goes ahead by itself after a minute.
    private func ask(_ power: Power) {
        if let question { return question.activate() }
        let alert = Alert(power.question.title, message: power.question.message)
        var timer: EventLoop.Timer?
        alert.button(power.title) { [unowned self] in timer?.cancel(); end(power) }
        alert.button(tr("Cancel"), role: .cancel) { timer?.cancel() }
        let window = alert.show()
        question = window
        timer = Application.shared.loop.schedule(after: 60) { [unowned self, weak window] in
            window?.close()
            end(power)
        }
    }

    /// Apps quit first, as they may have something to save.
    private final class Ending {
        let power: Power
        var timer: EventLoop.Timer?
        var checks = 0
        init(_ power: Power) { self.power = power }
    }
    private func end(_ power: Power) {
        guard ending == nil else { return }
        let ending = Ending(power)
        self.ending = ending
        let apps = server.apps.filter { !$0.isShell }
        for app in apps { app.perform(.quit) }
        ending.timer = Application.shared.loop.schedule(after: 0.1, every: 0.25) { [unowned self] in
            ending.checks += 1
            let left = server.apps.filter { app in !app.isShell && apps.contains { $0 === app } }
            if !left.isEmpty, ending.checks < 120 { return }
            ending.timer?.cancel()
            self.ending = nil
            guard let app = left.first else { return carryOut(power) }
            let title = switch power {
            case .sleep: tr("Sleep was interrupted.")
            case .restart: tr("Restart was interrupted.")
            case .shutDown: tr("Shut Down was interrupted.")
            case .logOut: tr("Log Out was interrupted.")
            }
            Alert(title, message: tr("“\(app.name)” did not quit. Quit it yourself, or try again."), style: .warning)
                .button(tr("Try Again")) { [unowned self] in end(power) }
                .button(tr("Cancel"), role: .cancel)
                .show()
        }
    }

    // MARK: About

    private func showAbout() {
        if let aboutWindow { return aboutWindow.activate() }
        let computer = Computer()
        let name = Label("Larkspur", font: Font(size: 24, weight: 700), alignment: .center)
        name.isHeading = true
        var views: [View] = [FlowerView(), name, Label(computer.system, font: Font(size: 12), isSecondary: true, alignment: .center)]
        for (title, value) in computer.parts {
            let left = Label(title, font: Font(size: 12, weight: 600), alignment: .trailing)
            let right = Label(value, font: Font(size: 12), isSecondary: true, maxLines: 2)
            views.append(FactRow(left, right))
        }
        let facts = views[views.count - 1]
        views.append(Stack(.horizontal, [Spacer(), Button(tr("More Info…")) { Notifications.shared.openApp("org.larkspur.SystemInformation") }, Spacer()]))
        let stack = Stack(.vertical, spacing: 8, insets: Insets(top: 20, left: 24, bottom: 24, right: 24), alignment: .fill, views).spacing(2, after: name)
            .spacing(20, after: views[2]).spacing(20, after: facts)
        let width = 340.0
        let size = Size(width, stack.naturalSize(forWidth: width).height.rounded(.up))
        let window = Window(title: tr("About This Computer"), size: size, minimumSize: size)
        stack.frame = Rect(size: size)
        window.content.addSubview(stack)
        aboutWindow = window
    }

    private final class FlowerView: View {
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(84, 84) }
        override func draw(_ canvas: Canvas) { canvas.draw(.larkspur, in: bounds, size: 84, weight: 1.1, theme.accent) }
    }
    private final class FactRow: View {
        private let left: Label, right: Label
        private static let column = 84.0, gap = 10.0
        init(_ left: Label, _ right: Label) {
            (self.left, self.right) = (left, right)
            super.init()
            addSubview(left)
            addSubview(right)
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size {
            right.naturalSize(forWidth: max(0, (width ?? 400) - Self.column - Self.gap))
        }
        override func layout() {
            let rest = bounds.width - Self.column - Self.gap, rtl = Theme.isRightToLeft
            left.frame = Rect(rtl ? rest + Self.gap : 0, 0, Self.column, left.naturalSize().height)
            right.frame = Rect(rtl ? 0 : Self.column + Self.gap, 0, rest, bounds.height)
        }
    }
}

/// The list of apps to force to quit.
final class ForceQuitWindow {
    private let server: WindowServer
    private weak var window: Window?
    private var apps: [RunningApp] = []
    private var table: TableView?
    private var button: Button?
    private var timer: EventLoop.Timer?

    init(_ server: WindowServer) { self.server = server }

    func show() {
        if let window { return window.activate() }
        let table = TableView(list: 0, style: .plain) { [unowned self] row in
            guard apps.indices.contains(row) else { return "" }
            let name = apps[row].name
            return apps[row].isBusy ? tr("\(name) (not responding)") : name
        }
        let text = Label(tr("If an app does not respond for a while, select it and click Force Quit."), font: Font(size: 12), maxLines: 0)
        let button = Button(tr("Force Quit"), style: .prominent) { [unowned self] in confirm() }
        button.isDefault = true
        (self.table, self.button) = (table, button)
        let row = Stack(.horizontal, [Spacer(), button])
        let size = Size(340, 300)
        let stack = Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill, [text, table, row]).stretching(table)
        let window = Window(title: tr("Force Quit"), size: size, minimumSize: size)
        stack.frame = Rect(size: size)
        window.content.addSubview(stack)
        self.window = window
        table.onOpen = { [unowned self] _ in confirm() }
        table.onSelect = { [unowned self] _ in updateButton() }
        timer = Application.shared.loop.schedule(after: 0.5, every: 0.5) { [unowned self] in update() }
        window.onClose = { [unowned self] in timer?.cancel(); apps = [] }
        update()
        if let front = server.front, let i = apps.firstIndex(where: { $0 === front }) { table.selectedRows = [i] }
        updateButton()
        table.focus()
    }

    private var shown: [String] = []
    private func update() {
        let chosen = selectedApp
        let now = server.apps.filter { !$0.isShell }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let text = now.map { "\($0.name) \($0.isBusy)" }
        guard text != shown || now.count != apps.count else { return }
        (apps, shown) = (now, text)
        table?.rowCount = apps.count
        table?.reload()
        table?.selectedRows = IndexSet(apps.indices.filter { apps[$0] === chosen })
        updateButton()
    }
    private var selectedApp: RunningApp? { table?.selectedRows.first.flatMap { apps.indices.contains($0) ? apps[$0] : nil } }
    private func updateButton() { button?.isEnabled = selectedApp != nil }

    private func confirm() {
        guard let app = selectedApp else { return }
        Alert(tr("Do you want to force “\(app.name)” to quit?"), message: tr("You will lose any unsaved changes."), style: .warning)
            .button(tr("Force Quit")) { [weak app] in app?.perform(.forceQuit) }
            .button(tr("Cancel"), role: .cancel)
            .show(on: window)
    }
}
