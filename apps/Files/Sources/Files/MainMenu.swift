import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The menus of the app, and those of the files themselves.
enum MainMenu {
    private static var browser: Browser? { Browser.front }
    /// The window, or the desktop if that is in use.
    private static var pane: FilesPane? { Desktop.inUse ?? browser }
    private static var files: [FileEntry] { pane?.selection ?? [] }

    /// An item that is brought up to date each time its menu opens.
    private struct Live {
        let item: MenuItem
        let update: (MenuItem) -> Void
    }
    private static func live(_ title: String, _ shortcut: Shortcut? = nil, if enabled: @escaping () -> Bool = { true }, state: @escaping () -> MenuItem.State = { .off },
                             title now: (() -> String)? = nil, _ action: @escaping () -> Void) -> Live {
        Live(item: MenuItem(title, shortcut: shortcut, action: action)) {
            $0.isEnabled = enabled()
            $0.state = state()
            if let now { $0.title = now() }
        }
    }
    private static func live(_ item: MenuItem) -> Live { Live(item: item) { $0.isEnabled = !files.isEmpty } }
    private static let separator = Live(item: .separator) { _ in }
    private static func submenu(_ title: String, if enabled: @escaping () -> Bool = { true }, _ items: @escaping () -> [MenuItem]) -> Live {
        let menu = Menu()
        menu.willOpen = { $0.items = enabled() ? items() : [] }
        return Live(item: MenuItem(title, submenu: menu)) { $0.isEnabled = enabled() }
    }
    private static func menu(_ make: ([MenuItem]) -> MenuItem, _ items: [Live]) -> MenuItem {
        let out = make(items.map(\.item))
        out.submenu!.willOpen = { _ in for live in items { live.update(live.item) } }
        return out
    }
    private static let cmd: Modifiers = .command, shift: Modifiers = [.command, .shift], option: Modifiers = [.command, .option]

