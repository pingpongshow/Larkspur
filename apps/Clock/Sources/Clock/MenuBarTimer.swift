import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// While a timer runs, the time left stands in the menu bar, as on the Mac. A click opens the timers.
/// It is a status item, as all Linux apps offer them, with Ayatana's label for the words.
final class MenuBarTimer {
    static let shared = MenuBarTimer()
    private static let interface = "org.kde.StatusNotifierItem", path = "/StatusNotifierItem"
    private static let watcher = ("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher")
    private let name = "org.kde.StatusNotifierItem-\(ProcessInfo.processInfo.processIdentifier)-1"
    private var isServed = false, shownLabel = "", shownStatus = "Passive"
    private var ticking: EventLoop.Timer?, watching: Bus.Subscription?

    /// A timer's shape in one colour, which the menu bar paints in that of its text.
    private lazy var icon: String = {
        let folder = (ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? NSTemporaryDirectory()) + "/larkspur-clock"
        let file = folder + "/timer-symbolic.svg"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16"><g fill="none" stroke="#000" stroke-width="1.5" stroke-linecap="round">\
        <circle cx="8" cy="9" r="5.75"/><path d="M8 9 L10.5 6.5 M6.5 1.5 H9.5 M8 1.5 V3.25"/></g></svg>
        """
        try? svg.write(toFile: file, atomically: true, encoding: .utf8)
        return file
    }()

    /// The one that ends first, of those that run.
    private var next: Countdown? { ClockSettings.now.timers.filter(\.isRunning).min { $0.ends! < $1.ends! } }
    private var label: String { next.map { Span.text($0.rest(Date())) } ?? "" }

    /// Looks again: whether one runs, and what it says.
    func update() {
        let runs = next != nil
        if runs, !isServed { serve() }
        guard isServed else { return }
        let status = runs ? "Active" : "Passive"
        if status != shownStatus { shownStatus = status; Bus.session.emit(Self.path, Self.interface, "NewStatus", [.string(status)]) }
        tick()
        if runs, ticking == nil {
            ticking = Application.shared.loop.schedule(after: 1.0 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1) + 0.02, every: 1) { [weak self] in self?.tick() }
        } else if !runs { ticking?.cancel(); ticking = nil }
    }
    private func tick() {
        let new = label
        guard new != shownLabel else { return }
        shownLabel = new
        Bus.session.emit(Self.path, Self.interface, "XAyatanaNewLabel", [.string(new), .string("")])
    }
    private func serve() {
        isServed = true
        Bus.session.serve(name, Self.path) { [weak self] in self?.handle($0) }
        register()
        // When the menu bar starts again, it asks for them anew.
        watching = Bus.session.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [weak self] m in
            if m.arguments.first?.string == Self.watcher.0, m.arguments.last?.string?.isEmpty == false { self?.register() }
        }
    }
    private func register() {
        Bus.session.call(Self.watcher.0, Self.watcher.1, Self.watcher.0, "RegisterStatusNotifierItem", [.string(name)]) { _ in }
    }
    private func property(_ key: String) -> BusValue? {
        switch key {
        case "Category": .string("ApplicationStatus")
        case "Id": .string("larkspur-clock-timer")
        case "Title": .string(next.map { $0.label.isEmpty ? tr("Timer") : $0.label } ?? tr("Timer"))
        case "Status": .string(shownStatus)
        case "WindowId": .int32(0)
        case "IconName": .string(icon)
        case "IconThemePath", "OverlayIconName", "AttentionIconName", "AttentionMovieName": .string("")
        case "IconPixmap", "OverlayIconPixmap", "AttentionIconPixmap": .array("(iiay)", [])
        case "ToolTip": .structure([.string(""), .array("(iiay)", []), .string(tr("Timer")), .string(label)])
        case "ItemIsMenu": .bool(false)
        case "Menu": .path("/NO_DBUSMENU")
        case "XAyatanaLabel": .string(label)
        case "XAyatanaLabelGuide": .string("00:00:00")
        default: nil
        }
    }
    private static let keys = ["Category", "Id", "Title", "Status", "WindowId", "IconName", "IconThemePath", "OverlayIconName", "AttentionIconName", "AttentionMovieName",
                               "IconPixmap", "OverlayIconPixmap", "AttentionIconPixmap", "ToolTip", "ItemIsMenu", "Menu", "XAyatanaLabel", "XAyatanaLabelGuide"]
    private func handle(_ m: BusMessage) -> [BusValue]? {
        switch (m.interface, m.member) {
        case ("org.freedesktop.DBus.Properties", "Get"): return m.arguments.last?.string.flatMap(property).map { [.variant($0)] }
        case ("org.freedesktop.DBus.Properties", "GetAll"): return [.array("{sv}", Self.keys.compactMap { k in property(k).map { .entry(.string(k), .variant($0)) } })]
        case (_, "Activate"), (_, "SecondaryActivate"):
            Application.shared.loop.schedule(after: 0) { ClockWindow.show(.timers, token: self.token); self.token = nil }
            return []
        case (_, "ProvideXdgActivationToken"):
            token = m.arguments.first?.string
            return []
        case (_, "ContextMenu"), (_, "Scroll"): return []
        default: return nil
        }
    }
    private var token: String?
}
