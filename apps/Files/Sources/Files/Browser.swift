import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A window that shows files.
final class Browser: ItemsOwner {
    private(set) static var all: [Browser] = []
    /// That of the window in front.
    static var front: Browser? { all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }

    let window: Window
    /// Set while it is a dialog in which another app asks for files.
    let chooser: Chooser?
    private var sidebar: Sidebar!
    private var split: SplitView!
    private let holder = Holder()
    private let pathBar = PathBar(), statusBar = StatusBar(), searchBar = SearchBar(), searchField = SearchField()

    /// A place in the history, as it was left.
    private struct Visit { var place: Place, selection: Set<String> = [], offset = Point(0, 0) }
    private(set) var place: Place
    private var back: [Visit] = [], forward: [Visit] = []
    private var settings: FilesSettings { FilesSettings.now }

    // The files, as icons or as a list.
    private var listing: FolderListing?
    private var tree: [String: FolderListing] = [:]
    private var items: ItemsView?, scroller: ScrollView?, header: ColumnHeader?
    private var columns: ColumnsView?
    private var shown: FilesSettings.Layout?, shownColumns: [RowsView.Column] = []
    /// To select or do once the files are there.
    private var wanted: Set<String> = [], wantedOffset: Point?, renamesWanted = false

    private let backButton, forwardButton, iconsButton, listButton, columnsButton, sortButton, folderButton: ToolbarButton

    // MARK: Windows

    @discardableResult
    static func open(_ place: Place, selecting files: Set<String> = [], for chooser: Chooser? = nil) -> Browser {
        let new = Browser(place, selecting: files, for: chooser)
        all.append(new)
        return new
    }