    static func make() -> Menu {
        func has() -> Bool { !files.isEmpty }
        func one() -> Bool { files.count == 1 }
        func layout(_ title: String, _ key: Character, _ layout: FilesSettings.Layout) -> Live {
            live(title, Shortcut(key), if: { browser != nil }, state: { FilesSettings.now.layout == layout ? .on : .off }) { FilesSettings.change { $0.layout = layout } }
        }
        func go(_ title: String, _ shortcut: Shortcut?, _ place: Place) -> Live {
            live(title, shortcut) { if let browser { browser.go(to: place) } else { Browser.open(place) } }
        }
        func standard(_ folder: UserFolder, _ title: String, _ shortcut: Shortcut) -> [Live] {
            folder.path.map { [go(title, shortcut, .folder($0))] } ?? []
        }
        let file = menu(MenuItem.file, [
            live("New Window", Shortcut("n")) { Browser.open(browser?.place ?? .folder(Place.home)) },
            live("New Folder", Shortcut("n", shift), if: { pane?.canChangeFolder ?? false }) { pane?.newFolder() },
            live("New Folder with Selection", Shortcut("n", [.command, .control]), if: { has() && pane?.canChangeFolder == true }) { pane?.newFolder(with: files.map(\.path)) },
            separator,
            live("Open", Shortcut("o"), if: has) { pane?.open(files) },
            submenu("Open With", if: { files.contains(where: \.hasSize) }) { openWith(files, in: pane) },
            live("Quick Look", Shortcut("y"), if: has) { pane?.quickLook() },
            separator,
            live("Get Info", Shortcut("i"), if: { has() || pane?.folder != nil }) { InfoWindow.show(has() ? files.map(\.path) : [pane?.folder].compactMap { $0 }) },
            live("Show in Enclosing Folder", Shortcut("r"), if: { has() && pane?.folder == nil && pane?.place != .trash }) { pane?.show(files.map(\.path)) },
            live("Rename", if: { one() && !files[0].isInstalled }) { pane?.activeView?.focus(); pane?.activeView?.beginRenaming() },
            live("Duplicate", Shortcut("d"), if: has) { Operations.shared.duplicate(files.map(\.path), on: pane?.dialogWindow) },
            live("Compress", if: { has() && ArchiveWork.program != nil }, title: { compressTitle(files) }) { Operations.shared.compress(files.map(\.path), on: pane?.dialogWindow) },
            live("Compress with Password…", if: { has() && ArchiveWork.program != nil }) { Operations.shared.compressWithPassword(files.map(\.path), on: pane?.dialogWindow) },
            live("Make Link", Shortcut("l"), if: has) { Operations.shared.makeLinks(files.map(\.path), on: pane?.dialogWindow) },
            separator,
            live(tagDots({ files }, { pane })),
            submenu("Tags", if: has) { tagItems(files, in: pane) },
            live("Show Original", Shortcut("r"), if: { one() && files[0].isLink && !files[0].isBroken }) { pane?.show([original(files[0])]) },
            live("Add to Sidebar", Shortcut("t", [.command, .control]), if: { has() && files.allSatisfy(\.isFolder) }) { addToSidebar(files) },
            live("Print…", Shortcut("p"), if: { one() && canPrint(files[0]) }) { printFile(files[0]) },
            separator,
            live("Move to Trash", Shortcut(.deleteBackward, cmd), if: has, title: { pane?.place == .trash ? "Delete Immediately…" : "Move to Trash" }) { pane?.moveToTrash() },
            live("Put Back", if: { has() && pane?.place == .trash }) { Operations.shared.putBack(files.map(\.path), on: pane?.dialogWindow) },
            live("Delete Immediately…", Shortcut(.deleteBackward, option), if: { has() && pane?.place != .trash }) { Operations.shared.askToErase(files.map(\.path), on: pane?.dialogWindow) },
            live("Empty Trash…", Shortcut(.deleteBackward, shift), if: { Trash.shared.isFull }) { Trash.shared.empty() },
            separator,
            live("Eject", Shortcut("e"), if: { disk() != nil }) { if let disk = disk() { Disks.shared.eject(disk, on: pane?.dialogWindow) } },
        ])
        let edit = menu(MenuItem.edit, [
            live("Find", Shortcut("f")) { (browser ?? Browser.open(.folder(Place.home))).beginSearch() },
            live("Move Item Here", Shortcut("v", option), if: { Clipboard.shared.hasFiles && pane?.canChangeFolder == true }) { if let folder = pane?.folder { Operations.shared.paste(into: folder, moving: true, on: pane?.dialogWindow) } },
            live("Copy as Pathname", Shortcut("c", option), if: has) { Clipboard.shared.copy(files.map(\.path).joined(separator: "\n")) },
        ])
        let view = menu(MenuItem.view, [
            layout("as Icons", "1", .icons), layout("as List", "2", .list), layout("as Columns", "3", .columns),
            separator,
            submenu("Sort By") { pane?.sortItems() ?? sortItems() },
            live("Clean Up", if: { Desktop.inUse?.canCleanUp == true }) { Desktop.inUse?.cleanUp() },
            submenu("Clean Up By", if: { Desktop.inUse != nil }) { Desktop.inUse?.cleanUpItems() ?? [] },
            live("Use Stacks", Shortcut("0", [.command, .control]), if: { Desktop.inUse != nil }, state: { DesktopSettings.store.settings.usesStacks ? .on : .off }) {
                Desktop.inUse?.useStacks(!DesktopSettings.store.settings.usesStacks)
            },
            submenu("Group Stacks By", if: { Desktop.inUse != nil }) { Desktop.inUse?.stackItems() ?? [] },
            submenu("Columns", if: { FilesSettings.now.layout == .list }) { columnItems() },
            separator,
            live("Show Path Bar", Shortcut("p", option), title: { FilesSettings.now.showsPathBar ? "Hide Path Bar" : "Show Path Bar" }) { FilesSettings.change { $0.showsPathBar.toggle() } },
            live("Show Status Bar", Shortcut("/"), title: { FilesSettings.now.showsStatusBar ? "Hide Status Bar" : "Show Status Bar" }) { FilesSettings.change { $0.showsStatusBar.toggle() } },
            live("Show Sidebar", Shortcut("s", option), if: { browser != nil }, title: { browser?.showsSidebar == false ? "Show Sidebar" : "Hide Sidebar" }) { browser?.toggleSidebar() },
            live("Show Hidden Files", Shortcut(".", shift), title: { FilesSettings.now.showsHidden ? "Hide Hidden Files" : "Show Hidden Files" }) { FilesSettings.change { $0.showsHidden.toggle() } },
            separator,
            live("Show View Options", Shortcut("j"), if: { Desktop.inUse != nil }) { DesktopOptions.show() },
            live("Make Icons Larger", Shortcut("="), if: { Desktop.inUse != nil || FilesSettings.now.layout == .icons }) { zoom(1.25) },
            live("Make Icons Smaller", Shortcut("-"), if: { Desktop.inUse != nil || FilesSettings.now.layout == .icons }) { zoom(0.8) },
        ])
        let places = menu({ MenuItem("Go", submenu: Menu($0)) }, [
            live("Back", Shortcut("["), if: { browser?.canGoBack ?? false }) { browser?.goBack() },
            live("Forward", Shortcut("]"), if: { browser?.canGoForward ?? false }) { browser?.goForward() },
            live("Enclosing Folder", Shortcut(.up, cmd), if: { browser?.canGoUp ?? false }) { browser?.goUp() },
            separator,
            go("Recents", Shortcut("f", shift), .recents),
        ] + standard(.documents, "Documents", Shortcut("o", shift)) + standard(.desktop, "Desktop", Shortcut("d", shift))
            + standard(.downloads, "Downloads", Shortcut("l", option)) + [
            go("Home", Shortcut("h", shift), .folder(Place.home)),
            go("Computer", Shortcut("c", shift), .folder("/")),
            go("Trash", nil, .trash),
            go("Applications", Shortcut("a", shift), .folder(AppsFolder.path)),
            go("Utilities", Shortcut("u", shift), .folder(AppsFolder.utilities)),
            submenu("Recent Folders", if: { !RecentFolders.store.settings.folders.isEmpty }) { RecentFolders.items() },
            separator,
            live("Go to Folder…", Shortcut("g", shift)) { GoToFolder.show() },
            live("Connect to Server…", Shortcut("k")) { connect() },
        ])
        return Menu([file, edit, view, places])
    }
    static func connect() { ServerWindow.show { path in if let browser { browser.go(to: .folder(path)) } else { Browser.open(.folder(path)) } } }
    private static func disk() -> Disks.Disk? {
        (files.first?.path ?? pane?.folder).flatMap { Disks.shared.disk(of: $0) }.flatMap { $0.canEject ? $0 : nil }
    }
    private static func zoom(_ factor: Double) {
        if Desktop.inUse != nil { return DesktopSettings.store.change { $0.iconSize = max(DesktopSettings.sizes.lowerBound, min(DesktopSettings.sizes.upperBound, ($0.iconSize * factor / 4).rounded() * 4)) } }
        FilesSettings.change { $0.iconSize = max(32, min(256, ($0.iconSize * factor / 4).rounded() * 4)) }
    }

