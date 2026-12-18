import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The Dock: which apps, windows and folders are on it, and what they do.
final class Dock: DockActions {
    private let server: WindowServer, store = DockSettings.store, badges = LauncherBadges()
    private var strip: ScreenStrip?
    private let view = DockView()
    private var screen = ""
    private var launches: [DockItem.Key: Launch] = [:]
    private var folders: [String: FolderContents] = [:]
    private var panel: StackPanel?
    private struct Launch { var pid: pid_t? = nil, at: Double, ended: Double? = nil }

    var settings: DockSettings { store.settings }

    init(_ server: WindowServer) {
        self.server = server
        view.actions = self
        store.onChange = { [unowned self] in settingsChanged() }
        badges.onChange = { [unowned self] in refresh() }
        Trash.shared.onChange = { [unowned self] in refresh() }
        server.onFocusDock = { [unowned self] in focus() }
        server.onToggleDockHiding = { [unowned self] in store.change { $0.hides.toggle() } }
        server.onSwitcherOpen = { [unowned self] in if view.hasChosen { leave() } }
        server.onMoveDock = { [unowned self] name in show(on: name) }
        updateScreens()
    }

    // MARK: Its place

    private var told: (edge: DockSettings.Edge, depth: Double)?

    func updateScreens() {
        let screens = Application.shared.screens
        if let strip, screens.contains(where: { $0 === strip.screen }) { return }
        strip?.close()
        strip = nil
        show(on: screen)
    }

    /// The surface is made anew for another screen or edge.
    private func show(on name: String) {
        let screens = Application.shared.screens
        guard let target = screens.first(where: { $0.name == name && !name.isEmpty }) ?? screens.first else { return }
        screen = target.name.isEmpty ? name : target.name
        let old = strip
        let depth = DockView.depth(settings)
        view.apply(settings)
        refresh()
        view.removeFromSuperview()
        guard let new = ScreenStrip("Dock", on: target, edge: settings.edge.screen, depth: depth, content: view) else { return }
        (strip, view.strip, told) = (new, new, (settings.edge, depth))
        new.willCommit = { [unowned self] in view.placeWindows() }
        new.onKeyDown = { [unowned self] in view.use($0) }
        new.onKeyChange = { [unowned self] hasKeys in if !hasKeys, view.hasChosen { leave() } }
        for item in view.items { item.minimized?.forgetPlace() }
        geometryChanged()
        new.show()
        old?.close()
    }

    /// The keyboard on the screen takes the bottom edge: a Dock there hides meanwhile,
    /// and comes out at the edge as when it hides by itself.
    var givesWayToKeyboard = false {
        didSet { if givesWayToKeyboard != oldValue { geometryChanged() } }
    }
    private var hides: Bool { settings.hides || givesWayToKeyboard && settings.edge.screen == .bottom }

    func geometryChanged() {
        guard let strip else { return }
        let m = view.metrics
        server.setDock(strip, thickness: m.margin + m.thickness, hides: hides)
        strip.setReserved(hides ? 0 : m.reserved)
        strip.setNeedsCommit()
    }

    private func settingsChanged() {
        let depth = DockView.depth(settings)
        if let told, told.edge != settings.edge { show(on: screen); return }
        view.apply(settings)
        if let told, told.depth != depth {
            self.told = (settings.edge, depth)
            strip?.setDepth(depth)
        }
        geometryChanged()
        refresh()
    }

    func resize(to size: Double) {
        let new = max(DockSettings.sizes.lowerBound, min(DockSettings.sizes.upperBound, size.rounded()))
        store.change { $0.size = new }
    }

    // MARK: Contents

    /// One app may be known by several names, such as its window's.
    private func id(of app: RunningApp) -> String {
        if let entry = DesktopEntry.find(app.id) { return entry.id }
        return app.id.isEmpty ? "pid:\(app.pid)" : app.id
    }

