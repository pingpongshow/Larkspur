import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The apps that were in use lately, the last one first.
struct RecentApps: Codable, Equatable {
    var apps: [String] = []
    static let store = SettingsStore("recent-apps", initial: RecentApps())

    mutating func note(_ id: String) {
        apps.removeAll { $0 == id }
        apps = [id] + apps.prefix(19)
    }
    static func note(_ app: RunningApp?) {
        // Only what can be opened again.
        guard let app, !app.isShell, store.settings.apps.first != app.id, DesktopEntry.find(app.id) != nil else { return }
        store.change { $0.note(app.id) }
    }
}

/// What was used lately, to open it again.
enum RecentItems {
    private static let most = 10

    static func menu(_ server: WindowServer) -> Menu {
        let menu = Menu()
        menu.willOpen = { $0.items = items(server) }
        return menu
    }
    private static func items(_ server: WindowServer) -> [MenuItem] {
        func item(_ title: String, _ subject: Icons.Subject, _ action: @escaping () -> Void) -> MenuItem {
            let item = MenuItem(title, action: action)
            item.image = Icons.shared.image(subject, pixels: 64) { [weak item] in item?.image = $0 }
            return item
        }
        let apps = RecentApps.store.settings.apps.compactMap(DesktopEntry.find).prefix(most).map { entry in
            item(entry.name, .app(id: entry.id, icon: entry.icon, name: entry.name)) {
                if let running = server.apps.first(where: { $0.id == entry.id }) { return running.perform(.activate) }
                Launcher.open(entry) { if case .failure(let failure) = $0 { Alert(tr("“\(entry.name)” can’t be opened."), message: failure.message, style: .warning).show() } }
            }
        }
        let files = Recents.read().prefix(most).map { file in item(file.name, file.subject) { Launcher.openFiles([file.path]) } }
        guard !apps.isEmpty || !files.isEmpty else { return [MenuItem(tr("No Recent Items"), isEnabled: false) {}] }
        return (apps.isEmpty ? [] : [.heading(tr("Apps"))] + apps + [.separator]) + (files.isEmpty ? [] : [.heading(tr("Documents"))] + files + [.separator])
            + [MenuItem(tr("Clear Menu")) { RecentApps.store.change { $0.apps = [] }; Recents.clear() }]
    }
}
