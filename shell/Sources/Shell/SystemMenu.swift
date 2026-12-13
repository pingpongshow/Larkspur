import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The menu behind the flower: what concerns the whole computer.
final class SystemMenu {
    private let server: WindowServer
    let menu = Menu([])
    private var can: Set<Power> = []
    /// It also passes on changes of the settings file.
    private let keyboard: KeyboardSettingsWindow
    private let wallpaper: WallpaperSettingsWindow
    private let sound = SoundSettingsWindow()
    private lazy var forceQuit = ForceQuitWindow(server)
    private weak var aboutWindow: Window?
    private weak var question: Window?
    private var ending: Ending?

    enum Power: String, CaseIterable {
        case sleep = "Suspend", restart = "Reboot", shutDown = "PowerOff"
        var title: String {
            switch self {
            case .sleep: "Sleep"
            case .restart: "Restart"
            case .shutDown: "Shut Down"
            }
        }
    }
    private static let logind = ("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager")

    init(_ server: WindowServer) {
        self.server = server
        keyboard = KeyboardSettingsWindow(server)
        wallpaper = WallpaperSettingsWindow(server)
        for power in Power.allCases {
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
        keyboard.update()
        func item(_ power: Power, _ title: String, _ action: @escaping () -> Void) -> MenuItem {
            MenuItem(title, isEnabled: can.contains(power), action: action)
        }
        menu.items = [
            MenuItem("About This Computer") { [unowned self] in showAbout() },
            .separator,
            MenuItem("Wallpaper…") { [unowned self] in wallpaper.show() },
            MenuItem("Sound…") { [unowned self] in sound.show() },
            MenuItem("Keyboard…") { [unowned self] in keyboard.show() },
            .separator,
            MenuItem("Force Quit…", shortcut: Shortcut(.escape, [.command, .option])) { [unowned self] in showForceQuit() },
            .separator,
            item(.sleep, "Sleep") { [unowned self] in carryOut(.sleep) },
            item(.restart, "Restart…") { [unowned self] in ask(.restart) },
            item(.shutDown, "Shut Down…") { [unowned self] in ask(.shutDown) },
        ]
    }

    func showSound() { sound.show() }
    func showForceQuit() { forceQuit.show() }

    /// The same for the search, with other words for each.
    var actions: [SystemAction] {
        func power(_ power: Power, _ symbol: Symbol, _ words: [String], _ action: @escaping () -> Void) -> [SystemAction] {
            can.contains(power) ? [SystemAction(title: power.title, symbol: symbol, keywords: words, run: action)] : []
        }
        return [
            SystemAction(title: "Wallpaper", symbol: .picture, keywords: ["Background", "Desktop Picture", "Settings"]) { [unowned self] in wallpaper.show() },
            SystemAction(title: "Sound", symbol: .speaker, keywords: ["Alert Sound", "Volume", "Audio", "Settings"]) { [unowned self] in sound.show() },
            SystemAction(title: "Keyboard", symbol: .keyboard, keywords: ["Shortcuts", "Modifier Keys", "Settings"]) { [unowned self] in keyboard.show() },
            SystemAction(title: "Do Not Disturb", symbol: .moon, keywords: ["Focus", "Notifications", "Quiet"]) { Notifications.shared.setFocused(!Notifications.shared.isFocused) },
            SystemAction(title: "About This Computer", symbol: .computer, keywords: ["System Information", "Version", "Memory", "Processor"]) { [unowned self] in showAbout() },
            SystemAction(title: "Force Quit", symbol: .cross, keywords: ["Kill", "Not Responding"]) { [unowned self] in showForceQuit() },
        ] + power(.sleep, .moon, ["Suspend", "Standby"]) { [unowned self] in carryOut(.sleep) }
            + power(.restart, .restart, ["Reboot"]) { [unowned self] in ask(.restart) }
            + power(.shutDown, .power, ["Power Off", "Turn Off"]) { [unowned self] in ask(.shutDown) }
    }

    // MARK: Power

    private func carryOut(_ power: Power) {
        let (name, path, interface) = Self.logind
        Bus.system.call(name, path, interface, power.rawValue, [.bool(true)], timeout: 60, canAsk: true) { result in
            guard case .failure(let error) = result else { return }
            Alert("The computer could not \(power.title.lowercased()).", message: error.message, style: .warning).show()
        }
    }

    /// Asks first, and goes ahead by itself after a minute.
    private func ask(_ power: Power) {
        if let question { return question.activate() }
        let alert = Alert("Are you sure you want to \(power.title.lowercased()) your computer now?",
                          message: "If you do nothing, the computer will \(power.title.lowercased()) in 60 seconds.")
        var timer: EventLoop.Timer?
        alert.button(power.title) { [unowned self] in timer?.cancel(); end(power) }
        alert.button("Cancel", role: .cancel) { timer?.cancel() }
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
            Alert("\(power.title) was interrupted.", message: "“\(app.name)” did not quit. Quit it yourself, or try again.", style: .warning)
                .button("Try Again") { [unowned self] in end(power) }
                .button("Cancel", role: .cancel)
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
        let stack = Stack(.vertical, spacing: 8, insets: Insets(top: 20, left: 24, bottom: 28, right: 24), alignment: .fill, views).spacing(2, after: name)
            .spacing(20, after: views[2])
        let width = 340.0
        let size = Size(width, stack.naturalSize(forWidth: width).height.rounded(.up))
        let window = Window(title: "About This Computer", size: size, minimumSize: size)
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

/// What this computer is made of.
struct Computer {
    var system = "", parts: [(String, String)] = []

    init() {
        func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
        func value(_ text: String, _ key: String, _ separator: Character) -> String? {
            for line in text.split(separator: "\n") where line.hasPrefix(key) {
                guard let at = line.firstIndex(of: separator), line[..<at].trimmingCharacters(in: .whitespaces) == key else { continue }
                return line[line.index(after: at)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"\t"))
            }
            return nil
        }
        system = value(read("/etc/os-release"), "PRETTY_NAME", "=").map { "Based on \($0)" } ?? ""
        let vendor = read("/sys/class/dmi/id/sys_vendor").trimmingCharacters(in: .whitespacesAndNewlines)
        let product = read("/sys/class/dmi/id/product_name").trimmingCharacters(in: .whitespacesAndNewlines)
        if !product.isEmpty { parts.append(("Model", product.hasPrefix(vendor) ? product : "\(vendor) \(product)")) }
        let cores = ProcessInfo.processInfo.processorCount
        let processor = value(read("/proc/cpuinfo"), "model name", ":")
        parts.append(("Processor", processor ?? "\(cores) cores"))
        let memory = Double(ProcessInfo.processInfo.physicalMemory) / Double(1 << 30)
        // The kernel keeps some for itself; memory is sold in even numbers.
        parts.append(("Memory", "\(Int((memory / 2).rounded(.up)) * 2) GB"))
        parts.append(("Graphics", Application.shared.rendererName))
        if let disk = try? FileManager.default.attributesOfFileSystem(forPath: "/"), let size = (disk[.systemSize] as? NSNumber)?.doubleValue,
           let free = (disk[.systemFreeSize] as? NSNumber)?.doubleValue {
            parts.append(("Storage", "\(Int(free / 1e9)) GB free of \(Int(size / 1e9)) GB"))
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
            return apps[row].name + (apps[row].isBusy ? " (not responding)" : "")
        }
        let text = Label("If an app does not respond for a while, select it and click Force Quit.", font: Font(size: 12), maxLines: 0)
        let button = Button("Force Quit", style: .prominent) { [unowned self] in confirm() }
        button.isDefault = true
        (self.table, self.button) = (table, button)
        let row = Stack(.horizontal, [Spacer(), button])
        let size = Size(340, 300)
        let stack = Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill, [text, table, row]).stretching(table)
        let window = Window(title: "Force Quit", size: size, minimumSize: size)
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
        Alert("Do you want to force “\(app.name)” to quit?", message: "You will lose any unsaved changes.", style: .warning)
            .button("Force Quit") { [weak app] in app?.perform(.forceQuit) }
            .button("Cancel", role: .cancel)
            .show(on: window)
    }
}