    func refresh() {
        guard !view.isDragging else { return }
        let settings = settings
        var running: [String: [RunningApp]] = [:], order: [String] = []
        for app in server.apps where !app.isShell {
            let id = id(of: app)
            if running[id] == nil { order.append(id) }
            running[id, default: []].append(app)
        }
        // An app that was removed from the computer has no icon, unless it runs.
        let kept = settings.apps.filter { DesktopEntry.find($0) != nil || running[$0] != nil }
        let starting = launches.keys.compactMap { key -> String? in if case .app(let id) = key, !kept.contains(id), running[id] == nil { id } else { nil } }
        let apps = kept + order.filter { !kept.contains($0) } + starting.sorted()
        let windows = server.windows.filter { $0.isMinimized && $0.app != nil }
        let stacks = settings.stacks.filter { FileManager.default.fileExists(atPath: $0.path) }
        let keys = apps.map(DockItem.Key.app) + [.divider] + windows.map { .window(ObjectIdentifier($0)) } + stacks.map { .stack($0.path) } + [.trash]
        for path in folders.keys where !stacks.contains(where: { $0.path == path }) { folders[path] = nil }

        view.show(keys) { item, _ in
            switch item.key {
            case .app(let id):
                item.entry = DesktopEntry.find(id)
                item.running = running[id] ?? []
                item.isKept = kept.contains(id)
                let name = item.entry?.name ?? item.running.first?.name ?? id
                item.title = name
                item.subject = .app(id: id, icon: item.entry?.icon ?? id, name: name)
                let told = badges.state(of: id)
                item.badge = item.running.lazy.map(\.badge).first { !$0.isEmpty } ?? (item.running.isEmpty ? "" : told.text)
                item.progress = item.running.isEmpty ? nil : told.progress
                item.liveIcon = item.running.lazy.compactMap(\.liveIcon).first
                updateBounce(item, wantsAttention: told.isUrgent)
            case .window(let id):
                guard let window = windows.first(where: { ObjectIdentifier($0) == id }), let app = window.app else { return }
                item.minimized = window
                let entry = DesktopEntry.find(app.id)
                item.title = window.title.isEmpty ? app.name : window.title
                item.subject = .app(id: self.id(of: app), icon: entry?.icon ?? app.id, name: app.name)
            case .stack(let path):
                guard let stack = stacks.first(where: { $0.path == path }) else { return }
                item.stack = stack
                item.title = FileManager.default.displayName(atPath: path)
                let folder = folders[path] ?? {
                    let new = FolderContents(path) { [unowned self] in refresh() }
                    folders[path] = new
                    return new
                }()
                let files = stack.display == .stack ? folder.sorted(by: stack.order).prefix(3).map(\.subject) : []
                item.subject = files.first ?? .file(path: path, isFolder: true, changed: 0)
                item.pile = Array(files.dropFirst())
            case .trash:
                item.title = tr("Trash")
                item.subject = .trash(isFull: Trash.shared.isFull)
            case .divider, .gap: break
            }
        }
    }

    /// An app bounces while it starts, and when it wants something.
    private func updateBounce(_ item: DockItem, wantsAttention: Bool) {
        let key = item.key
        if launches[key] != nil, item.running.contains(where: { $0.windows > 0 || $0.kind == .native }) { launches[key] = nil }
        let asks = item.running.contains(where: \.wantsAttention) || wantsAttention && !item.running.contains { $0 === self.server.front }
        guard launches[key] != nil && settings.bounces || asks else { return }
        let end = EventLoop.now + 12
        item.keepsBouncing = { [weak self, weak item] in
            guard let self, let item else { return false }
            if let launch = launches[key] {
                let now = EventLoop.now
                // The first process of some apps passes the request on and ends.
                if now - launch.at < 20, launch.ended.map({ now - $0 < 3 }) ?? true { return settings.bounces }
                launches[key] = nil
                if item.running.isEmpty, !item.isKept { Application.shared.loop.schedule(after: 0) { [weak self] in self?.refresh() } }
            }
            return EventLoop.now < end && (item.running.contains(where: \.wantsAttention) || badges.state(of: self.name(key)).isUrgent)
        }
        item.startBouncing()
    }
    private func name(_ key: DockItem.Key) -> String { if case .app(let id) = key { id } else { "" } }

    // MARK: Using it

    func press(_ item: DockItem, _ modifiers: Modifiers) {
        switch item.key {
        case .app:
            let others = modifiers.contains(.option) ? server.front : nil
            if let app = item.running.first {
                app.perform(.activate)
                if modifiers.isSuperset(of: [.option, .command]) { app.perform(.hideOthers) }
                else if let others, !item.running.contains(where: { $0 === others }) { others.perform(.hide) }
            } else if let entry = item.entry { launch(entry) }
        case .window: item.minimized?.activate()
        case .stack: if let stack = item.stack { open(stack, from: item) }
        case .trash: FilesApp.openTrash()
        case .divider, .gap: break
        }
    }

