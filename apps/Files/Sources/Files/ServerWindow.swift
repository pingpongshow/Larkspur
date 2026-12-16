import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

struct FilesServers: Codable, Equatable {
    var recent: [String] = [], favorites: [String] = []
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        recent = (try? c.decode([String].self, forKey: .recent)) ?? []
        favorites = (try? c.decode([String].self, forKey: .favorites)) ?? []
    }
    static let store = SettingsStore("servers", initial: FilesServers())
}

/// Asks which server to connect to.
final class ServerWindow {
    private static var current: ServerWindow?
    static func show(_ connected: @escaping (String) -> Void) {
        if let current { return current.window.activate() }
        current = ServerWindow(connected)
    }

    private let window: Window, connected: (String) -> Void
    private let field: TextField, list: TableView, spinner = Spinner()
    private let connect = Button(tr("Connect"), style: .prominent) {}, browse = Button(tr("Browse")) {}
    private var stop: (() -> Void)?, add: ButtonGroup.Item!, remove: ButtonGroup.Item!
    private var servers: FilesServers { FilesServers.store.settings }

    private init(_ connected: @escaping (String) -> Void) {
        self.connected = connected
        let now = FilesServers.store.settings
        field = TextField(now.recent.first ?? "smb://", placeholder: tr("smb://server/folder"))
        list = TableView(list: now.favorites.count, style: .plain) { row in let all = FilesServers.store.settings.favorites; return all.indices.contains(row) ? all[row] : "" }
        let size = Size(490, 206)
        window = Window(title: tr("Connect to Server"), size: size, minimumSize: size)
        field.accessibilityLabel = tr("Server Address")
        list.accessibilityLabel = tr("Favorite Servers")
        spinner.isHidden = true
        add = .init(.plus, tr("Add to Favorites")) { [unowned self] in addFavorite() }
        remove = .init(.minus, tr("Remove from Favorites")) { [unowned self] in removeFavorite() }
        let more = ButtonGroup.Item(.moreCircle, tr("More")) { [unowned self] in moreMenu() }
        field.accessory = FieldMenuButton(tr("Recent Servers")) { [unowned self] in recentMenu() }
        let buttons = Stack(.horizontal, spacing: 12, [ButtonGroup([add, remove, more]), HelpButton { [unowned self] in help() }, spinner, Spacer(), browse, connect])
        let box = Boxed(list, height: 72)
        let stack = Stack(.vertical, spacing: 8, insets: Insets(top: 18, left: 20, bottom: 16, right: 20), alignment: .fill,
                          [field, Label(tr("Favorite Servers:"), font: Font(size: 12)), box, buttons]).stretching(box)
        window.content.addSubview(Filling(stack))

        field.onChange = { [unowned self] _ in update() }
        field.onCancel = { [unowned self] in window.close(); return true }
        list.onSelect = { [unowned self] rows in
            if let row = rows.first, servers.favorites.indices.contains(row) { field.text = servers.favorites[row] }
            update()
        }
        list.onOpen = { [unowned self] row in field.text = servers.favorites[row]; go() }
        list.rowMenu = { [unowned self] rows in rows.isEmpty ? nil : moreMenu() }
        connect.isDefault = true
        connect.action = { [unowned self] in go() }
        browse.action = { [unowned self] in NetworkBrowser.show(on: window) { [unowned self] address in field.text = address; update(); go() } }
        window.onClose = { [unowned self] in
            stop?()
            Self.current = nil
        }
        update()
        window.focus(field)
        field.selectAll()
    }

    private func update() {
        let address = Servers.normal(field.text), isBusy = stop != nil
        add.isEnabled = !address.isEmpty && !servers.favorites.contains(address)
        remove.isEnabled = !list.selectedRows.isEmpty
        connect.isEnabled = !address.isEmpty && !isBusy
        (browse.isEnabled, spinner.isHidden) = (!isBusy, !isBusy)
    }
    private func go() {
        let address = Servers.normal(field.text)
        guard !address.isEmpty, stop == nil else { return Sound.alert() }
        var isOver = false
        let way = Servers.connect(address, on: window) { [weak self] path in
            isOver = true
            guard let self else { return }
            stop = nil
            update()
            guard let path else { return }
            FilesServers.store.change { $0.recent = Array(([address] + $0.recent.filter { $0 != address }).prefix(10)) }
            window.close()
            connected(path)
        }
        if !isOver { stop = way }
        update()
    }

    // MARK: Favorites

