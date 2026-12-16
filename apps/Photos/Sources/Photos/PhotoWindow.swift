import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

enum Place: Hashable {
    case all, loved, films, screenshots, album(String)
    var word: String { switch self { case .all: "all"; case .loved: "loved"; case .films: "films"; case .screenshots: "screenshots"; case .album(let id): "album " + id } }
    init(_ word: String) {
        switch word { case "loved": self = .loved; case "films": self = .films; case "screenshots": self = .screenshots
        default: self = word.hasPrefix("album ") ? .album(String(word.dropFirst(6))) : .all }
    }
    var title: String { switch self { case .all: tr("Library"); case .loved: tr("Favorites"); case .films: tr("Videos"); case .screenshots: tr("Screenshots"); case .album(let id): Library.shared.album(id)?.name ?? tr("Album") } }
}

final class PhotoWindow {
    private(set) static var current: PhotoWindow?
    static func show(token: String? = nil) {
        if current == nil { current = PhotoWindow() }
        current!.window.activate(token: token)
    }

    let window: Window
    private(set) var place: Place, photos: [Photo] = []
    private(set) var isViewing = false, editor: Editor?
    let viewer = Viewer(), grid: GridView
    private let side = SourceList<Place>(), split: SplitView, search = SearchField(tr("Search Photos")), pages = Pages(), backButton: ToolbarButton, info: ToolbarButton, heart: ToolbarButton, turn: ToolbarButton, edit: ToolbarButton
    private let groups: SegmentedControl, toolbar: Toolbar
    private var observations: [Observation] = [], typing: EventLoop.Timer?, popover: Popover?
    private var library: Library { .shared }