    private func launch(_ entry: DesktopEntry, action: DesktopEntry.Action? = nil, files: [String] = []) {
        let key = DockItem.Key.app(entry.id), isRunning = server.apps.contains { id(of: $0) == entry.id }
        if !isRunning { launches[key] = Launch(at: EventLoop.now) }
        Launcher.open(entry, action: action, files: files) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let pid): launches[key]?.pid = pid
            case .failure(let failure):
                launches[key] = nil
                refresh()
                Alert(tr("“\(entry.name)” can’t be opened."), message: failure.message, style: .warning).show()
            }
        } ended: { [weak self] in self?.launches[key]?.ended = EventLoop.now }
        refresh()
    }

    private func open(_ stack: DockSettings.Stack, from item: DockItem) {
        guard let folder = folders[stack.path], panel == nil else { return }
        let files = folder.sorted(by: stack.order)
        var style = stack.style
        if style == .automatic { style = files.count <= 9 && settings.edge == .bottom ? .fan : .grid }
        // A fan only has room above.
        if style == .fan, settings.edge != .bottom || files.isEmpty { style = .grid }
        if style == .list {
            let menu = FolderMenu.menu(stack.path, order: stack.order)
            return view.hold(open: item) { close in menu.open(off: view.off(item), of: view, edge: settings.edge.screen, onClose: close) }
        }
        view.hold(open: item) { close in
            panel = StackPanel(stack, files, style: style, off: view.off(item), of: view, edge: settings.edge.screen, screen: strip?.currentSize ?? Size(800, 600)) { [weak self] in
                self?.panel = nil
                close()
            }
        }
    }

    /// What is on the icon of an app.
    func badge(of app: RunningApp) -> String { app.badge.isEmpty ? badges.state(of: id(of: app)).text : app.badge }

    func focus() {
        if view.hasChosen { return leave() }
        strip?.setTakesKeyboard(true)
        view.chooseFirst()
    }
    func leave() {
        view.choose(nil)
        strip?.setTakesKeyboard(false)
    }

    // MARK: Changing it

    /// Those that are not on show now, such as an app on a disk that is not
    /// there, keep their place after the one before them.
    private static func merge(_ old: [String], _ shown: [String]) -> [String] {
        var out = shown
        for (i, name) in old.enumerated() where !out.contains(name) {
            let before = old[..<i].last { out.contains($0) }
            out.insert(name, at: before.flatMap(out.firstIndex).map { $0 + 1 } ?? 0)
        }
        return out
    }

    func orderChanged(_ keys: [DockItem.Key], keeping: DockItem.Key?) {
        let apps = keys.compactMap { if case .app(let id) = $0 { id } else { nil } }
        let stacks = keys.compactMap { if case .stack(let path) = $0 { path } else { nil } }
        store.change { settings in
            // Those that just run do not become part of it, except for the one
            // that was dragged among the others.
            var kept = apps.filter(settings.apps.contains)
            if case .app(let id) = keeping, !kept.contains(id), DesktopEntry.find(id) != nil, let at = apps.firstIndex(of: id),
               apps[(at + 1)...].contains(where: settings.apps.contains) {
                kept.insert(id, at: apps[..<at].filter(settings.apps.contains).count)
            }
            settings.apps = Self.merge(settings.apps, kept)
            let order = Self.merge(settings.stacks.map(\.path), stacks)
            settings.stacks.sort { order.firstIndex(of: $0.path)! < order.firstIndex(of: $1.path)! }
        }
        refresh()
    }

    func remove(_ key: DockItem.Key) {
        Sound.remove.play()
        store.change { settings in
            switch key {
            case .app(let id): settings.apps.removeAll { $0 == id }
            case .stack(let path): settings.stacks.removeAll { $0.path == path }
            default: break
            }
        }
        refresh()
    }

    private func keep(_ item: DockItem) {
        guard case .app(let id) = item.key else { return }
        store.change { if !$0.apps.contains(id) { $0.apps.append(id) } }
    }

    func drop(on item: DockItem) -> Drop.Operation {
        switch item.key {
        case .trash: .move
        case .app: item.entry.map { entry in ["%f", "%F", "%u", "%U"].contains { entry.command.contains($0) } } == true ? .copy : .none
        case .stack: .move
        default: .none
        }
    }

    func dropped(_ files: [String], on item: DockItem) {
        switch item.key {
        case .trash:
            if let open = files.first(where: { AppBundle.isBundle($0) && AppBundle.isRunning($0) }) {
                Alert(tr("“\(AppBundle(open)?.name ?? (open as NSString).lastPathComponent)” can’t be moved to the Trash because it is open."), message: tr("Quit the app first, then try again."), style: .warning).show()
                return
            }
            Trash.shared.put(files) { failed in
                if failed.count < files.count { Sound.moveToTrash.play() }
                guard let first = failed.first else { return }
                Alert(tr("Some items could not be moved to the Trash."), message: tr("“\(URL(fileURLWithPath: first).lastPathComponent)” may belong to another user, be part of the system, or be on a disk without a Trash."), style: .warning).show()
            }
        case .app: if let entry = item.entry { launch(entry, files: files) }
        case .stack(let path):
            Application.shared.loop.inBackground({ FolderContents.move(files, to: path) }) { failed in
                guard let first = failed.first else { return }
                Alert(tr("Some items could not be moved."), message: tr("“\(URL(fileURLWithPath: first).lastPathComponent)” could not be moved to “\(FileManager.default.displayName(atPath: path))”."), style: .warning).show()
            }
        default: break
        }
    }

    func dropped(_ files: [String], before index: Int, among kind: DockItem.Key) {
        let apps = files.compactMap { file -> String? in
            if let bundle = AppBundle(file) { return LaunchService.shared.keep(bundle) }
            guard file.hasSuffix(".desktop") else { return nil }
            // A link to one has another name.
            let id = String(URL(fileURLWithPath: file).resolvingSymlinksInPath().lastPathComponent.dropLast(".desktop".count))
            return DesktopEntry.find(id)?.id
        }
        var isFolder: ObjCBool = false
        let folders = files.filter { !AppBundle.isBundle($0) && FileManager.default.fileExists(atPath: $0, isDirectory: &isFolder) && isFolder.boolValue }
        store.change { settings in
            var at = min(index, settings.apps.count)
            if case .stack = kind { at = settings.apps.count }
            for app in apps {
                if let old = settings.apps.firstIndex(of: app) { settings.apps.remove(at: old); if old < at { at -= 1 } }
                settings.apps.insert(app, at: at)
                at += 1
            }
            at = min(index, settings.stacks.count)
            if case .app = kind { at = 0 }
            for folder in folders where !settings.stacks.contains(where: { $0.path == folder }) {
                settings.stacks.insert(.init(path: folder), at: at)
                at += 1
            }
        }
        refresh()
    }

    // MARK: Menus

    func menu(for item: DockItem) -> Menu {
        switch item.key {
        case .app: appMenu(item)
        case .window:
            Menu([MenuItem(tr("Open")) { item.minimized?.activate() }])
        case .stack: item.stack.map { stackMenu($0, item) } ?? Menu()
        case .trash:
            Menu([MenuItem(tr("Open")) { [unowned self] in press(item, []) }, .separator,
                  MenuItem(tr("Empty Trash"), isEnabled: Trash.shared.isFull) { Trash.shared.empty() }])
        case .divider: dockMenu()
        case .gap: Menu()
        }
    }

    private func appMenu(_ item: DockItem) -> Menu {
        var out: [MenuItem] = []
        func section(_ items: [MenuItem]) {
            guard !items.isEmpty else { return }
            if !out.isEmpty { out.append(.separator) }
            out += items
        }
        let app = item.running.first
        section(server.windows.filter { window in item.running.contains { $0 === window.app } }.map { window in
            let new = MenuItem(window.title.isEmpty ? item.title : window.title, state: window.isMain && !window.isMinimized ? .on : .off) { window.activate() }
            if window.isMinimized { new.state = .mixed }
            return new
        })
        if let app, app.kind == .native {
            section(app.menu.makeItems(fromDock: true, choose: { app.choose($0) }, command: { command in app.perform(.init(command)) }))
        } else if let entry = item.entry {
            section(entry.actions.map { action in MenuItem(action.name) { [unowned self] in launch(entry, action: action) } })
        }
        if case .app(let id) = item.key {
            let keeps = item.isKept ? MenuItem(tr("Remove from Dock")) { [unowned self] in remove(item.key) }
                : MenuItem(tr("Keep in Dock"), isEnabled: DesktopEntry.find(id) != nil) { [unowned self] in keep(item) }
            let file = item.entry.map { $0.bundle.isEmpty ? $0.path : $0.bundle } ?? ""
            let opens = LoginItems.contains(id)
            let login = MenuItem(tr("Open at Login"), isEnabled: item.entry != nil, state: opens ? .on : .off) { if opens { LoginItems.remove(id) } else if let entry = item.entry { LoginItems.add(entry) } }
            section([MenuItem(tr("Options"), submenu: Menu([keeps, login, MenuItem(tr("Show in Home"), isEnabled: !file.isEmpty) { FilesApp.show([file]) }]))])
        }
        guard let app else {
            section([MenuItem(tr("Open"), isEnabled: item.entry != nil) { [unowned self] in press(item, []) }])
            return Menu(out)
        }
        if item.running.contains(where: \.isBusy) { section([MenuItem(tr("App Not Responding"), isEnabled: false) {}]) }
        let all = item.running, isHidden = all.allSatisfy(\.isHidden)
        var last = [MenuItem(isHidden ? tr("Show") : tr("Hide")) { isHidden ? app.perform(.activate) : all.forEach { $0.perform(.hide) } }]
        if all.contains(where: \.isBusy) { last.append(MenuItem(tr("Force Quit")) { all.forEach { $0.perform(.forceQuit) } }) }
        else if !app.alwaysRuns { last.append(MenuItem(tr("Quit")) { all.forEach { $0.perform(.quit) } }) }
        section(last)
        return Menu(out)
    }

    private func stackMenu(_ stack: DockSettings.Stack, _ item: DockItem) -> Menu {
        func choices<T: Equatable>(_ list: [(String, T)], _ key: WritableKeyPath<DockSettings.Stack, T>) -> [MenuItem] {
            list.map { name, value in
                MenuItem(name, state: stack[keyPath: key] == value ? .on : .off) { [unowned self] in
                    store.change { if let i = $0.stacks.firstIndex(where: { $0.path == stack.path }) { $0.stacks[i][keyPath: key] = value } }
                }
            }
        }
        return Menu([.heading(tr("Sort by"))] + choices([(tr("Name"), .name), (tr("Date Added"), .added), (tr("Date Modified"), .modified), (tr("Kind"), .kind)], \.order)
            + [.heading(tr("Display as"))] + choices([(tr("Folder"), .folder), (tr("Stack"), .stack)], \.display)
            + [.heading(tr("View content as"))] + choices([(tr("Fan"), .fan), (tr("Grid"), .grid), (tr("List"), .list), (tr("Automatic"), .automatic)], \.style)
            + [.separator, MenuItem(tr("Options"), submenu: Menu([MenuItem(tr("Remove from Dock")) { [unowned self] in remove(item.key) }])),
               .separator, MenuItem(tr("Open “\(item.title)”")) { Launcher.openFiles([stack.path]) }])
    }

    private func dockMenu() -> Menu {
        let now = settings
        func place(_ name: String, _ edge: DockSettings.Edge) -> MenuItem {
            MenuItem(name, state: now.edge == edge ? .on : .off) { [unowned self] in store.change { $0.edge = edge } }
        }
        return Menu([
            MenuItem(now.hides ? tr("Turn Hiding Off") : tr("Turn Hiding On"), shortcut: Shortcut("d", [.option, .command])) { [unowned self] in store.change { $0.hides.toggle() } },
            MenuItem(now.magnifies ? tr("Turn Magnification Off") : tr("Turn Magnification On")) { [unowned self] in store.change { $0.magnifies.toggle() } },
            MenuItem(tr("Position on Screen"), submenu: Menu([place(tr("Left"), .left), place(tr("Bottom"), .bottom), place(tr("Right"), .right)])),
            .separator,
            MenuItem(tr("Dock Settings…")) { [unowned self] in showSettings() },
        ])
    }

    func showSettings() {
        SettingsApp.open(.dock)
    }
}