    static func sortItems(_ browser: Browser? = browser) -> [MenuItem] {
        let now = browser == nil ? FilesSettings.now.order : browser!.order
        func change(_ new: FileOrder?) { if let browser { browser.changeOrder(new) } else if let new { FilesSettings.change { $0.order = new } } }
        let own = browser?.place.ownOrder.map { [MenuItem($0, state: now == nil ? .on : .off) { change(nil) }, .separator] } ?? []
        // Where files are differs only if they come from different folders.
        let columns = RowsView.Column.allCases.filter { $0 != .folder || browser?.place.isGathered == true }
        return own + columns.map { column in
            MenuItem(column.title, state: now?.key == column.key ? .on : .off) {
                change(FileOrder(column.key, ascending: now?.key == column.key ? now?.ascending == false : ![.modified, .created, .size].contains(column), foldersFirst: now?.foldersFirst ?? false))
            }
        } + [.separator, MenuItem("Keep Folders on Top", isEnabled: now != nil, state: now?.foldersFirst == true ? .on : .off) { if var new = now { new.foldersFirst.toggle(); change(new) } }]
    }
    static func columnItems() -> [MenuItem] {
        RowsView.Column.allCases.dropFirst().map { column in
            MenuItem(column.title, state: FilesSettings.now.columns.contains(column) ? .on : .off) {
                // Always in the same order.
                FilesSettings.change { settings in
                    let new = settings.columns.contains(column) ? settings.columns.filter { $0 != column } : settings.columns + [column]
                    settings.columns = RowsView.Column.allCases.filter(new.contains)
                }
            }
        }
    }