    private init(_ place: Place, selecting files: Set<String>, for chooser: Chooser?) {
        self.place = place
        self.chooser = chooser
        let now = FilesSettings.now
        backButton = ToolbarButton(.back, "Back") {}
        forwardButton = ToolbarButton(.forward, "Forward") {}
        iconsButton = ToolbarButton(.grid, "as Icons") { FilesSettings.change { $0.layout = .icons } }
        listButton = ToolbarButton(.list, "as List") { FilesSettings.change { $0.layout = .list } }
        columnsButton = ToolbarButton(.columnsView, "as Columns") { FilesSettings.change { $0.layout = .columns } }
        sortButton = ToolbarButton(.sort, "Sort") {}
        folderButton = ToolbarButton(.newFolder, "New Folder") {}
        let toolbar = Toolbar(leading: [backButton, forwardButton], trailing: [iconsButton, listButton, columnsButton, sortButton, folderButton], search: searchField)
        if let chooser {
            folderButton.isHidden = true
            window = Window(title: chooser.request.title, size: Size(now.dialogWidth, now.dialogHeight), minimumSize: Size(Chooser.narrowest, 360), kind: chooser.request.parent == nil ? .document : .modal, toolbar: toolbar, isFullHeight: true)
            if let parent = chooser.request.parent { window.belong(to: parent) }
        } else {
            window = Window(title: place.title, size: Size(now.windowWidth, now.windowHeight), minimumSize: Size(420, 260), toolbar: toolbar, isFullHeight: true)
        }
        sidebar = Sidebar(self)
        split = SplitView(side: SidebarBackground(sidebar), main: holder, length: now.sidebarWidth, limits: 140...320)
        split.onChange = { [unowned self] in if !split.isCollapsed { FilesSettings.change { $0.sidebarWidth = self.split.length } } }
        holder.owner = self
        (holder.path, holder.status, holder.search) = (pathBar, statusBar, searchBar)
        searchField.onChange = { [unowned self] in look(for: $0) }
        searchField.onClear = { [unowned self] in endSearch() }
        searchField.onLeave = { [unowned self] in endSearch(); activeView?.focus() }
        searchField.onEnter = { [unowned self] in enterFound() }
        searchBar.onChange = { [unowned self] edit in if var search = self.place.search { edit(&search); change(search) } }
        pathBar.owner = self
        statusBar.owner = self
        backButton.action = { [unowned self] in goBack() }
        forwardButton.action = { [unowned self] in goForward() }
        // The other mouse button shows the whole way back.
        backButton.otherMenu = { [unowned self] in historyMenu(back.reversed(), isBack: true) }
        forwardButton.otherMenu = { [unowned self] in historyMenu(forward.reversed(), isBack: false) }
        sortButton.menuOnPress = { [unowned self] in Menu(MainMenu.sortItems(self)) }
        folderButton.action = { [unowned self] in newFolder() }
        chooser?.begin(in: self)
        (holder.top, holder.bottom) = (chooser?.top, chooser?.bottom)
        window.content.addSubview(Filling(split))
        window.onClose = { [unowned self] in
            let size = window.size
            if chooser != nil { FilesSettings.change { ($0.dialogWidth, $0.dialogHeight) = (size.width, size.height - self.window.titleBarHeight) } }
            else if !window.isMaximized, !window.isFullscreen { FilesSettings.change { ($0.windowWidth, $0.windowHeight) = (size.width, size.height - self.window.titleBarHeight) } }
            QuickLook.close(for: self)
            Browser.all.removeAll { $0 === self }
            chooser?.closed()
        }
        wanted = files
        rebuild()
        if chooser?.takesFocus() != true { activeView?.focus() }
    }
    /// Choices changed, perhaps in another window.
    static func settingsChanged() { for browser in all { browser.settingsChanged() } }
    private func settingsChanged() {
        sidebar.reload()
        if shown != settings.layout || shownColumns != [] && shownColumns != listColumns {
            wanted = selection.isEmpty ? [] : Set(selection.map(\.path))
            let hadKeyboard = activeView?.isFocused == true
            rebuild()
            if hadKeyboard { activeView?.focus() }
            return
        }
        for list in [listing, coming].compactMap({ $0 }) + tree.values { (list.order, list.showsHidden) = (order, settings.showsHidden || place == .trash) }
        columns?.settingsChanged()
        if let icons = items as? IconsView { icons.iconSize = settings.iconSize }
        showSorting()
        holder.setNeedsLayout()
        updateBars()
    }
    /// Where files were found in an order of their own, it stays until the user wants another.
    private(set) var gatheredOrder: FileOrder?
    var order: FileOrder? { place.ownOrder == nil ? settings.order : gatheredOrder }
    func changeOrder(_ new: FileOrder?) {
        if place.ownOrder == nil { if let new { FilesSettings.change { $0.order = new } } } else { gatheredOrder = new; settingsChanged() }
    }
    /// Files from everywhere also say where they are.
    private var listColumns: [RowsView.Column] {
        let chosen = settings.columns
        if !place.isGathered || chosen.contains(.folder) { return chosen }
        // Unless the user chose the columns, the size makes room for that.
        return [.name, .folder] + chosen.dropFirst().filter { $0 != .size || chosen != FilesSettings().columns }
    }
    func reloadSidebar() { sidebar.reload(); updateTitle() }
    /// One that was pulled out takes its files with it.
    func disksChanged(_ gone: [String]) {
        reloadSidebar()
        // The system may remember the files of a server for a while after it is gone.
        if let folder, let disk = gone.first(where: { (folder + "/").hasPrefix($0 + "/") }) { folderVanished(disk) }
    }
    func redraw() { items?.setNeedsDisplay(); columns?.redraw() }

    // MARK: Going places

    var folder: String? { columns?.folder ?? place.folder }
    /// What lights up beside the files.
    var sidebarPlace: Place { columns == nil ? place : .folder(root) }
    private var here: Visit { Visit(place: folder.map { .folder($0) } ?? place, selection: Set(selection.map(\.path)), offset: scroller?.offset ?? Point(0, 0)) }

    func go(to new: Place, selecting files: Set<String> = []) {
        if new == (folder.map { .folder($0) } ?? place) {
            if !files.isEmpty { select(files) }
            return
        }
        back.append(here)
        if back.count > 100 { back.removeFirst() }
        forward = []
        show(Visit(place: new, selection: files))
    }
    private func show(_ visit: Visit) {
        // What is shown after one has gone up is where one came from.
        if visit.place.search == nil || place.search == nil { gatheredOrder = nil }
        (place, wanted, wantedOffset) = (visit.place, visit.selection, visit.offset == Point(0, 0) ? nil : visit.offset)
        let hadKeyboard = activeView?.isFocused == true || window.focusedView == nil
        rebuild()
        if hadKeyboard { activeView?.focus() }
        QuickLook.update(self)
    }

