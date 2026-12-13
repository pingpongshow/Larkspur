import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The menus of the app, and those of the files themselves.
enum MainMenu {
    private static var browser: Browser? { Browser.front }
    private static var files: [FileEntry] { browser?.selection ?? [] }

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
            live("New Folder", Shortcut("n", shift), if: { browser?.canChangeFolder ?? false }) { browser?.newFolder() },
            live("New Folder with Selection", Shortcut("n", [.command, .control]), if: { has() && browser?.canChangeFolder == true }) { browser?.newFolder(with: files.map(\.path)) },
            separator,
            live("Open", Shortcut("o"), if: has) { browser?.open(files) },
            submenu("Open With", if: { files.contains { !$0.isFolder } }) { openWith(files, in: browser) },
            live("Quick Look", Shortcut("y"), if: has) { browser?.quickLook() },
            separator,
            live("Get Info", Shortcut("i"), if: { has() || browser?.folder != nil }) { InfoWindow.show(has() ? files.map(\.path) : [browser?.folder].compactMap { $0 }) },
            live("Show in Enclosing Folder", Shortcut("r"), if: { has() && browser?.folder == nil && browser?.place != .trash }) { browser?.show(files.map(\.path)) },
            live("Rename", if: one) { browser?.activeView?.focus(); browser?.activeView?.beginRenaming() },
            live("Duplicate", Shortcut("d"), if: has) { Operations.shared.duplicate(files.map(\.path), on: browser?.window) },
            live("Make Link", Shortcut("l"), if: has) { Operations.shared.makeLinks(files.map(\.path), on: browser?.window) },
            submenu("Tags", if: has) { tagItems(files, in: browser) },
            separator,
            live("Move to Trash", Shortcut(.deleteBackward, cmd), if: has, title: { browser?.place == .trash ? "Delete Immediately…" : "Move to Trash" }) { browser?.moveToTrash() },
            live("Put Back", if: { has() && browser?.place == .trash }) { Operations.shared.putBack(files.map(\.path), on: browser?.window) },
            live("Delete Immediately…", Shortcut(.deleteBackward, option), if: { has() && browser?.place != .trash }) { Operations.shared.askToErase(files.map(\.path), on: browser?.window) },
            live("Empty Trash…", Shortcut(.deleteBackward, shift), if: { Trash.shared.isFull }) { Trash.shared.empty() },
            separator,
            live("Eject", Shortcut("e"), if: { disk() != nil }) { if let disk = disk() { Disks.shared.eject(disk, on: browser?.window) } },
        ])
        let edit = menu(MenuItem.edit, [
            live("Find", Shortcut("f")) { (browser ?? Browser.open(.folder(Place.home))).beginSearch() },
            live("Move Item Here", Shortcut("v", option), if: { Clipboard.shared.hasFiles && browser?.canChangeFolder == true }) { if let folder = browser?.folder { Operations.shared.paste(into: folder, moving: true, on: browser?.window) } },
            live("Copy as Pathname", Shortcut("c", option), if: has) { Clipboard.shared.copy(files.map(\.path).joined(separator: "\n")) },
        ])
        let view = menu(MenuItem.view, [
            layout("as Icons", "1", .icons), layout("as List", "2", .list), layout("as Columns", "3", .columns),
            separator,
            submenu("Sort By") { sortItems() },
            submenu("Columns", if: { FilesSettings.now.layout == .list }) { columnItems() },
            separator,
            live("Show Path Bar", Shortcut("p", option), title: { FilesSettings.now.showsPathBar ? "Hide Path Bar" : "Show Path Bar" }) { FilesSettings.change { $0.showsPathBar.toggle() } },
            live("Show Status Bar", Shortcut("/"), title: { FilesSettings.now.showsStatusBar ? "Hide Status Bar" : "Show Status Bar" }) { FilesSettings.change { $0.showsStatusBar.toggle() } },
            live("Show Sidebar", Shortcut("s", option), if: { browser != nil }, title: { browser?.showsSidebar == false ? "Show Sidebar" : "Hide Sidebar" }) { browser?.toggleSidebar() },
            live("Show Hidden Files", Shortcut(".", shift), title: { FilesSettings.now.showsHidden ? "Hide Hidden Files" : "Show Hidden Files" }) { FilesSettings.change { $0.showsHidden.toggle() } },
            separator,
            live("Make Icons Larger", Shortcut("="), if: { FilesSettings.now.layout == .icons }) { zoom(1.25) },
            live("Make Icons Smaller", Shortcut("-"), if: { FilesSettings.now.layout == .icons }) { zoom(0.8) },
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
            separator,
            live("Go to Folder…", Shortcut("g", shift)) { GoToFolder.show() },
            live("Connect to Server…", Shortcut("k")) { connect() },
        ])
        return Menu([file, edit, view, places])
    }
    static func connect() { Servers.showDialog { path in if let browser { browser.go(to: .folder(path)) } else { Browser.open(.folder(path)) } } }
    private static func disk() -> Disks.Disk? {
        (files.first?.path ?? browser?.folder).flatMap { Disks.shared.disk(of: $0) }.flatMap { $0.canEject ? $0 : nil }
    }
    private static func zoom(_ factor: Double) { FilesSettings.change { $0.iconSize = max(32, min(256, ($0.iconSize * factor / 4).rounded() * 4)) } }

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

    static func openWith(_ files: [FileEntry], in browser: Browser?) -> [MenuItem] {
        let files = files.filter { !$0.isFolder }
        guard let first = files.first else { return [] }
        let kinds = Set(files.map { FileApps.kind(of: $0.path) })
        // Only what can open all of them.
        var apps = FileApps.apps(for: FileApps.kind(of: first.path))
        for kind in kinds { let ids = Set(FileApps.apps(for: kind).map(\.id)); apps.removeAll { !ids.contains($0.id) } }
        func item(_ app: DesktopEntry, _ title: String) -> MenuItem {
            let item = MenuItem(title) { browser?.open(files, with: app) }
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
    static func tagItems(_ files: [FileEntry], in browser: Browser?) -> [MenuItem] {
        let used = files.flatMap(\.tags), others = Set(used).subtracting(FileTags.usual).sorted()
        return (FileTags.usual + others).map { tag in
            let count = files.filter { $0.tags.contains(tag) }.count
            let item = MenuItem(tag, state: count == 0 ? .off : count == files.count ? .on : .mixed) {
                Operations.shared.setTags(files.map { ($0.path, count == files.count ? $0.tags.filter { $0 != tag } : $0.tags.contains(tag) ? $0.tags : $0.tags + [tag]) }, on: browser?.window)
            }
            if let color = TagColor.of(tag) { item.image = Image(width: 64, height: 64) { $0.fill(Rect(12, 12, 40, 40), radius: 20, color) } }
            return item
        }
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
    static func context(_ files: [FileEntry], in browser: Browser) -> Menu {
        let paths = files.map(\.path), window = browser.window
        guard let first = files.first else {
            guard let folder = browser.folder else {
                return Menu(browser.place == .trash ? [MenuItem("Empty Trash…", isEnabled: Trash.shared.isFull) { Trash.shared.empty() }] : [MenuItem("Sort By", submenu: Menu(sortItems(browser)))])
            }
            return Menu([
                MenuItem("New Folder", isEnabled: browser.canChangeFolder) { browser.newFolder() },
                .separator, MenuItem("Get Info") { InfoWindow.show([folder]) },
                MenuItem("Paste", isEnabled: Clipboard.shared.hasFiles && browser.canChangeFolder) { Operations.shared.paste(into: folder, on: window) },
                .separator, MenuItem("Sort By", submenu: Menu(sortItems(browser))),
                MenuItem("Show Hidden Files", state: FilesSettings.now.showsHidden ? .on : .off) { FilesSettings.change { $0.showsHidden.toggle() } },
            ] + terminalItems([folder]))
        }
        let name = files.count == 1 ? "“\(first.name)”" : "\(files.count) Items"
        if browser.place == .trash {
            return Menu([MenuItem("Put Back") { Operations.shared.putBack(paths, on: window) }, MenuItem("Delete Immediately…") { Operations.shared.askToErase(paths, on: window) },
                         .separator, MenuItem("Get Info") { InfoWindow.show(paths) }, MenuItem("Quick Look") { browser.quickLook() },
                         .separator, MenuItem("Empty Trash…") { Trash.shared.empty() }])
        }
        var items = [MenuItem("Open") { browser.open(files) }]
        if files.contains(where: { !$0.isFolder }) { items.append(MenuItem("Open With", submenu: Menu(openWith(files, in: browser)))) }
        if files.allSatisfy(\.isFolder) { items.append(MenuItem("Open in New Window") { for path in paths { Browser.open(.folder(path)) } }) }
        if files.allSatisfy(\.isFolder) { items += terminalItems(paths).filter { !$0.isSeparator } }
        if browser.folder == nil { items.append(MenuItem("Show in Enclosing Folder") { browser.show(paths) }) }
        items += [.separator, MenuItem("Move to Trash") { Operations.shared.trash(paths, on: window) },
                  .separator, MenuItem("Get Info") { InfoWindow.show(paths) }]
        if files.count == 1 { items.append(MenuItem("Rename") { browser.activeView?.focus(); browser.activeView?.beginRenaming() }) }
        items += [MenuItem("Duplicate") { Operations.shared.duplicate(paths, on: window) }, MenuItem("Make Link") { Operations.shared.makeLinks(paths, on: window) },
                  MenuItem("Quick Look") { browser.quickLook() }]
        if files.count > 1, browser.canChangeFolder { items.append(MenuItem("New Folder with Selection") { browser.newFolder(with: paths) }) }
        items += [.separator, MenuItem("Copy \(name)") { Operations.shared.copy(paths) }, MenuItem("Cut \(name)") { Operations.shared.copy(paths, isCut: true) },
                  .separator, MenuItem("Tags", submenu: Menu(tagItems(files, in: browser)))]
        return Menu(items)
    }
}

/// Asks for a path, which Tab completes.
enum GoToFolder {
    static func show() {
        let field = PathField()
        field.accessibilityLabel = "Folder"
        let window = Window(title: "Go to Folder", size: Size(440, 112), minimumSize: Size(440, 112), kind: Browser.front.map { .sheet(on: $0.window) } ?? .modal)
        let go = Button("Go", style: .prominent) {
            let path = PathField.full(field.text)
            guard let file = FileEntry(path) else { return Sound.alert() }
            window.close()
            let place = Place.folder(file.isFolder ? path : (path as NSString).deletingLastPathComponent), files: Set<String> = file.isFolder ? [] : [path]
            if let browser = Browser.front { browser.go(to: place, selecting: files) } else { Browser.open(place, selecting: files) }
        }
        go.isDefault = true
        let cancel = Button("Cancel") { window.close() }
        cancel.isCancel = true
        window.content.addSubview(Filling(Stack(.vertical, spacing: 14, insets: Insets(20), alignment: .fill, [field, Stack(.horizontal, [Spacer(), cancel, go])])))
        window.focus(field)
        field.select(0..<field.text.utf16.count)
    }
    private final class PathField: View {
        private let field = TextField((Browser.front?.folder).map { $0.replacingOccurrences(of: Place.home, with: "~") } ?? "~/", placeholder: "/path/to/folder")
        var text: String { field.text }
        override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); addSubview(field) }
        override var acceptsFocus: Bool { false }
        override func naturalSize(forWidth width: Double?) -> Size { field.naturalSize(forWidth: width) }
        override func layout() { field.frame = bounds }
        func select(_ range: Range<Int>) { window?.focus(field); field.select(range) }
        static func full(_ text: String) -> String { let path = (text.trimmingCharacters(in: .whitespaces) as NSString).standardizingPath; return path.hasPrefix("/") ? path : Place.home + "/" + path }
        /// The field passes on what it does not use.
        override func keyDown(_ event: KeyEvent) -> Bool {
            guard event.key == .tab, event.modifiers.isEmpty, !field.text.isEmpty, !field.text.hasSuffix("/") else { return false }
            let path = Self.full(field.text), folder = (path as NSString).deletingLastPathComponent, start = (path as NSString).lastPathComponent
            let names = FolderListing.read(folder).files.filter { $0.isFolder && $0.name.lowercased().hasPrefix(start.lowercased()) }.map(\.name)
            guard let first = names.first else { return false }
            let common = names.dropFirst().reduce(first) { $0.commonPrefix(with: $1, options: .caseInsensitive) }
            field.text = String(field.text.dropLast(start.count)) + common + (names.count == 1 ? "/" : "")
            field.select(field.text.utf16.count..<field.text.utf16.count)
            return true
        }
    }
}