    static func openWith(_ files: [FileEntry], in pane: FilesPane?) -> [MenuItem] {
        let files = files.filter(\.hasSize)
        guard let first = files.first else { return [] }
        let kinds = Set(files.map { FileApps.kind(of: $0.path) })
        // Only what can open all of them.
        var apps = FileApps.apps(for: FileApps.kind(of: first.path))
        for kind in kinds { let ids = Set(FileApps.apps(for: kind).map(\.id)); apps.removeAll { !ids.contains($0.id) } }
        func item(_ app: DesktopEntry, _ title: String) -> MenuItem {
            let item = MenuItem(title) { pane?.open(files, with: app) }
            item.image = Icons.shared.image(.app(id: app.id, icon: app.icon, name: app.name), pixels: 64) { [weak item] in item?.image = $0 }
            return item
        }
        var out = apps.prefix(1).map { item($0, kinds.count == 1 ? "\($0.name) (default)" : $0.name) }
        if apps.count > 1 { out += [.separator] + apps.dropFirst().map { item($0, $0.name) } }
        if out.isEmpty { out = [MenuItem("No App Found", isEnabled: false) {}] }
        let all = Menu()
        all.willOpen = { $0.items = FileApps.all().map { item($0, $0.name) } }
        return out + [.separator, MenuItem("Other", submenu: all)]
    }
    /// The usual tags, and any others that these files have.
    static func tagItems(_ files: [FileEntry], in pane: FilesPane?) -> [MenuItem] {
        let used = files.flatMap(\.tags), others = Set(used).subtracting(FileTags.usual).sorted()
        return (FileTags.usual + others).map { tag in
            let count = files.filter { $0.tags.contains(tag) }.count
            let item = MenuItem(tag, state: count == 0 ? .off : count == files.count ? .on : .mixed) {
                Operations.shared.setTags(files.map { ($0.path, count == files.count ? $0.tags.filter { $0 != tag } : $0.tags.contains(tag) ? $0.tags : $0.tags + [tag]) }, on: pane?.dialogWindow)
            }
            if let color = TagColor.of(tag) { item.image = Image(width: 64, height: 64) { $0.fill(Rect(12, 12, 40, 40), radius: 20, color) } }
            return item
        }
    }

    /// The usual tags in one row.
    static func tagDots(_ files: @escaping () -> [FileEntry], _ pane: @escaping () -> FilesPane?) -> MenuItem {
        .dots("Tags…", FileTags.usual.map { tag in
            let dot = MenuItem(tag, color: TagColor.of(tag)!) {
                let files = files(), isOnAll = files.allSatisfy { $0.tags.contains(tag) }
                Operations.shared.setTags(files.map { ($0.path, isOnAll ? $0.tags.filter { $0 != tag } : $0.tags.contains(tag) ? $0.tags : $0.tags + [tag]) }, on: pane()?.dialogWindow)
            }
            dot.update = { item in
                let files = files(), count = files.filter { $0.tags.contains(tag) }.count
                item.state = count == 0 ? .off : count == files.count ? .on : .mixed
            }
            return dot
        })
    }