    private func setFavorites(_ new: [String], selected: Int?) {
        FilesServers.store.change { $0.favorites = new }
        list.rowCount = new.count
        list.selectedRows = selected.map { [$0] } ?? []
        list.reload()
        if let selected { list.scrollToRow(selected) }
        update()
    }
    private func addFavorite() {
        let address = Servers.normal(field.text)
        guard !address.isEmpty, !servers.favorites.contains(address) else { return Sound.alert() }
        setFavorites(servers.favorites + [address], selected: servers.favorites.count)
    }
    private func removeFavorite() {
        guard let row = list.selectedRows.first else { return }
        var all = servers.favorites
        all.remove(at: row)
        setFavorites(all, selected: all.isEmpty ? nil : min(row, all.count - 1))
    }
    private func move(by step: Int) {
        guard let row = list.selectedRows.first, servers.favorites.indices.contains(row + step) else { return }
        var all = servers.favorites
        all.swapAt(row, row + step)
        setFavorites(all, selected: row + step)
    }
    private func moreMenu() -> Menu {
        let row = list.selectedRows.first, all = servers.favorites
        return Menu([
            MenuItem(tr("Connect"), isEnabled: row != nil && stop == nil) { [unowned self] in field.text = all[row!]; go() },
            MenuItem(tr("Copy Address"), isEnabled: row != nil) { Clipboard.shared.copy(all[row!]) },
            .separator,
            MenuItem(tr("Move Up"), isEnabled: (row ?? 0) > 0) { [unowned self] in move(by: -1) },
            MenuItem(tr("Move Down"), isEnabled: row.map { $0 < all.count - 1 } ?? false) { [unowned self] in move(by: 1) },
            MenuItem(tr("Remove from Favorites"), isEnabled: row != nil) { [unowned self] in removeFavorite() },
        ])
    }
    private func recentMenu() -> Menu {
        let recent = servers.recent
        guard !recent.isEmpty else { return Menu([MenuItem(tr("No Recent Servers"), isEnabled: false) {}]) }
        return Menu(recent.map { address in
            MenuItem(address) { [unowned self] in field.text = address; window.focus(field); field.selectAll(); update() }
        } + [.separator, MenuItem(tr("Clear Recent Servers")) { FilesServers.store.change { $0.recent = [] } }])
    }
    private func help() {
        Alert(tr("Connecting to a server"), message: tr("""
            Type the address of another computer and press Connect. If you leave out the folder, you can choose one of those it shares.

            smb://server/folder: Windows and most network drives
            sftp://server/folder: computers with remote login (SSH)
            davs://server/folder: folders on the web (WebDAV)
            nfs://server/folder: UNIX servers

            Browse shows the servers found in your network. With + you keep an address in the list.
            """)).show(on: window)
    }
}

/// A view in a thin frame, as lists in dialogs have.
final class Boxed: View {
    private let inner: View, height: Double
    init(_ inner: View, height: Double) { (self.inner, self.height) = (inner, height); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 300, height) }
    override func layout() { inner.frame = bounds.insetBy(1) }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBorder) }
}

/// The servers that tell of themselves in the network.
final class NetworkBrowser {
    struct Server: Equatable {
        var name: String, address: String
        var kind: String { address.hasPrefix("smb:") ? tr("File Sharing") : address.hasPrefix("sftp:") ? tr("Remote Login") : address.hasPrefix("dav") ? tr("Web Folder") : address.hasPrefix("nfs:") ? "NFS" : address.hasPrefix("afp:") ? "AFP" : "" }
    }
    /// Those that can be connected to, each once.
    static func servers(_ found: [[String: String]]) -> [Server] {
        var seen: Set<String> = []
        return found.compactMap { one in
            guard let address = one["standard::target-uri"], let url = URL(string: address), let host = url.host, !host.isEmpty, seen.insert(address).inserted else { return nil }
            return Server(name: one["standard::display-name"] ?? host, address: address)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func show(on parent: Window, _ choose: @escaping (String) -> Void) {
        let size = Size(400, 280), window = Window(title: tr("Servers in the Network"), size: size, minimumSize: size, kind: .sheet(on: parent))
        var servers: [Server] = [], timer: EventLoop.Timer?, isLooking = false, looks = 0
        let list = TableView([TableColumn(tr("Name"), isFlexible: true, symbol: { _ in .server }) { servers.indices.contains($0) ? servers[$0].name : "" },
                              TableColumn(tr("Kind"), width: 130) { servers.indices.contains($0) ? servers[$0].kind : "" }])
        list.accessibilityLabel = tr("Servers")
        list.emptyMessage = tr("Looking for servers…")
        let cancel = Button(tr("Cancel")) { [unowned window] in window.close() }, connect = Button(tr("Connect"), style: .prominent) {}
        (cancel.isCancel, connect.isDefault, connect.isEnabled) = (true, true, false)
        func take(_ row: Int) {
            guard servers.indices.contains(row) else { return }
            let address = servers[row].address
            window.close()
            choose(address)
        }
        connect.action = { [unowned list] in if let row = list.selectedRows.first { take(row) } }
        list.onOpen = take
        list.onSelect = { connect.isEnabled = !$0.isEmpty }
        let box = Boxed(list, height: 180)
        let stack = Stack(.vertical, spacing: 10, insets: Insets(18), alignment: .fill,
                          [Label(tr("Servers in the Network"), font: Font(size: 13, weight: 600)), box, Stack(.horizontal, spacing: 8, [Spacer(), cancel, connect])]).stretching(box)
        window.content.addSubview(Filling(stack))
        // They answer one after another, and come and go.
        func look() {
            guard !isLooking else { return }
            isLooking = true
            Application.shared.loop.inBackground({ Servers.list("network://", ["standard::display-name", "standard::target-uri"]) }) { [weak list] found in
                isLooking = false
                guard let list else { return }
                looks += 1
                let chosen = list.selectedRows.first.map { servers[$0] }, new = Self.servers(found ?? [])
                if looks > 2 { list.emptyMessage = tr("No servers found. You can still type an address.") }
                guard new != servers else { return }
                servers = new
                list.refresh(count: new.count, selected: IndexSet(new.indices.filter { new[$0] == chosen }))
                list.reload()
                connect.isEnabled = !list.selectedRows.isEmpty
            }
        }
        timer = Application.shared.loop.schedule(after: 0, every: 2) { look() }
        window.onClose = { timer?.cancel(); timer = nil }
        list.focus()
    }
}

extension Symbol {
    static let moreCircle = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M6.8 10 H6.9 M10 10 H10.1 M13.1 10 H13.2")
}
