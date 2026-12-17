import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A window that shows files.
final class Browser: FilesPane {
    private(set) static var all: [Browser] = []
    /// That of the window in front.
    static var front: Browser? { Desktop.inUse != nil ? nil : all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }

    let window: Window
    var dialogWindow: Window? { window }
    /// Set while it is a dialog in which another app asks for files.
    let chooser: Chooser?
    private var sidebar: Sidebar!
    private var split: SplitView!
    private let holder = Holder()
    private let pathBar = PathBar(), statusBar = StatusBar(), searchBar = SearchBar(), searchField = SearchField(), tabBar = TabBar()

    /// A place in the history, as it was left.
    private struct Visit { var place: Place, selection: Set<String> = [], offset = Point(0, 0) }
    private(set) var place: Place
    private var back: [Visit] = [], forward: [Visit] = []
    private var settings: FilesSettings { FilesSettings.now }

    // The files, as icons or as a list.
    private var listing: FolderListing?
    private var tree: [String: FolderListing] = [:]
    private var items: ItemsView?, scroller: ScrollView?, header: ColumnHeader?
    private var columns: ColumnsView?, gallery: GalleryView?
    private let preview = PreviewPane()
    private var shown: FilesSettings.Layout?, shownColumns: [RowsView.Column] = []
    /// To select or do once the files are there.
    private var wanted: Set<String> = [], wantedOffset: Point?, renamesWanted = false