    static func compressTitle(_ files: [FileEntry]) -> String { files.count == 1 ? "Compress “\(files[0].title)”" : files.isEmpty ? "Compress" : "Compress \(files.count) Items" }
    private static func original(_ file: FileEntry) -> String { URL(fileURLWithPath: file.path).resolvingSymlinksInPath().path }
    private static func addToSidebar(_ files: [FileEntry]) {
        FilesSettings.change { settings in
            let now = FilesSettings.favoritePlaces
            settings.favorites = now + files.map { Place.folder($0.path) }.filter { !now.contains($0) }
        }
    }
    private static func ending(_ file: FileEntry) -> String { (file.name as NSString).pathExtension.lowercased() }
    private static func canPrint(_ file: FileEntry) -> Bool { !file.isFolder && ["pdf", "png", "jpg", "jpeg", "txt", "md", "log", "csv"].contains(ending(file)) && pane?.dialogWindow != nil }
    private static func printFile(_ file: FileEntry) {
        guard let window = browser?.window else { return }
        let path = file.path, ending = ["pdf", "png", "jpg", "jpeg"].contains(ending(file)) ? ending(file) : "txt"
        Application.shared.loop.inBackground({ ending == "pdf" ? Thumbnail.pages(path).count : 1 }) { pages in
            PrintDialog.show(file.name, pages: pages, ending: ending, on: window) { done in
                Application.shared.loop.inBackground({ FileManager.default.contents(atPath: path) }, then: done)
            }
        }
    }

    /// How one file or folder was, if this system keeps that.
    private static func olderItems(_ paths: [String]) -> [MenuItem] {
        guard paths.count == 1, paths[0].hasPrefix(NSHomeDirectory() + "/"), FileManager.default.fileExists(atPath: "/.snapshots"), let app = DesktopEntry.find("org.larkspur.Snapshots") else { return [] }
        return [MenuItem("Older Versions…") { Launcher.open(app, files: paths) }]
    }
    private static func terminalItems(_ folders: [String]) -> [MenuItem] {
        TerminalApp.program == nil ? [] : [.separator, MenuItem("New Terminal at Folder") { folders.forEach(TerminalApp.open(in:)) }]
    }

    /// In a dialog, where files are chosen.
    static func choosing(_ files: [FileEntry], in browser: Browser) -> Menu {
        if files.isEmpty {
            return Menu([MenuItem("New Folder", isEnabled: browser.canChangeFolder) { browser.newFolder() }, .separator, MenuItem("Sort By", submenu: Menu(sortItems(browser))),
                         MenuItem("Show Hidden Files", state: FilesSettings.now.showsHidden ? .on : .off) { FilesSettings.change { $0.showsHidden.toggle() } }])
        }
        let paths = files.map(\.path)
        return Menu((browser.folder == nil ? [MenuItem("Show in Enclosing Folder") { browser.show(paths) }, .separator] : [])
            + [MenuItem("Quick Look") { browser.quickLook() }, MenuItem("Get Info") { InfoWindow.show(paths) }, .separator, MenuItem("Show in Files") { Browser.open(.folder(files[0].folder), selecting: Set(paths)) }])
    }

