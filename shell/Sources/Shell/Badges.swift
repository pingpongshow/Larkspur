import Foundation
import LarkspurSystem

/// Numbers and progress that Linux apps show on their icon, by the interface
/// that Unity introduced and most apps still use.
final class LauncherBadges {
    struct State: Equatable { var text = "", progress: Double?, isUrgent = false }
    var onChange: () -> Void = {}
    private struct Values { var count = 0, showsCount = false, progress = 0.0, showsProgress = false, isUrgent = false }
    private var known: [String: (sender: String, values: Values)] = [:]
    private var subscriptions: [Bus.Subscription] = []

    init(_ bus: Bus = .session) {
        subscriptions = [
            bus.subscribe(nil, nil, "com.canonical.Unity.LauncherEntry", "Update") { [weak self] in self?.received($0) },
            // An app that has ended has nothing more to say.
            bus.subscribe("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged") { [weak self] message in
                guard let self, message.arguments.count == 3, let name = message.arguments[0].string, message.arguments[2].string == "" else { return }
                let before = known.count
                known = known.filter { $0.value.sender != name }
                if known.count != before { onChange() }
            },
        ]
    }

    private func received(_ message: BusMessage) {
        guard message.arguments.count == 2, let address = message.arguments[0].string, let id = Self.id(address) else { return }
        let new = message.arguments[1].dictionary
        // Only what changed is sent.
        var values = known[id]?.values ?? Values()
        if let v = new["count"]?.int { values.count = v }
        if let v = new["count-visible"]?.bool { values.showsCount = v }
        if let v = new["progress"]?.number, v.isFinite { values.progress = v }
        if let v = new["progress-visible"]?.bool { values.showsProgress = v }
        if let v = new["urgent"]?.bool { values.isUrgent = v }
        known[id] = (message.sender, values)
        onChange()
    }

    /// From application://org.example.App.desktop.
    static func id(_ address: String) -> String? {
        let start = "application://"
        guard address.hasPrefix(start) else { return nil }
        var id = String(address.dropFirst(start.count))
        if id.hasSuffix(".desktop") { id.removeLast(".desktop".count) }
        return id.isEmpty ? nil : DesktopEntry.find(id)?.id ?? id
    }

    func state(of id: String) -> State {
        guard let values = known[id]?.values else { return State() }
        let text = !values.showsCount || values.count <= 0 ? "" : values.count > 9999 ? "9999+" : String(values.count)
        return State(text: text, progress: values.showsProgress ? values.progress : nil, isUrgent: values.isUrgent)
    }
}
