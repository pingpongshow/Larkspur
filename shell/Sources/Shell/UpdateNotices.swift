import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

/// Says once about every new version of the system that it is there, or why it is not.
final class UpdateNotices {
    private static let file = ProcessInfo.processInfo.environment["LARKSPUR_UPDATE_STATE"] ?? "/var/lib/larkspur/update.json"
    /// As larkspur-update writes it. What else is in there is for Settings.
    private struct State: Codable { var kind = "", version = "", returned = "" }
    struct Told: Codable, Equatable {
        var available = "", ready = "", returned = ""
        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            available = (try? c.decode(String.self, forKey: .available)) ?? ""
            ready = (try? c.decode(String.self, forKey: .ready)) ?? ""
            returned = (try? c.decode(String.self, forKey: .returned)) ?? ""
        }
    }
    private let told = SettingsStore("update-notices", initial: Told())
    private var watch: FolderWatch?, last: Notice?

    func start() {
        watch = FolderWatch((Self.file as NSString).deletingLastPathComponent) { [unowned self] in look() }
        // After the desktop has settled.
        Application.shared.loop.schedule(after: 5) { [unowned self] in look() }
    }
    private func look() {
        guard let d = FileManager.default.contents(atPath: Self.file), let s = try? JSONDecoder().decode(State.self, from: d) else { return }
        // What it says of a version is only shown, but it should fit there.
        let version = String(s.version.prefix(40)), returned = String(s.returned.prefix(40))
        if !returned.isEmpty, told.settings.returned != returned {
            told.change { $0.returned = returned }
            tell(tr("The update didn’t work"), tr("Larkspur \(returned) did not start, so the version before came back. Your files are as they were."))
        } else if s.kind == "ready", told.settings.ready != version {
            told.change { $0.ready = version }
            tell(tr("Larkspur \(version) is installed"), tr("It is used after the next restart."))
        } else if s.kind == "available", told.settings.available != version {
            told.change { $0.available = version }
            tell(tr("An update is available"), tr("Larkspur \(version) can be installed while you go on working."))
        }
    }
    private func tell(_ title: String, _ body: String) {
        if let last { Notifications.shared.dismiss(last) }
        last = Notifications.shared.post(title, body, app: SettingsApp.id, name: tr("Software Update"), onPress: { SettingsApp.open(.update) })
    }
}