    /// For files, or for the folder itself if there are none.
    static func context(_ files: [FileEntry], in browser: FilesPane) -> Menu {
        let paths = files.map(\.path), window = browser.dialogWindow
        guard let first = files.first else {
            guard let folder = browser.folder else {
                return Menu(browser.place == .trash ? [MenuItem("Empty Trash…", isEnabled: Trash.shared.isFull) { Trash.shared.empty() }] : [MenuItem("Sort By", submenu: Menu(browser.sortItems()))])
            }
            return Menu([
                MenuItem("New Folder", isEnabled: browser.canChangeFolder) { browser.newFolder() },
                .separator, MenuItem("Get Info") { InfoWindow.show([folder]) },
                MenuItem("Paste", isEnabled: Clipboard.shared.hasFiles && browser.canChangeFolder) { Operations.shared.paste(into: folder, on: window) },
                .separator, MenuItem("Sort By", submenu: Menu(browser.sortItems())),
                MenuItem("Show Hidden Files", state: FilesSettings.now.showsHidden ? .on : .off) { FilesSettings.change { $0.showsHidden.toggle() } },
            ] + terminalItems([folder]))
        }
        let name = files.count == 1 ? "“\(first.title)”" : "\(files.count) Items"
        if browser.place == .trash {
            return Menu([MenuItem("Put Back") { Operations.shared.putBack(paths, on: window) }, MenuItem("Delete Immediately…") { Operations.shared.askToErase(paths, on: window) },
                         .separator, MenuItem("Get Info") { InfoWindow.show(paths) }, MenuItem("Quick Look") { browser.quickLook() },
                         .separator, MenuItem("Empty Trash…") { Trash.shared.empty() }])
        }
        if files.allSatisfy(\.isDisk) {
            let disks = paths.compactMap { path in Disks.shared.all.first { $0.mount == path } }.filter(\.canEject)
            return Menu([MenuItem("Open") { browser.open(files) }, .separator]
                + (disks.isEmpty ? [] : [MenuItem("Eject \(name)") { for disk in disks { Disks.shared.eject(disk, on: window) } }])
                + [MenuItem("Get Info") { InfoWindow.show(paths) }] + terminalItems(paths))
        }
        var items = [MenuItem("Open") { browser.open(files) }]
        if files.contains(where: \.hasSize) { items.append(MenuItem("Open With", submenu: Menu(openWith(files, in: browser)))) }
        if files.allSatisfy(\.isFolder) { items.append(MenuItem("Open in New Window") { for path in paths { Browser.open(.folder(path)) } }) }
        if files.allSatisfy(\.isFolder) { items += terminalItems(paths).filter { !$0.isSeparator } }
        if files.count == 1, AppBundle.isBundle(first.path) { items.append(MenuItem("Show App Contents") { if let front = browser as? Browser { front.go(to: .folder(first.path)) } else { Browser.open(.folder(first.path)) } }) }
        if files.allSatisfy(\.isInstalled) {
            // It stays where it is, and as it is.
            return Menu(items + [.separator, MenuItem("Get Info") { InfoWindow.show(paths) }, MenuItem("Quick Look") { browser.quickLook() }] + (browser.folder == nil ? [MenuItem("Show in Enclosing Folder") { browser.show(paths) }] : []))
        }
        if browser.folder == nil { items.append(MenuItem("Show in Enclosing Folder") { browser.show(paths) }) }
        items += [.separator, MenuItem("Move to Trash") { Operations.shared.trash(paths, on: window) },
                  .separator, MenuItem("Get Info") { InfoWindow.show(paths) }] + olderItems(paths)
        if files.count == 1 { items.append(MenuItem("Rename") { browser.activeView?.focus(); browser.activeView?.beginRenaming() }) }
        if ArchiveWork.program != nil {
            items.append(MenuItem(compressTitle(files)) { Operations.shared.compress(paths, on: window) })
            items.append(MenuItem("Compress with Password…") { Operations.shared.compressWithPassword(paths, on: window) })
        }
        if files.count == 1, first.isLink, !first.isBroken { items.append(MenuItem("Show Original") { browser.show([original(first)]) }) }
        items += [MenuItem("Duplicate") { Operations.shared.duplicate(paths, on: window) }, MenuItem("Make Link") { Operations.shared.makeLinks(paths, on: window) },
                  MenuItem("Quick Look") { browser.quickLook() }]
        if files.count > 1, browser.canChangeFolder { items.append(MenuItem("New Folder with Selection") { browser.newFolder(with: paths) }) }
        items += [.separator, MenuItem("Copy \(name)") { Operations.shared.copy(paths) }, MenuItem("Cut \(name)") { Operations.shared.copy(paths, isCut: true) },
                  .separator, tagDots({ files }, { browser }), MenuItem("Tags", submenu: Menu(tagItems(files, in: browser)))]
        return Menu(items)
    }
}

/// Where the user was lately, for all windows.
struct RecentFolders: Codable, Equatable {
    var folders: [String] = []
    static let store = SettingsStore("recent-folders", initial: RecentFolders())
    static func note(_ place: Place) {
        guard case .folder(let path) = place, store.settings.folders.first != path else { return }
        store.change { $0.folders = Array(([path] + $0.folders.filter { $0 != path }).prefix(10)) }
    }
    static func items() -> [MenuItem] {
        store.settings.folders.filter { FileEntry($0)?.isFolder == true }.map { path in
            let item = MenuItem(Place.folder(path).title) { if let browser = Browser.front { browser.go(to: .folder(path)) } else { Browser.open(.folder(path)) } }
            item.symbol = Place.folder(path).symbol
            return item
        } + [.separator, MenuItem("Clear Menu") { store.change { $0.folders = [] } }]
    }
}