    private let backButton, forwardButton, iconsButton, listButton, columnsButton, galleryButton, sortButton, folderButton: ToolbarButton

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
        backButton = ToolbarButton(.back, tr("Back")) {}
        forwardButton = ToolbarButton(.forward, tr("Forward")) {}
        iconsButton = ToolbarButton(.grid, tr("as Icons")) { FilesSettings.change { $0.layout = .icons } }
        listButton = ToolbarButton(.list, tr("as List")) { FilesSettings.change { $0.layout = .list } }
        columnsButton = ToolbarButton(.columnsView, tr("as Columns")) { FilesSettings.change { $0.layout = .columns } }
        galleryButton = ToolbarButton(.gallery, tr("as Gallery")) { FilesSettings.change { $0.layout = .gallery } }
        sortButton = ToolbarButton(.sort, tr("Sort")) {}
        folderButton = ToolbarButton(.newFolder, tr("New Folder")) {}
        // In groups on plates of their own, as in today's Finder.
        let folderGroup = ToolbarCapsule([folderButton])
        let toolbar = Toolbar(leading: [ToolbarCapsule([backButton, forwardButton])],
                              trailing: [ToolbarCapsule([iconsButton, listButton, columnsButton, galleryButton]), ToolbarCapsule([sortButton]), folderGroup], search: searchField)
        if let chooser {
            toolbar.omitted = [folderGroup]
            window = Window(title: chooser.request.title, size: Size(now.dialogWidth, now.dialogHeight), minimumSize: Size(Chooser.narrowest, 360), kind: chooser.request.parent == nil ? .document : .modal, toolbar: toolbar, isFullHeight: true)
            if let parent = chooser.request.parent { window.belong(to: parent) }
        } else {
            window = Window(title: place.title, size: Size(now.windowWidth, now.windowHeight), minimumSize: Size(420, 260), toolbar: toolbar, isFullHeight: true)
        }
        sidebar = Sidebar(self)
        split = SplitView(side: SidebarBackground(sidebar), main: holder, length: now.sidebarWidth, limits: 140...320)
        split.showsLine = false
        split.onChange = { [unowned self] in if !split.isCollapsed { FilesSettings.change { $0.sidebarWidth = self.split.length } } }
        holder.owner = self
        (holder.path, holder.status, holder.search, holder.tabs, holder.preview) = (pathBar, statusBar, searchBar, tabBar, preview)
        tabs = [Tab(visit: Visit(place: place, selection: files))]
        tabBar.isHidden = true
        tabBar.onSelect = { [unowned self] in selectTab($0) }
        tabBar.onClose = { [unowned self] in closeTab($0) }
        tabBar.onNew = { [unowned self] in newTab() }
        tabBar.onMove = { [unowned self] from, to in
            tabs.insert(tabs.remove(at: from), at: to)
            current = tabBar.selected
            updateTabs()
        }
        tabBar.menu = { [unowned self] i in tabMenu(i) }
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
            QuickPreview.close(for: self)
            Browser.all.removeAll { $0 === self }
            chooser?.closed()
        }
        wanted = files
        rebuild()
        if chooser?.takesFocus() != true { activeView?.focus() }
    }
    /// Choices changed, perhaps in another window.
    static func settingsChanged() { for browser in all { browser.settingsChanged() }; Desktop.shared?.filesSettingsChanged() }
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
        contentChanged()
        holder.setNeedsLayout()
        updateBars()
        updateTabs()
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

    // MARK: Tabs

    /// What a tab shows and where it has been. The one in front lives in the
    /// window itself; the others wait as they were left.
    private struct Tab {
        final class ID {}
        let id = ID()
        var visit: Visit
        var back: [Visit] = [], forward: [Visit] = []
        var gatheredOrder: FileOrder?
    }
    private var tabs: [Tab] = []
    private(set) var current = 0
    var tabCount: Int { tabs.count }
    var hasTabs: Bool { chooser == nil && tabs.count > 1 }

    /// Keeps the tab in front as it is now.
    private func keepTab() {
        guard tabs.indices.contains(current) else { return }
        (tabs[current].visit, tabs[current].back, tabs[current].forward, tabs[current].gatheredOrder) = (here, back, forward, gatheredOrder)
    }
    private func bringTab(_ i: Int) {
        current = i
        let tab = tabs[i]
        (back, forward) = (tab.back, tab.forward)
        show(tab.visit)
        if tab.gatheredOrder != nil { gatheredOrder = tab.gatheredOrder; settingsChanged() }
        updateTabs()
    }
    func selectTab(_ i: Int) {
        guard tabs.indices.contains(i), i != current else { return }
        keepTab()
        bringTab(i)
    }
    func stepTab(_ by: Int) { if tabs.count > 1 { selectTab((current + by + tabs.count) % tabs.count) } }
    /// Beside the one in front, showing `place`, or where that one is.
    func newTab(_ place: Place? = nil) {
        guard chooser == nil else { return }
        keepTab()
        let at = current + 1
        tabs.insert(Tab(visit: Visit(place: place ?? (folder.map { .folder($0) } ?? self.place))), at: at)
        bringTab(at)
    }
    func closeTab(_ i: Int) {
        guard tabs.count > 1 else { return window.close() }
        guard tabs.indices.contains(i) else { return }
        if i != current {
            tabs.remove(at: i)
            if i < current { current -= 1 }
            return updateTabs()
        }
        tabs.remove(at: i)
        bringTab(min(i, tabs.count - 1))
    }
    /// The tab goes on in a window of its own, with where it has been.
    func moveTabToNewWindow(_ i: Int) {
        guard tabs.count > 1, tabs.indices.contains(i) else { return }
        keepTab()
        let tab = tabs[i]
        closeTab(i)
        let new = Browser.open(tab.visit.place, selecting: tab.visit.selection)
        (new.back, new.forward) = (tab.back, tab.forward)
        new.keepTab()
        new.updateTitle()
    }
    /// All other windows become tabs of this one.
    func mergeAllWindows() {
        let others = Browser.all.filter { $0 !== self && $0.chooser == nil }
        guard !others.isEmpty else { return }
        keepTab()
        for other in others {
            other.keepTab()
            tabs += other.tabs
            other.tabs = []
            other.window.close()
        }
        updateTabs()
        window.activate()
    }
    static var canMerge: Bool { all.filter { $0.chooser == nil }.count > 1 }
    private func tabMenu(_ i: Int) -> Menu {
        Menu([
            MenuItem(tr("New Tab")) { [unowned self] in newTab() },
            .separator,
            MenuItem(tr("Close Tab")) { [unowned self] in closeTab(i) },
            MenuItem(tr("Close Other Tabs")) { [unowned self] in
                keepTab()
                let kept = tabs[i]
                (tabs, current) = ([kept], 0)
                if i != current { bringTab(0) } else { updateTabs() }
            },
            MenuItem(tr("Move Tab to New Window")) { [unowned self] in moveTabToNewWindow(i) },
        ])
    }
    private func tabTitle(_ i: Int) -> String {
        if i == current { return folder.map { Place.folder($0).title } ?? place.title }
        let visit = tabs[i].visit
        return visit.place.title
    }
    private func updateTabs() {
        guard chooser == nil else { return }
        let shows = tabs.count > 1 || settings.showsTabBar
        if tabBar.isHidden == shows { tabBar.isHidden = !shows; holder.setNeedsLayout() }
        if shows { tabBar.show(tabs.indices.map { TabBar.Tab(ObjectIdentifier(tabs[$0].id), tabTitle($0)) }, selected: current) }
        window.onCloseTab = tabs.count > 1 ? { [unowned self] in closeTab(current) } : nil
    }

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
        if chooser == nil { RecentFolders.note(visit.place) }
        // What is shown after one has gone up is where one came from.
        if visit.place.search == nil || place.search == nil { gatheredOrder = nil }
        (place, wanted, wantedOffset) = (visit.place, visit.selection, visit.offset == Point(0, 0) ? nil : visit.offset)
        let hadKeyboard = activeView?.isFocused == true || window.focusedView == nil
        rebuild()
        if hadKeyboard { activeView?.focus() }
        QuickPreview.update(self)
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
        let folder = AppsFolder.folder(of: first)
        go(to: .folder(folder), selecting: Set(files.filter { AppsFolder.folder(of: $0) == folder }))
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
            (listing, tree, items, scroller, header, shownColumns, gallery) = (nil, [:], nil, nil, nil, [], nil)
            let view = columns ?? ColumnsView(self), files = wanted
            if columns == nil || !(path + "/").hasPrefix((columnRoot ?? "/") == "/" ? "/" : columnRoot! + "/") || isSidebarPlace(path) { columnRoot = nil; columnRoot = isSidebarPlace(path) ? path : rootPath(of: path) }
            columns = view
            holder.show(view, header: nil)
            wanted = []
            view.show(path, from: columnRoot!, selecting: files)
        } else {
            (columns, columnRoot, gallery) = (nil, nil, nil)
            let new = place.listing(order: order, showsHidden: settings.showsHidden || place == .trash)
            (listing, tree) = (new, [:])
            let view: ItemsView
            if layout == .gallery {
                let shown = GalleryView()
                (view, header, shownColumns, gallery) = (shown.strip, nil, [], shown)
            } else if layout == .list {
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
            let scroller = gallery?.scroller ?? ScrollView(view)
            if gallery == nil { scroller.background = { $0.fieldBackground } }
            scroller.onScroll = { [unowned self] in header?.offset = self.scroller?.offset.x ?? 0 }
            (items, self.scroller) = (view, scroller)
            holder.show(gallery ?? scroller, header: header)
            new.onChange = { [unowned self] in listingChanged() }
            // A slow disk gets a sign that something is going on.
            Application.shared.loop.schedule(after: 0.5) { [weak view, weak new] in if new?.isLoaded == false { view?.message = tr("Loading…") } }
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
    func sortItems() -> [MenuItem] { MainMenu.sortItems(self) }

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
                if $0, self?.items === items, items?.items.isEmpty == true { items?.message = tr("Your files are still being gathered. More may appear here soon.") }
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
        // The gallery always shows one.
        if gallery != nil, listing.isLoaded, items.selection.isEmpty, wanted.isEmpty, let first = rows.first { items.select([first.file.path]) }
        if let folder = place.folder, listing.isLoaded, listing.problem != nil, !FileManager.default.fileExists(atPath: folder) { folderVanished(folder) }
        contentChanged()
        if window.isDropTarget { window.refreshDrop() }
    }
    private var emptyText: String {
        switch place {
        case .trash: tr("The Trash is empty.")
        case .recents: tr("Documents that you open appear here.")
        case .tag(let name): tr("No files with the tag “\(name)”.")
        case .folder: ""
        case .search(let search): search.words.isEmpty ? tr("Nothing found.") : tr("Nothing found for “\(search.words)”.")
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
            let list = tree[path] ?? AppsFolder.listing(path, order: settings.order, showsHidden: settings.showsHidden)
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
        gallery?.update()
        if !preview.isHidden { preview.show(selection.isEmpty ? (folder.flatMap { FileEntry($0) }.map { [$0] } ?? []) : selection) }
        QuickPreview.update(self)
    }
    private func updateTitle() {
        window.title = chooser?.request.title ?? folder.map { Place.folder($0).title } ?? place.title
        (backButton.isEnabled, forwardButton.isEnabled) = (canGoBack, canGoForward)
        (iconsButton.isOn, listButton.isOn, columnsButton.isOn, galleryButton.isOn) = (settings.layout == .icons, settings.layout == .list, settings.layout == .columns, settings.layout == .gallery)
        folderButton.isEnabled = canChangeFolder
        if chooser == nil { window.document.url = folder.map { URL(fileURLWithPath: $0) } }
        updateTabs()
    }
    private func updateBars() {
        (pathBar.isHidden, statusBar.isHidden) = (!settings.showsPathBar && chooser == nil, !settings.showsStatusBar || chooser != nil)
        preview.isHidden = !settings.showsPreview || chooser != nil
        chooser?.update()
        pathBar.show(folder: folder, place: place, selection: selection)
        statusBar.show(count: activeView?.items.count ?? 0, selection: selection, folder: folder, showsSlider: items is IconsView)
        holder.setNeedsLayout()
    }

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
    /// Dialogs are used by those who know where the file is.
    func pathTyped(_ start: String) -> Bool {
        guard isChoosing else { return false }
        GoToFolder.show(for: self, start: start)
        return true
    }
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
    func open(_ files: [FileEntry], with app: DesktopEntry?) {
        if let chooser {
            if files.count == 1, files[0].isFolder { return go(to: .folder(files[0].path)) }
            return chooser.accept()
        }
        let folders = app == nil ? files.filter { $0.isFolder } : [], rest = files.filter { file in !folders.contains { $0.path == file.path } }
        // One folder opens here, more in windows of their own.
        if folders.count == 1, rest.isEmpty {
            let keys = Application.shared.modifiers
            if keys.contains(.command), keys.contains(.option) { Browser.open(.folder(folders[0].path)) }
            else if keys.contains(.command) { newTab(.folder(folders[0].path)) }
            else { go(to: .folder(folders[0].path)) }
        } else { for folder in folders { Browser.open(.folder(folder.path)) } }
        openFiles(rest, with: app)
    }
    func menu(for files: [FileEntry], in view: ItemsView) -> Menu { chooser == nil ? MainMenu.context(files, in: self) : MainMenu.choosing(files, in: self) }
    var showsSidebar: Bool { !split.isCollapsed }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed) }

    func newFolder(with files: [String]) {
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
        if let desktop = Desktop.inUse { return desktop.arrived(files) }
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
        var tabs: TabBar! { didSet { addSubview(tabs) } }
        var preview: PreviewPane! { didSet { addSubview(preview) } }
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
            if !tabs.isHidden { tabs.frame = Rect(0, top, bounds.width, TabBar.height); top += TabBar.height }
            if let view = self.top { let height = view.naturalSize(forWidth: bounds.width).height; view.frame = Rect(0, top, bounds.width, height); top += height }
            if let view = self.bottom { let height = view.naturalSize(forWidth: bounds.width).height; bottom -= height; view.frame = Rect(0, bottom, bounds.width, height) }
            if !status.isHidden { bottom -= StatusBar.height; status.frame = Rect(0, bottom, bounds.width, StatusBar.height) }
            if !path.isHidden { bottom -= PathBar.height; path.frame = Rect(0, bottom, bounds.width, PathBar.height) }
            if !search.isHidden { search.frame = Rect(0, top, bounds.width, SearchBar.height); top += SearchBar.height }
            // The preview takes room from the files, as long as there is some left.
            let side = preview.isHidden || bounds.width < PreviewPane.width + 240 ? 0 : PreviewPane.width, width = bounds.width - side
            preview.frame = Rect(Theme.isRightToLeft ? 0 : width, top, side, max(0, bottom - top))
            let x = Theme.isRightToLeft ? side : 0
            if let header {
                header.places.fit(to: width)
                header.frame = Rect(x, top, width, ColumnHeader.height)
                top += ColumnHeader.height
                if let scroller = content as? ScrollView { scroller.fitsWidth = header.places.width <= width + 0.5 }
            }
            content?.frame = Rect(x, top, width, max(0, bottom - top))
        }
    }
}