    private init() {
        place = Place(PhotoSettings.now.place)
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(pages), length: 190, limits: 150...300)
        split.minimumMain = 440
        side.accessibilityLabel = tr("Library")
        let toggle = ToolbarButton(.sidebar, tr("Sidebar")) {}
        backButton = ToolbarButton(.back, tr("Back")) {}
        info = ToolbarButton(.info, tr("Info")) {}
        heart = ToolbarButton(.heart, tr("Favorite")) {}
        turn = ToolbarButton(.rotateLeft, tr("Rotate Left")) {}
        edit = ToolbarButton(.sliders, tr("Edit")) {}
        var grouped: (Int) -> Void = { _ in }
        groups = SegmentedControl([tr("Years"), tr("Months"), tr("Days")], selected: Grouping.allCases.firstIndex(of: PhotoSettings.now.grouping)!) { grouped($0) }
        groups.accessibilityLabel = tr("Group by")
        toolbar = Toolbar(leading: [toggle, backButton], trailing: [info, heart, turn, edit], center: groups, search: search)
        window = Window(title: tr("Photos"), size: Size(1080, 700), minimumSize: Size(680, 440), toolbar: toolbar, isFullHeight: true)
        grid = GridView(tileWidth: PhotoSettings.now.tile)
        let commands = Commands(split, self)
        window.content.addSubview(Filling(commands))
        split.setCollapsed(!PhotoSettings.now.showsSidebar, animated: false)
        grid.accessibilityLabel = tr("Photos")
        (grid.gap, grid.margin) = (4, 16)
        grid.allowsMultipleSelection = true
        grid.makeTile = { [unowned self] i in PhotoTile(photos[i]) { [unowned self] in photos.indices.contains($0) ? photos[$0] : nil } }
        grid.onOpen = { [unowned self] in open($0) }
        grid.onSelect = { [unowned self] _ in updateButtons() }
        grid.onSpace = { [unowned self] in if let i = grid.lead { open(i) } }
        grid.files = { [unowned self] in some($0).map(\.path) }
        grid.tileMenu = { [unowned self] rows in rows.isEmpty ? nil : menu(some(rows)) }
        viewer.onClose = { [unowned self] in goBack() }
        viewer.onMove = { [unowned self] in viewerMoved() }
        viewer.menuOf = { [unowned self] in menu([$0]) }
        grouped = { [unowned self] in setGrouping(Grouping.allCases[$0]) }
        toggle.action = { [unowned self] in toggleSidebar() }
        backButton.action = { [unowned self] in goBack() }
        info.action = { [unowned self] in showInfo() }
        heart.action = { [unowned self] in love() }
        turn.action = { [unowned self] in rotate(.left) }
        edit.action = { [unowned self] in beginEditing() }
        side.onSelect = { [unowned self] in show($0) }
        side.menuOf = { [unowned self] in menu(of: $0) }
        side.takesFiles = { if case .album = $0 { true } else { $0 == .loved } }
        side.onFiles = { [unowned self] place, files in
            switch place { case .album(let id): add(files, to: id); case .loved: library.love(files.filter { self.library[$0] != nil }, true); default: break }
        }
        search.onChange = { [unowned self] _ in
            typing?.cancel()
            typing = Application.shared.loop.schedule(after: 0.15) { [unowned self] in if isViewing { closeViewer() }; refresh() }
        }
        search.onClear = { [unowned self] in typing?.cancel(); refresh() }
        search.onEnter = { [unowned self] in typing?.cancel(); refresh(); grid.focus() }
        search.onLeave = { [unowned self] in focusPage() }
        observations = [library.observe { [unowned self] in refresh() }, Thumbs.shared.onLoad.add { [unowned self] in if isViewing { viewer.setNeedsDisplay() } else { grid.refresh() } }]
        window.onClose = { [unowned self] in typing?.cancel(); viewer.stop(); popover?.close(); Self.current = nil }
        window.shouldClose = { [unowned self] in mayLeave { [unowned self] in window.close() } }
        refresh()
        focusPage()
    }

    // MARK: What is seen

    private func some(_ rows: IndexSet) -> [Photo] { rows.filter(photos.indices.contains).map { photos[$0] } }
    /// What menus are about: what is selected, or the one that is open.
    var selected: [Photo] { editor.map { [$0.photo] } ?? (isViewing ? viewer.photo.map { [$0] } ?? [] : some(grid.selected)) }
    private var emptyWords: String {
        if !library.hasLoaded { return "" }
        if !search.text.allSatisfy(\.isWhitespace) { return tr("Nothing Found for “\(search.text)”") }
        if library.photos.isEmpty { return library.isScanning ? tr("Looking for Photos…") : tr("Drop photos here, or put them into the folder Pictures.") }
        switch place { case .all: return ""; case .loved: return tr("Press the heart of a photo that you like."); case .films: return tr("No Videos"); case .screenshots: return tr("No Screenshots"); case .album: return tr("Drag photos here.") }
    }
    private func inPlace() -> [Photo] {
        switch place {
        case .all: library.photos
        case .loved: library.photos.filter { library.isLoved($0.path) }
        case .films: library.photos.filter(\.isFilm)
        case .screenshots: library.photos.filter(\.isScreenshot)
        case .album(let id): library.find(library.album(id)?.photos ?? [])
        }
    }
    func refresh(selecting: [String]? = nil) {
        if case .album(let id) = place, library.hasLoaded, library.album(id) == nil { place = .all }
        let words = Photo.words(search.text), all = library.photos
        side.groups = [(tr("Photos"), [.init(.all, tr("Library"), .photos), .init(.loved, tr("Favorites"), .heart)] + (all.contains(where: \.isFilm) ? [.init(.films, tr("Videos"), .film)] : []) + (all.contains(where: \.isScreenshot) ? [.init(.screenshots, tr("Screenshots"), .computer)] : [])),
                       (tr("Albums"), library.mine.albums.map { .init(.album($0.id), $0.name, .layers) } )]
        side.selected = place
        let new = inPlace().filter { library.matches($0, words) }, keep = Set(selecting ?? some(grid.selected).map(\.path))
        let sections: [GridView.Section]
        if place == .all, !new.isEmpty { sections = PhotoSettings.now.grouping.parts(new).map { .init($0.title, count: $0.range.count) } }
        else { sections = new.isEmpty ? [] : [.init(place.title, note: count(new), count: new.count)] }
        let isSame = new.map(\.path) == photos.map(\.path) && sections == grid.sections
        // The newest ones are at the end, which stays in view while more come.
        let follows = place == .all && selecting == nil && words.isEmpty && !new.isEmpty && (photos.isEmpty || grid.isAtEnd)
        photos = new
        grid.emptyMessage = emptyWords
        if isSame { grid.refresh(); if let selecting { grid.selected = IndexSet(new.indices.filter { selecting.contains(new[$0].path) }) } }
        else { grid.show(sections, selected: IndexSet(new.indices.filter { keep.contains(new[$0].path) })) }
        if follows, !isSame { grid.scrollToEnd() }
        if isViewing { if new.isEmpty { closeViewer() } else { viewer.refresh(new) } }
        pages.show(editor ?? (isViewing ? viewer : grid))
        updateButtons()
    }
    private func updateButtons() {
        let some = selected, isGrid = !isViewing && editor == nil
        window.title = editor != nil ? tr("Edit “\(editor!.photo.name)”") : isViewing ? viewer.photo.map { $0.day } ?? "" : place.title
        backButton.isEnabled = !isGrid
        toolbar.omitted = editor != nil ? [groups, info, heart, turn, edit, search] : isGrid && place == .all ? [turn, edit] : isGrid ? [groups, turn, edit] : [groups, search]
        for b in [info, heart] { b.isEnabled = !some.isEmpty }
        info.isEnabled = some.count == 1
        heart.isOn = !some.isEmpty && some.allSatisfy { library.isLoved($0.path) }
        let canEdit = some.count == 1 && !some[0].isFilm
        (turn.isEnabled, edit.isEnabled) = (canEdit, canEdit)
        MainMenu.refresh()
    }
    func editingChanged() { MainMenu.refresh() }
    private func focusPage() { if let editor { window.focus(editor) } else if isViewing { window.focus(viewer) } else { grid.focus() } }

    func show(_ new: Place) {
        guard mayLeave({ [unowned self] in show(new) }) else { side.selected = place; return }
        typing?.cancel()
        viewer.stop()
        (place, search.text, isViewing) = (new, "", false)
        PhotoSettings.change { $0.place = new.word }
        refresh()
        if new == .all { grid.scrollToEnd() } else { grid.scrollToStart() }
    }
    func setGrouping(_ g: Grouping) {
        // The one in view stays in view.
        let first = grid.lead ?? (grid.isAtEnd ? nil : grid.firstVisible)
        PhotoSettings.change { $0.grouping = g }
        groups.select(Grouping.allCases.firstIndex(of: g)!)
        refresh()
        if let first { grid.scroll(to: first, animated: false) } else { grid.scrollToEnd() }
    }
    func open(_ i: Int) {
        guard photos.indices.contains(i) else { return }
        isViewing = true
        viewer.show(photos, at: i)
        pages.show(viewer)
        updateButtons()
        window.focus(viewer)
    }
    private func viewerMoved() { updateButtons(); popover?.close() }
    private func closeViewer() {
        let last = viewer.index
        isViewing = false
        viewer.stop()
        popover?.close()
        pages.show(grid)
        if photos.indices.contains(last) { grid.selected = [last]; grid.scroll(to: last, animated: false) }
        updateButtons()
    }
    func goBack() {
        if let editor { if editor.hasChanges { _ = mayLeave { } } else { endEditing() }; return }
        if isViewing { closeViewer(); grid.focus() }
    }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed); PhotoSettings.change { $0.showsSidebar = !split.isCollapsed } }
    func editSearch() { search.edit() }
    var tile: Double { get { grid.tileWidth } set { grid.tileWidth = min(max(newValue, 80), 340); PhotoSettings.change { $0.tile = grid.tileWidth } } }
    func zoom(in isIn: Bool) { if isViewing { viewer.zoom(in: isIn) } else if editor == nil { tile *= isIn ? 1.25 : 0.8 } }
    func showInfo() {
        if let popover, !popover.isClosed { popover.close(); return }
        guard selected.count == 1 else { return }
        popover = Popover(InfoView(selected[0]) { [weak self] in self?.popover?.fit() }, width: 320, of: info, .below)
        popover!.start()
    }
    func startSlides() {
        let some = selected, all = (some.count > 1 ? some : photos).filter { !$0.isFilm }
        guard !all.isEmpty else { return }
        Slideshow.show(all, at: some.count == 1 ? all.firstIndex { $0.path == some[0].path } ?? 0 : 0)
    }

    // MARK: Changing photos

    func love() {
        let some = selected
        guard !some.isEmpty else { return }
        library.love(some.map(\.path), !some.allSatisfy { library.isLoved($0.path) })
    }
    func beginEditing() {
        guard editor == nil, let p = selected.first, selected.count == 1, !p.isFilm else { return }
        if !isViewing, let i = photos.firstIndex(where: { $0.path == p.path }) { open(i) }
        popover?.close()
        editor = Editor(p, self)
        pages.show(editor!)
        updateButtons()
        window.focus(editor!)
    }
    /// With the new place of the file, if it was changed.
    func endEditing(_ path: String? = nil) {
        guard editor != nil else { return }
        editor = nil
        if let path, let i = photos.firstIndex(where: { $0.path == path }) { viewer.show(photos, at: i) }
        refresh()
        focusPage()
    }
    /// Whether nothing is lost; else asks, and goes on with `action` afterwards.
    private func mayLeave(_ action: @escaping () -> Void) -> Bool {
        guard let editor else { return true }
        guard editor.hasChanges else { self.editor = nil; return true }
        Alert(tr("Keep the changes of “\(editor.photo.name)”?"), message: tr("The original is kept in any case.")).button(tr("Keep")) { editor.done() }
            .button(tr("Discard"), role: .destructive) { [weak self] in self?.endEditing(); action() }.button(tr("Cancel"), role: .cancel).show(on: window)
        return false
    }
    /// Changes several photos one after the other.
    func change(_ some: [Photo], _ edit: @escaping (inout Look, Photo) -> Void) {
        let all = some.filter { !$0.isFilm }, window = window
        var problems: [SafeFile.Problem] = []
        func next(_ i: Int) {
            guard i < all.count else {
                if let first = problems.first { Alert(problems.count == 1 ? first.title : tr("\(problems.count) photos can’t be changed.", one: "\(problems.count) photo can’t be changed.", count: problems.count), message: first.message, style: .warning).show(on: window) }
                return
            }
            var look = Library.shared.look(of: all[i].path)
            edit(&look, all[i])
            Library.shared.apply(look, to: all[i]) { _, problem in if let problem { problems.append(problem) }; next(i + 1) }
        }
        next(0)
    }
    func rotate(_ o: Orientation) {
        if let editor { return editor.change("") { $0.turn(o) } }
        change(selected) { look, _ in look.turn(o) }
    }
    func improve() {
        if let editor { return editor.improve() }
        let some = selected.filter { !$0.isFilm }, sources = some.map { library.source($0.path) }
        Application.shared.loop.inBackground({ sources.map { (try? PictureFile.read($0, fitting: 800, 800).get())?.frames.first.map(Render.better) } }) { [weak self] tones in
            let all = Dictionary(zip(some.map(\.path), tones), uniquingKeysWith: { a, _ in a })
            self?.change(some) { look, p in if let t = all[p.path] ?? nil { look.tone = t } }
        }
    }
    private(set) static var copied: Look?
    func copyLook() { if let p = selected.first { Self.copied = editor?.look ?? library.look(of: p.path); MainMenu.refresh() } }
    /// Light, colours and filter; what is cut off depends on the photo.
    func pasteLook() {
        guard let from = Self.copied else { return }
        if let editor { return editor.change("") { ($0.tone, $0.filter) = (from.tone, from.filter) } }
        change(selected) { look, _ in (look.tone, look.filter) = (from.tone, from.filter) }
    }
    func revert() {
        let some = selected.filter { library.mine.edits[$0.path] != nil }
        guard !some.isEmpty, editor == nil else { return }
        Alert(some.count == 1 ? tr("Go back to the original of “\(some[0].name)”?") : tr("Go back to the originals of \(some.count) photos?", one: "Go back to the originals of \(some.count) photo?", count: some.count),
              message: some.count == 1 ? tr("What was changed about it is lost.") : tr("What was changed about them is lost."), style: .warning)
            .button(tr("Back to the Original"), role: .destructive) { [unowned self] in change(some) { look, _ in look = Look() } }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func useAsWallpaper() { if let p = selected.first { WallpaperSettings.store.change { $0.add(photos: [p.path]) } } }

    // MARK: Menus

    func menu(_ some: [Photo]) -> Menu {
        let paths = some.map(\.path), isLoved = !some.isEmpty && some.allSatisfy { library.isLoved($0.path) }, pictures = some.filter { !$0.isFilm }, isOne = some.count == 1
        var items: [MenuItem] = []
        if !isViewing, isOne { items += [MenuItem(tr("Open")) { [unowned self] in if let i = photos.firstIndex(where: { $0.path == paths[0] }) { open(i) } }] }
        items += [MenuItem(tr("Edit"), symbol: .sliders, isEnabled: isOne && !pictures.isEmpty) { [unowned self] in beginEditing() }, .separator,
                  MenuItem(isLoved ? tr("Remove from Favorites") : tr("Add to Favorites"), symbol: .heart) { [unowned self] in library.love(paths, !isLoved) },
                  MenuItem(tr("Add to Album"), submenu: Menu([MenuItem(tr("New Album…")) { [unowned self] in newAlbum(paths) }] + (library.mine.albums.isEmpty ? [] : [.separator])
                      + library.mine.albums.map { a in MenuItem(a.name) { [unowned self] in library.add(paths, to: a.id) } }))]
        if case .album(let id) = place { items.append(MenuItem(tr("Remove from Album")) { [unowned self] in library.edit(id) { a in a.photos.removeAll(where: paths.contains) } }) }
        items += [.separator, MenuItem(tr("Rotate Left"), isEnabled: !pictures.isEmpty) { [unowned self] in rotate(.left) }, MenuItem(tr("Rotate Right"), isEnabled: !pictures.isEmpty) { [unowned self] in rotate(.right) }]
        if some.contains(where: { library.mine.edits[$0.path] != nil }) { items.append(MenuItem(tr("Back to the Original…")) { [unowned self] in revert() }) }
        items += [.separator, MenuItem(tr("Copy")) { Clipboard.shared.copy(files: paths) }, MenuItem(tr("Export…")) { [unowned self] in export(some) }, MenuItem(tr("Show in Files")) { FilesApp.show(paths) }]
        if isOne, !pictures.isEmpty { items.append(MenuItem(tr("Use as Wallpaper")) { [unowned self] in useAsWallpaper() }) }
        return Menu(items + [.separator, MenuItem(tr("Move to Trash")) { [unowned self] in trash(some) }])
    }
    private func menu(of place: Place) -> Menu? {
        guard case .album(let id) = place, let album = library.album(id) else { return Menu([MenuItem(tr("New Album…")) { [unowned self] in newAlbum([]) }]) }
        return Menu([MenuItem(tr("Rename…")) { [unowned self] in ask(tr("Rename “\(album.name)”"), album.name, tr("Rename")) { [unowned self] name in library.edit(id) { $0.name = name } } },
                     MenuItem(tr("Slideshow"), isEnabled: !album.photos.isEmpty) { [unowned self] in show(.album(id)); startSlides() }, .separator, MenuItem(tr("Delete Album…")) { [unowned self] in delete(id) }])
    }
    private func ask(_ title: String, _ text: String, _ button: String, _ done: @escaping (String) -> Void) {
        let field = TextField(text, placeholder: tr("Name")), alert = Alert(title)
        field.accessibilityLabel = tr("Name")
        alert.extra = field
        alert.button(button) { let name = field.text.trimmingCharacters(in: .whitespaces); if !name.isEmpty { done(String(name.prefix(200))) } }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        alert.setReady(!text.isEmpty)
    }
    func newAlbum(_ photos: [String]) { ask(tr("New Album"), "", tr("Create")) { [unowned self] name in show(.album(library.makeAlbum(name, photos))) } }
    private func delete(_ id: String) {
        guard let album = library.album(id) else { return }
        Alert(tr("Delete “\(album.name)”?"), message: tr("The photos in it stay in the library."), style: .warning).button(tr("Delete"), role: .destructive) { [unowned self] in library.removeAlbum(id) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }

    // MARK: Files

    private func add(_ files: [String], to id: String) {
        let known = files.filter { library[$0] != nil }, new = files.filter { library[$0] == nil }
        if !known.isEmpty { library.add(known, to: id) }
        if !new.isEmpty { library.add(new) { [weak self] added, problem in self?.library.add(added, to: id); self?.tell(problem) } }
    }
    private func tell(_ problem: String?) { if let problem { Alert(tr("Not everything was added."), message: problem, style: .warning).show(on: window) } }
    func add(_ files: [String]) {
        library.add(files) { [weak self] added, problem in
            guard let self else { return }
            tell(problem)
            if added.isEmpty, problem == nil { Alert(tr("No photos or videos were found.")).show(on: window) } else { wanted = added }
        }
    }
    /// Photos that were added are shown once they are known.
    private var wanted: [String] = [] { didSet { if !wanted.isEmpty { reveal() } } }
    func reveal() {
        guard !wanted.isEmpty else { return }
        guard wanted.allSatisfy({ library[$0] != nil }) else {
            waiting = library.observe { [weak self] in Application.shared.loop.schedule(after: 0) { [weak self] in self?.reveal() } }
            return
        }
        let some = wanted
        (waiting, wanted) = (nil, [])
        if place != .all { show(.all) } else if isViewing { closeViewer() }
        refresh(selecting: some)
        if let i = photos.firstIndex(where: { $0.path == some[0] }) { if some.count == 1 { open(i) } else { grid.scroll(to: i) } }
    }
    private var waiting: Observation?
    func askToAdd() { FileDialog.open(tr("Import"), kinds: tr("Photos and Videos"), endings: Photo.pictures.union(Photo.films).sorted(), on: window) { [weak self] in self?.add($0) } }
    func askToAddFolder() { FileDialog.openFolder(tr("Import a Folder or Camera"), on: window) { [weak self] in self?.add([$0]) } }
    /// The chosen pictures on paper, each on a page of its own and as large as it fits.
    func printPages(_ some: [Photo]) -> PrintPages? {
        let pictures = some.filter { !$0.isFilm }
        guard !pictures.isEmpty else { return nil }
        let pages = PrintPages(title: pictures.count == 1 ? pictures[0].name : count(pictures))
        pages.numbersPages = false
        for (i, photo) in pictures.enumerated() {
            if i > 0 { pages.newPage() }
            // About 300 pixels to an inch on the largest paper.
            if let image = Image(path: photo.path, fitting: 3600, 3600) { pages.picture(image) } else { pages.text(tr("“\(photo.name)” can’t be read.")) }
        }
        return pages
    }
    func export(_ some: [Photo]) {
        guard !some.isEmpty else { return }
        FileDialog.openFolder(tr("Export \(count(some))"), on: window) { [weak self] folder in
            Application.shared.loop.inBackground({ () -> Int in
                let fm = FileManager.default
                return some.filter { p in
                    let bare = (p.name as NSString).deletingPathExtension, ending = (p.name as NSString).pathExtension
                    var to = folder + "/" + p.name, n = 2
                    while fm.fileExists(atPath: to) { to = "\(folder)/\(bare) \(n).\(ending)"; n += 1 }
                    return (try? fm.copyItem(atPath: p.path, toPath: to)) == nil
                }.count
            }) { left in
                if left > 0 { Alert(tr("\(left) files could not be exported.", one: "\(left) file could not be exported.", count: left), message: tr("Is there enough space, and may you write into that folder?"), style: .warning).show(on: self?.window) }
            }
        }
    }
    func trash(_ some: [Photo]) {
        guard !some.isEmpty, editor == nil else { return }
        Alert(some.count == 1 ? tr("Move “\(some[0].name)” to the Trash?") : tr("Move \(count(some)) to the Trash?"), message: tr("The files leave the library and all albums. They can be put back from the Trash."), style: .warning)
            .button(tr("Move to Trash"), role: .destructive) { [unowned self] in
                library.trash(some.map(\.path)) { [weak self] left in
                    if let first = left.first { Alert(left.count == 1 ? tr("“\((first as NSString).lastPathComponent)” could not be moved to the Trash.") : tr("\(left.count) files could not be moved to the Trash.", one: "\(left.count) file could not be moved to the Trash.", count: left.count), message: tr("You may not be allowed to change the folder they are in."), style: .warning).show(on: self?.window) }
                }
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// In an album or among the favourites, it only leaves those.
    func delete() {
        let some = selected, paths = some.map(\.path)
        guard !some.isEmpty, editor == nil else { return }
        switch place { case .album(let id): library.edit(id) { $0.photos.removeAll(where: paths.contains) }; case .loved: library.love(paths, false); default: trash(some) }
    }
}

private final class Pages: View {
    private var page: View?
    func show(_ new: View) {
        guard page !== new else { return }
        page?.removeFromSuperview()
        page = new
        addSubview(new)
        setNeedsLayout()
    }
    override func layout() { page?.frame = bounds }
}

/// Has what the Edit menu does wherever no text is, and takes files.
private final class Commands: View {
    private unowned let owner: PhotoWindow
    private let inner: View
    init(_ inner: View, _ owner: PhotoWindow) { (self.inner, self.owner) = (inner, owner); super.init(); addSubview(inner) }
    override func layout() { inner.frame = bounds }
    override func canPerform(_ command: EditCommand) -> Bool {
        if let editor = owner.editor { return command == .undo ? editor.canUndo : command == .redo && editor.canRedo }
        return (command == .delete || command == .copy) && !owner.selected.isEmpty && owner.editor == nil || command == .paste && Clipboard.shared.hasFiles
    }
    override func perform(_ command: EditCommand) {
        switch command {
        case .undo: owner.editor?.undo()
        case .redo: owner.editor?.redo()
        case .delete: owner.delete()
        case .copy: Clipboard.shared.copy(files: owner.selected.map(\.path))
        case .paste: Clipboard.shared.readFiles { [weak owner] in if let files = $0?.paths { owner?.add(files) } }
        default: break
        }
    }
    private var start = 0.0
    override func magnify(_ event: MagnifyEvent) -> Bool {
        guard !owner.isViewing, owner.editor == nil else { return false }
        if event.phase == .began { start = owner.tile } else if event.phase == .changed { owner.tile = start * event.scale }
        return true
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, event.key == .deleteBackward || event.key == .deleteForward else { return false }
        owner.delete()
        return true
    }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles && owner.editor == nil ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { owner.add(files) }
}