    // MARK: Searching

    /// The next answer, while the last one still shows.
    private var coming: FolderListing?
    private var searchChanges: Bus.Subscription?, entersWhenFound = false

    func beginSearch() { searchField.edit() }
    private func look(for text: String) {
        entersWhenFound = false
        if var search = place.search {
            search.text = text
            if search.words.isEmpty, search.kind == nil { return endSearch() }
            change(search)
        } else if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            var search = Search.from(folder)
            search.text = text
            go(to: .search(search))
        }
    }
    /// Keeps what was found until there is something new, so that nothing flickers.
    private func change(_ search: Search) {
        guard let old = place.search, search != old, let items else { return }
        place = .search(search)
        searchBar.show(search)
        items.accessibilityLabel = place.title
        updateTitle()
        if search.words == old.words, search.isHere == old.isHere, search.kind == old.kind { return }
        let new = place.listing(order: order, showsHidden: settings.showsHidden)
        coming = new
        new.onChange = { [unowned self, unowned new] in
            if coming === new {
                (listing, coming, tree) = (new, nil, [:])
                scroller?.scroll(to: Point(0, 0), animated: false)
            }
            listingChanged()
        }
    }
    /// Back to where it began.
    private func endSearch() {
        guard place.search != nil else { return }
        let start = back.popLast() ?? Visit(place: .folder(Place.home))
        show(start)
    }
    private func enterFound() {
        guard place.search != nil, let items else { activeView?.focus(); return }
        guard coming == nil, listing?.isLoaded == true else { entersWhenFound = true; return }
        guard let first = items.items.first else { return Sound.alert() }
        if items.selection.isEmpty { items.select([first.file.path]) }
        items.focus()
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    func goBack(_ steps: Int = 1) { travel(steps, from: \.back, to: \.forward) }
    func goForward(_ steps: Int = 1) { travel(steps, from: \.forward, to: \.back) }
    private func travel(_ steps: Int, from: ReferenceWritableKeyPath<Browser, [Visit]>, to: ReferenceWritableKeyPath<Browser, [Visit]>) {
        guard steps > 0, self[keyPath: from].count >= steps else { return }
        self[keyPath: to].append(here)
        for _ in 1..<steps { self[keyPath: to].append(self[keyPath: from].removeLast()) }
        show(self[keyPath: from].removeLast())
    }
    private func historyMenu(_ visits: [Visit], isBack: Bool) -> Menu? {
        visits.isEmpty ? nil : Menu(visits.prefix(15).enumerated().map { i, visit in
            MenuItem(visit.place.title, symbol: visit.place.symbol) { [unowned self] in isBack ? goBack(i + 1) : goForward(i + 1) }
        })
    }
    var canGoUp: Bool { folder.map { $0 != "/" } ?? false }
    func goUp() {
        guard let folder, folder != "/" else { return }
        go(to: .folder((folder as NSString).deletingLastPathComponent), selecting: [folder])
    }
    func goUp(from view: ItemsView) { goUp() }

    /// Shows files where they are. They may be in different folders.
    func show(_ files: [String]) {
        guard let first = files.first else { return }
        let folder = (first as NSString).deletingLastPathComponent
        go(to: .folder(folder), selecting: Set(files.filter { ($0 as NSString).deletingLastPathComponent == folder }))
    }
    private func select(_ files: Set<String>) {
        guard let view = activeView else { return }
        if files.allSatisfy({ view.index(of: $0) != nil }) { view.reveal(files) } else { wanted = files }
    }

    /// The first column: the place in the sidebar that the folder belongs to.
    private var root: String {
        guard let folder = columns?.folder ?? place.folder else { return "/" }
        return rootPath(of: folder)
    }
    private func rootPath(of folder: String) -> String {
        if let root = columnRoot, (folder + "/").hasPrefix(root == "/" ? "/" : root + "/") { return root }
        let places = FilesSettings.favoritePlaces.compactMap(\.folder) + Disks.shared.all.compactMap(\.mount) + ["/"]
        return places.filter { (folder + "/").hasPrefix($0 == "/" ? "/" : $0 + "/") }.max { $0.count < $1.count } ?? "/"
    }
    private var columnRoot: String?

    // MARK: Showing

    /// Makes the views for this place and layout.
    private func rebuild() {
        coming = nil
        searchField.text = place.search?.text ?? ""
        searchBar.isHidden = place.search == nil
        if let search = place.search { searchBar.show(search) }
        searchChanges = place.search == nil ? nil : SearchService.onChange { [weak self] in self?.listing?.reload() }
        // Only folders have more folders beside them.
        let layout: FilesSettings.Layout = settings.layout == .columns && place.folder == nil ? .list : settings.layout
        if layout == .columns, let path = place.folder {
            (listing, tree, items, scroller, header, shownColumns) = (nil, [:], nil, nil, nil, [])
            let view = columns ?? ColumnsView(self), files = wanted
            if columns == nil || !(path + "/").hasPrefix((columnRoot ?? "/") == "/" ? "/" : columnRoot! + "/") || isSidebarPlace(path) { columnRoot = nil; columnRoot = isSidebarPlace(path) ? path : rootPath(of: path) }
            columns = view
            holder.show(view, header: nil)
            wanted = []
            view.show(path, from: columnRoot!, selecting: files)
        } else {
            (columns, columnRoot) = (nil, nil)
            let new = place.listing(order: order, showsHidden: settings.showsHidden || place == .trash)
            (listing, tree) = (new, [:])
            let view: ItemsView
            if layout == .list {
                let rows = RowsView(listColumns, widths: settings.widths), header = ColumnHeader(rows.places, margin: 32)
                rows.onUnfold = { [unowned self] in unfold($0, $1, all: $2) }
                header.onSort = { [unowned self, unowned rows] in
                    let key = rows.columns[$0].key
                    // Dates and sizes are most useful with the largest first.
                    changeOrder(FileOrder(key, ascending: order?.key == key ? order?.ascending == false : ![.modified, .created, .size].contains(key), foldersFirst: order?.foldersFirst ?? false))
                }
                header.onFit = { [unowned self, unowned rows] in rows.fit($0); columnsResized(rows) }
                header.onResize = { [unowned self, unowned rows] in columnsResized(rows) }
                header.menu = { Menu(MainMenu.columnItems()) }
                (view, self.header, shownColumns) = (rows, header, rows.columns)
            } else {
                let icons = IconsView()
                icons.iconSize = settings.iconSize
                (view, header, shownColumns) = (icons, nil, [])
            }
            view.owner = self
            view.folder = place.folder ?? (place == .trash ? Trash.shared.home + "/files" : "")
            view.accessibilityLabel = place.title
            let scroller = ScrollView(view)
            scroller.background = { $0.fieldBackground }
            scroller.onScroll = { [unowned self] in header?.offset = self.scroller?.offset.x ?? 0 }
            (items, self.scroller) = (view, scroller)
            holder.show(scroller, header: header)
            new.onChange = { [unowned self] in listingChanged() }
            // A slow disk gets a sign that something is going on.
            Application.shared.loop.schedule(after: 0.5) { [weak view, weak new] in if new?.isLoaded == false { view?.message = "Loading…" } }
        }
        shown = settings.layout
        showSorting()
        updateTitle()
        sidebar?.update()
    }
    private func isSidebarPlace(_ path: String) -> Bool {
        FilesSettings.favoritePlaces.contains(.folder(path)) || Disks.shared.name(of: path) != nil || path == "/"
    }
    private func columnsResized(_ rows: RowsView) {
        FilesSettings.change { settings in
            for (column, place) in zip(rows.columns, rows.places.columns) where !place.isFlexible { settings.widths[column.rawValue] = place.width }
        }
        holder.setNeedsLayout()
        rows.redrawAll()
    }
    private func showSorting() {
        guard let rows = items as? RowsView else { return }
        header?.sorting = rows.columns.firstIndex { $0.key == order?.key }.map { ($0, order!.ascending) }
    }

    var activeView: ItemsView? { items ?? columns?.activeRows }
    var selection: [FileEntry] { activeView?.selectedFiles ?? [] }

    private func listingChanged() {
        guard let items, let listing else { return }
        var rows: [Item] = []
        func add(_ files: [FileEntry], _ level: Int) {
            for file in files {
                let inner = file.isFolder ? tree[file.path] : nil
                rows.append(Item(file: file, level: level, isExpanded: inner != nil))
                if let inner { add(inner.files, level + 1) }
            }
        }
        add(listing.files, 0)
        items.show(rows)
        items.message = listing.problem ?? (listing.isLoaded && rows.isEmpty ? emptyText : "")
        if place.search != nil, listing.isLoaded, rows.isEmpty {
            SearchService.isGathering { [weak self, weak items] in
                if $0, self?.items === items, items?.items.isEmpty == true { items?.message = "Your files are still being gathered. More may appear here soon." }
            }
        }
        scroller?.setNeedsLayout()
        if entersWhenFound, listing.isLoaded { entersWhenFound = false; if !rows.isEmpty { enterFound() } }
        if let wantedOffset, listing.isLoaded {
            self.wantedOffset = nil
            scroller?.layout()
            scroller?.scroll(to: wantedOffset, animated: false)
            items.select(wanted.filter { items.index(of: $0) != nil })
            wanted = []
        }
        selectWanted()
        if let folder = place.folder, listing.isLoaded, listing.problem != nil, !FileManager.default.fileExists(atPath: folder) { folderVanished(folder) }
        contentChanged()
        if window.isDropTarget { window.refreshDrop() }
    }
    private var emptyText: String {
        switch place {
        case .trash: "The Trash is empty."
        case .recents: "Documents that you open appear here."
        case .tag(let name): "No files with the tag “\(name)”."
        case .folder: ""
        case .search(let search): search.words.isEmpty ? "Nothing found." : "Nothing found for “\(search.words)”."
        }
    }
    private func selectWanted() {
        guard !wanted.isEmpty, let view = activeView else { return }
        let found = wanted.filter { view.index(of: $0) != nil }
        guard !found.isEmpty else { return }
        wanted.subtract(found)
        view.reveal(found)
        if renamesWanted { renamesWanted = false; view.focus(); view.beginRenaming() }
    }
    /// It was deleted, or its disk pulled out: show what is left of the way there.
    private func folderVanished(_ path: String) {
        var up = (path as NSString).deletingLastPathComponent
        while up != "/", !FileManager.default.fileExists(atPath: up) { up = (up as NSString).deletingLastPathComponent }
        place = .folder(up.hasPrefix(Place.home) || Disks.shared.disk(of: up) != nil ? up : Place.home)
        rebuild()
    }
    private func unfold(_ path: String, _ isExpanded: Bool, all: Bool) {
        if isExpanded {
            let list = tree[path] ?? FolderListing(path, order: settings.order, showsHidden: settings.showsHidden)
            tree[path] = list
            var isFirst = all
            list.onChange = { [unowned self, unowned list] in
                listingChanged()
                if isFirst, list.isLoaded {
                    isFirst = false
                    // Links could lead in circles.
                    for file in list.files.prefix(200) where file.isFolder && !file.isLink && path.split(separator: "/").count < 24 { unfold(file.path, true, all: true) }
                }
            }
            if all, list.isLoaded { for file in list.files where file.isFolder && !file.isLink && tree[file.path] == nil { unfold(file.path, true, all: true) } }
        } else {
            for key in tree.keys where key == path || key.hasPrefix(path + "/") { tree[key] = nil }
        }
        listingChanged()
    }

    /// Files came or went, or others are selected.
    func contentChanged() {
        updateBars()
        updateTitle()
        QuickLook.update(self)
    }
    private func updateTitle() {
        window.title = chooser?.request.title ?? folder.map { Place.folder($0).title } ?? place.title
        (backButton.isEnabled, forwardButton.isEnabled) = (canGoBack, canGoForward)
        (iconsButton.isOn, listButton.isOn, columnsButton.isOn) = (settings.layout == .icons, settings.layout == .list, settings.layout == .columns)
        folderButton.isEnabled = canChangeFolder
        if chooser == nil { window.document.url = folder.map { URL(fileURLWithPath: $0) } }
    }
    private func updateBars() {
        (pathBar.isHidden, statusBar.isHidden) = (!settings.showsPathBar && chooser == nil, !settings.showsStatusBar || chooser != nil)
        chooser?.update()
        pathBar.show(folder: folder, place: place, selection: selection)
        statusBar.show(count: activeView?.items.count ?? 0, selection: selection, folder: folder, showsSlider: items is IconsView)
        holder.setNeedsLayout()
    }
    var canChangeFolder: Bool { folder.map { access($0, W_OK) == 0 } ?? false }

    // MARK: What the files ask for

    func selectionChanged(in view: ItemsView) {
        columns?.selectionChanged(in: view)
        contentChanged()
        sidebar.update()
    }
    func sideKey(forward: Bool, in view: ItemsView) -> Bool {
        guard let columns else { return false }
        columns.sideKey(forward: forward, in: view)
        return true
    }
    func open(_ files: [FileEntry], from view: ItemsView) { open(files) }
    var isChoosing: Bool { chooser != nil }
    var choosesSeveral: Bool { chooser?.request.isSeveral ?? true }
    func canChoose(_ file: FileEntry) -> Bool { chooser?.request.takes(file) ?? true }
    /// Others may be chosen now.
    func choiceChanged() {
        if let view = activeView { view.select(view.selection) }
        items?.redrawFiles()
        columns?.redraw()
        updateBars()
    }
    func open(_ files: [FileEntry], with app: DesktopEntry? = nil) {
        if let chooser {
            if files.count == 1, files[0].isFolder { return go(to: .folder(files[0].path)) }
            return chooser.accept()
        }
        let folders = app == nil ? files.filter { $0.isFolder } : [], others = files.filter { file in !folders.contains { $0.path == file.path } }
        // One folder opens here, more in windows of their own.
        if folders.count == 1, others.isEmpty {
            if Application.shared.modifiers.contains(.command), Application.shared.modifiers.contains(.option) { Browser.open(.folder(folders[0].path)) } else { go(to: .folder(folders[0].path)) }
        } else { for folder in folders { Browser.open(.folder(folder.path)) } }
        guard !others.isEmpty else { return }
        if let broken = others.first(where: \.isBroken) {
            Alert("“\(broken.name)” can’t be opened because the original can’t be found.", style: .warning).show(on: Operations.usable(window))
            return
        }
        if place.search != nil { for file in others.prefix(20) { SearchService.used(file.path) } }
        FileApps.open(others.map(\.path), with: app) { [weak self] in Alert($0, message: $1, style: .warning).show(on: Operations.usable(self?.window)) }
    }
    func rename(_ file: FileEntry, to name: String) { Operations.shared.rename(file, to: name, on: window) }
    func menu(for files: [FileEntry], in view: ItemsView) -> Menu { chooser == nil ? MainMenu.context(files, in: self) : MainMenu.choosing(files, in: self) }
    func quickLook() { QuickLook.toggle(for: self) }
    func escape(in view: ItemsView) -> Bool { QuickLook.close(for: self) }
    var showsSidebar: Bool { !split.isCollapsed }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed) }

    func newFolder(with files: [String] = []) {
        guard let folder, canChangeFolder else { return Sound.alert() }
        Operations.shared.newFolder(in: folder, with: files, on: window) { [weak self] path in
            guard let self else { return }
            (wanted, renamesWanted) = ([path], true)
            selectWanted()
            if columns != nil { columns?.want(path, in: folder, renaming: true); wanted = []; renamesWanted = false }
        }
    }
    /// Something was copied or moved here.
    static func arrived(_ files: [String]) {
        guard let front, front.chooser == nil, let folder = front.folder else { return }
        let here = files.filter { ($0 as NSString).deletingLastPathComponent == folder }
        guard !here.isEmpty else { return }
        if let columns = front.columns { for file in here { columns.want(file, in: folder, renaming: false) } } else { front.wanted = Set(here); front.selectWanted() }
    }

    func drop(_ files: [String], into folder: String, _ operation: Drop.Operation) {
        guard operation != .none else { return }
        Operations.shared.transfer(operation == .move ? .move : .copy, files, into: folder, on: window)
        springBack(after: 0.8)
    }

    func canPerform(_ command: EditCommand, in view: ItemsView) -> Bool {
        switch command {
        case .undo: Operations.shared.canUndo
        case .redo: Operations.shared.canRedo
        case .copy: !view.selection.isEmpty
        case .cut, .delete: !view.selection.isEmpty && chooser == nil
        case .paste: Clipboard.shared.hasFiles && canChangeFolder && chooser == nil
        case .selectAll: true
        }
    }
    func title(of command: EditCommand, in view: ItemsView) -> String? {
        let files = view.selectedFiles, what = files.count == 1 ? "“\(files[0].name)”" : "\(files.count) Items"
        switch command {
        case .undo: return Operations.shared.undoSteps.last.map { "Undo \($0.title)" }
        case .redo: return Operations.shared.redoSteps.last.map { "Redo \($0.title)" }
        case .copy: return files.isEmpty ? nil : "Copy \(what)"
        case .cut: return files.isEmpty ? nil : "Cut \(what)"
        default: return nil
        }
    }
    func perform(_ command: EditCommand, in view: ItemsView) {
        let files = view.selectedFiles.map(\.path)
        switch command {
        case .undo: Operations.shared.undo(on: window)
        case .redo: Operations.shared.redo(on: window)
        case .copy: Operations.shared.copy(files)
        case .cut: Operations.shared.copy(files, isCut: true)
        case .paste: if let folder { Operations.shared.paste(into: folder, on: window) }
        case .delete: moveToTrash()
        case .selectAll: break
        }
    }
    func moveToTrash() {
        let files = selection.map(\.path)
        guard !files.isEmpty, chooser == nil else { return }
        if place == .trash { Operations.shared.askToErase(files, on: window) } else { Operations.shared.trash(files, on: window) }
    }

    // MARK: Spring-loaded folders

    /// Where the window was before files were held over a folder in it.
    private var springStart: Visit?, springCheck: EventLoop.Timer?
    func spring(into file: FileEntry, from view: ItemsView) {
        if columns != nil { view.select([file.path]); return }
        spring(to: .folder(file.path))
    }
    func spring(to place: Place) {
        guard place != self.place else { return }
        if springStart == nil { springStart = here }
        show(Visit(place: place))
        // The files may be taken away again, or the drag called off.
        springCheck?.cancel()
        springCheck = Application.shared.loop.schedule(after: 0.3, every: 0.3) { [weak self] in
            guard let self else { return }
            if !window.isDropTarget { springBack(after: 0.6) }
        }
    }
    private func springBack(after delay: Double) {
        guard let start = springStart else { return }
        springCheck?.cancel()
        (springStart, springCheck) = (nil, nil)
        Application.shared.loop.schedule(after: delay) { [weak self] in self?.show(start) }
    }

    // MARK: Layout

    /// The files with the bars below them.
    private final class Holder: View {
        unowned var owner: Browser!
        var path: PathBar! { didSet { addSubview(path) } }
        var status: StatusBar! { didSet { addSubview(status) } }
        var search: SearchBar! { didSet { addSubview(search) } }
        private var content: View?, header: ColumnHeader?
        /// What a dialog has around the files.
        var top: View? { didSet { if let top { addSubview(top) } } }
        var bottom: View? { didSet { if let bottom { addSubview(bottom) } } }

        func show(_ view: View, header: ColumnHeader?) {
            if content !== view { content?.removeFromSuperview(); content = view; addSubview(view) }
            self.header?.removeFromSuperview()
            self.header = header
            if let header { addSubview(header) }
            setNeedsLayout()
            setNeedsDisplay()
        }
        override func layout() {
            var top = window?.titleBarHeight ?? 0, bottom = bounds.height
            if let view = self.top { let height = view.naturalSize(forWidth: bounds.width).height; view.frame = Rect(0, top, bounds.width, height); top += height }
            if let view = self.bottom { let height = view.naturalSize(forWidth: bounds.width).height; bottom -= height; view.frame = Rect(0, bottom, bounds.width, height) }
            if !status.isHidden { bottom -= StatusBar.height; status.frame = Rect(0, bottom, bounds.width, StatusBar.height) }
            if !path.isHidden { bottom -= PathBar.height; path.frame = Rect(0, bottom, bounds.width, PathBar.height) }
            if !search.isHidden { search.frame = Rect(0, top, bounds.width, SearchBar.height); top += SearchBar.height }
            if let header {
                header.places.fit(to: bounds.width)
                header.frame = Rect(0, top, bounds.width, ColumnHeader.height)
                header.setNeedsLayout()
                top += ColumnHeader.height
                if let scroller = content as? ScrollView { scroller.fitsWidth = header.places.width <= bounds.width + 0.5 }
            }
            content?.frame = Rect(0, top, bounds.width, max(0, bottom - top))
        }
    }
}
