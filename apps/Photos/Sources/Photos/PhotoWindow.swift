import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

enum Place: Hashable {
    case all, loved, recent, map, spot, films, screenshots, animated, raw, imports, duplicates, hidden, deleted, album(String), smart(String)
    private static let words: [(Place, String)] = [(.all, "all"), (.loved, "loved"), (.recent, "recent"), (.map, "map"), (.spot, "map"), (.films, "films"), (.screenshots, "screenshots"), (.animated, "animated"),
                                                   (.raw, "raw"), (.imports, "imports"), (.duplicates, "duplicates"), (.hidden, "hidden"), (.deleted, "deleted")]
    var word: String {
        switch self {
        case .album(let id): "album " + id
        case .smart(let id): "smart " + id
        default: Self.words.first { $0.0 == self }!.1
        }
    }
    init(_ word: String) {
        if word.hasPrefix("album ") { self = .album(String(word.dropFirst(6))) } else if word.hasPrefix("smart ") { self = .smart(String(word.dropFirst(6))) }
        // What is in the Trash or hidden is not shown at once when Photos opens.
        else { self = Self.words.first { $0.1 == word && $0.0 != .spot && $0.0 != .deleted && $0.0 != .hidden }?.0 ?? .all }
    }
    var title: String {
        switch self {
        case .all: tr("Library")
        case .loved: tr("Favorites")
        case .recent: tr("Recently Saved")
        case .map, .spot: tr("Map")
        case .films: tr("Videos")
        case .screenshots: tr("Screenshots")
        case .animated: tr("Animated")
        case .raw: tr("RAW", context: "photos")
        case .imports: tr("Imports")
        case .duplicates: tr("Duplicates")
        case .hidden: tr("Hidden")
        case .deleted: tr("Recently Deleted")
        case .album(let id): Library.shared.album(id)?.name ?? tr("Album")
        case .smart(let id): Library.shared.smartAlbum(id)?.name ?? tr("Smart Album")
        }
    }
    var symbol: Symbol {
        switch self {
        case .all: .photos
        case .loved: .heart
        case .recent: .clockBack
        case .map, .spot: .mapFold
        case .films: .film
        case .screenshots: .computer
        case .animated: .gifMark
        case .raw: .aperture
        case .imports: .importArrow
        case .duplicates: .twoSquares
        case .hidden: .eyeSlash
        case .deleted: .trash
        case .album: .layers
        case .smart: .smartAlbum
        }
    }
    /// Where photos are only looked at, not changed.
    var isTrash: Bool { self == .deleted }
}
/// Which photos are shown, wherever one is.
enum ShowOnly: String, CaseIterable {
    case all, loved, edited, photos, videos, screenshots
    var title: String {
        switch self {
        case .all: tr("All Items")
        case .loved: tr("Favorites")
        case .edited: tr("Edited")
        case .photos: tr("Photos")
        case .videos: tr("Videos")
        case .screenshots: tr("Screenshots")
        }
    }
    func lets(_ p: Photo) -> Bool {
        switch self {
        case .all: true
        case .loved: Library.shared.isLoved(p.path)
        case .edited: Library.shared.mine.edits[p.path] != nil
        case .photos: !p.isFilm
        case .videos: p.isFilm
        case .screenshots: p.isScreenshot
        }
    }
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
    let viewer = Viewer(), grid: GridView, cards: GridView, map = PhotoMap()
    private let side = SourceList<Place>(), split: SplitView, search = SearchField(tr("Search Photos")), pages = Pages(), backButton: ToolbarButton, info: ToolbarButton, heart: ToolbarButton, turn: ToolbarButton, edit: ToolbarButton
    private let share: ToolbarButton, only: ToolbarButton
    private let groups: SegmentedControl, toolbar: Toolbar, header = HeaderBox(), dayBadge = DayBadge()
    /// Years or months, as large pictures.
    private var moments: [Moment] = []
    /// What is in the Trash, the sets of duplicates, and the photos chosen on the map, once they are known.
    private var deleted: [RecentlyDeleted.Item] = [], duplicateSets: [[String]] = [], spot: (paths: [String], title: String) = ([], "")
    private var isLooking = false, lookedFor: Place?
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
        share = ToolbarButton(.share, tr("Share")) {}
        only = ToolbarButton(.funnel, tr("Show")) {}
        var grouped: (Int) -> Void = { _ in }
        groups = SegmentedControl([tr("Years"), tr("Months"), tr("All Photos")], selected: Grouping.allCases.firstIndex(of: PhotoSettings.now.grouping)!) { grouped($0) }
        groups.accessibilityLabel = tr("Group by")
        toolbar = Toolbar(leading: [toggle, backButton], trailing: [only, info, share, heart, turn, edit], center: groups, search: search)
        window = Window(title: tr("Photos"), size: Size(1080, 700), minimumSize: Size(680, 440), toolbar: toolbar, isFullHeight: true)
        grid = GridView(tileWidth: PhotoSettings.now.tile, header: header)
        cards = GridView(tileWidth: 320)
        let commands = Commands(split, self)
        window.content.addSubview(Filling(commands))
        split.setCollapsed(!PhotoSettings.now.showsSidebar, animated: false)
        grid.accessibilityLabel = tr("Photos")
        (grid.gap, grid.margin) = (4, 16)
        grid.allowsMultipleSelection = true
        grid.makeTile = { [unowned self] i in PhotoTile(photos[i], find: { [unowned self] in photos.indices.contains($0) ? photos[$0] : nil }, badge: { [unowned self] in badge($0) }) }
        grid.onScroll = { [unowned self] in updateDay() }
        cards.accessibilityLabel = tr("Photos")
        (cards.gap, cards.margin, cards.opensAtOnce) = (14, 20, true)
        cards.tileHeight = { ($0 * 0.62).rounded() }
        cards.makeTile = { [unowned self] i in MomentTile(moments[i]) { [unowned self] in moments.indices.contains($0) ? moments[$0] : nil } }
        cards.onOpen = { [unowned self] in openMoment($0) }
        map.onPick = { [unowned self] paths, title in showSpot(paths, title) }
        pages.badge = dayBadge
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
        share.menuOnPress = { [unowned self] in Menu(shareItems(selected)) }
        only.menuOnPress = { [unowned self] in Menu(showOnlyItems()) }
        side.onSelect = { [unowned self] in show($0) }
        side.menuOf = { [unowned self] in menu(of: $0) }
        side.takesFiles = { if case .album = $0 { true } else { $0 == .loved || $0 == .hidden } }
        side.onFiles = { [unowned self] place, files in
            switch place {
            case .album(let id): add(files, to: id)
            case .loved: library.love(files.filter { self.library[$0] != nil }, true)
            case .hidden: library.hide(files.filter { self.library[$0] != nil }, true)
            default: break
            }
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
        if place == .duplicates { lookFor(.duplicates) }
        window.shouldClose = { [unowned self] in mayLeave { [unowned self] in window.close() } }
        refresh()
        focusPage()
    }

    // MARK: What is seen

    private func some(_ rows: IndexSet) -> [Photo] { rows.filter(photos.indices.contains).map { photos[$0] } }
    /// Years or months as cards, rather than photos.
    private var showsMoments: Bool { place == .all && PhotoSettings.now.grouping != .days && !isViewing && editor == nil && Photo.words(search.text).isEmpty }
    /// What menus are about: what is selected, or the one that is open.
    var selected: [Photo] { editor.map { [$0.photo] } ?? (isViewing ? viewer.photo.map { [$0] } ?? [] : showsMoments || place == .map ? [] : some(grid.selected)) }
    private var emptyWords: String {
        if !library.hasLoaded { return "" }
        if !search.text.allSatisfy(\.isWhitespace) { return tr("Nothing Found for “\(search.text)”") }
        if lookedFor != place, place == .deleted || place == .duplicates { return tr("Looking…") }
        if ShowOnly(rawValue: PhotoSettings.now.only) ?? .all != .all, !inPlace(filtered: false).isEmpty { return tr("No photos are shown. Choose All Items to see all of them.") }
        if library.photos.isEmpty, place != .deleted { return library.isScanning ? tr("Looking for Photos…") : tr("Drop photos here, or put them into the folder Pictures.") }
        switch place {
        case .all, .map, .spot: return ""
        case .loved: return tr("Press the heart of a photo that you like.")
        case .recent: return tr("Photos saved or added in the last 30 days show here.")
        case .films: return tr("No Videos")
        case .screenshots: return tr("No Screenshots")
        case .animated: return tr("No Animated Pictures")
        case .raw: return tr("No RAW Photos")
        case .imports: return tr("No Imports")
        case .duplicates: return tr("No Duplicates Found")
        case .hidden: return tr("Photos you hide show only here.")
        case .deleted: return tr("Photos you delete stay here for 30 days.")
        case .album: return tr("Drag photos here.")
        case .smart: return tr("No photos match the rules of this album.")
        }
    }
    private static let rawEndings: Set<String> = ["dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "raf", "orf", "rw2", "pef", "srw", "x3f", "3fr", "iiq"]
    private func inPlace(filtered: Bool = true) -> [Photo] {
        let shown = library.photos.lazy.filter { !self.library.isHidden($0.path) }
        var out: [Photo]
        switch place {
        case .all: out = Array(shown)
        case .loved: out = shown.filter { self.library.isLoved($0.path) }
        case .recent:
            let since = Date().timeIntervalSince1970 - 30 * 86400
            out = shown.filter { $0.added >= since }.sorted { $0.added != $1.added ? $0.added < $1.added : Photo.isBefore($0, $1) }
        case .map: out = shown.filter { $0.north != nil && $0.east != nil }
        case .spot: out = library.find(spot.paths).filter { !library.isHidden($0.path) }
        case .films: out = shown.filter(\.isFilm)
        case .screenshots: out = shown.filter(\.isScreenshot)
        case .animated: out = shown.filter { Photo.ending($0.path) == "gif" }
        case .raw: out = shown.filter { Self.rawEndings.contains(Photo.ending($0.path)) }
        case .imports: out = shown.sorted { $0.added != $1.added ? $0.added < $1.added : Photo.isBefore($0, $1) }
        case .duplicates: return duplicateSets.flatMap { library.find($0) }
        case .hidden: out = library.photos.filter { library.isHidden($0.path) }
        case .deleted: return deleted.map(\.photo)
        case .album(let id):
            let album = library.album(id)
            out = library.find(album?.photos ?? []).filter { !library.isHidden($0.path) }
            switch album?.sort { case .oldest: out.sort(by: Photo.isBefore); case .newest: out.sort { Photo.isBefore($1, $0) }; case .title: out.sort { title(of: $0).localizedStandardCompare(title(of: $1)) == .orderedAscending }; case nil: break }
        case .smart(let id):
            guard let smart = library.smartAlbum(id) else { return [] }
            var names: [String: [String]] = [:]
            for a in library.mine.albums { for path in a.photos { names[path, default: []].append(a.name) } }
            let now = Photo.local(Date().timeIntervalSince1970)
            out = shown.filter { smart.matches($0, names[$0.path] ?? [], now: now) }
        }
        let only = ShowOnly(rawValue: PhotoSettings.now.only) ?? .all
        return filtered && only != .all && place != .map ? out.filter(only.lets) : out
    }
    private func title(of p: Photo) -> String { let t = library.notes(p.path).title; return t.isEmpty ? p.name : t }
    /// Groups of what came in together, such as from one camera.
    private func imports(_ photos: [Photo]) -> [GridView.Section] {
        var out: [GridView.Section] = [], start = 0
        for i in photos.indices where i > 0 && photos[i].added - photos[i - 1].added > 600 {
            out.append(.init(Self.when(photos[start].added), note: count(Array(photos[start..<i])), count: i - start)); start = i
        }
        if start < photos.count { out.append(.init(Self.when(photos[start].added), note: count(Array(photos[start...])), count: photos.count - start)) }
        return out
    }
    private static func when(_ time: Double) -> String { Photo.format("dMMMMyyyyjmm", Photo.local(time)) }
    func refresh(selecting: [String]? = nil) {
        if case .album(let id) = place, library.hasLoaded, library.album(id) == nil { place = .all }
        if case .smart(let id) = place, library.hasLoaded, library.smartAlbum(id) == nil { place = .all }
        if place == .hidden, !PhotoSettings.now.showsHidden { place = .all }
        let words = Photo.words(search.text), all = library.photos.filter { !library.isHidden($0.path) }
        let types: [Place] = [.films, .screenshots, .animated, .raw].filter { t in
            switch t { case .films: all.contains(where: \.isFilm); case .screenshots: all.contains(where: \.isScreenshot); case .animated: all.contains { Photo.ending($0.path) == "gif" }; default: all.contains { Self.rawEndings.contains(Photo.ending($0.path)) } }
        }
        typealias Entry = SourceList<Place>.Entry
        func item(_ p: Place) -> Entry { Entry(p, p.title, p.symbol) }
        let albums: [Entry] = library.mine.albums.map { Entry(.album($0.id), $0.name, .layers) } + library.mine.smart.map { Entry(.smart($0.id), $0.name, .smartAlbum) }
        var utilities: [Entry] = [item(.imports), item(.duplicates)]
        if PhotoSettings.now.showsHidden { utilities.append(item(.hidden)) }
        utilities.append(item(.deleted))
        var groups: [SourceList<Place>.Group] = [("", [item(.all)]), (tr("Pinned"), [item(.loved), item(.recent), item(.map)]), (tr("Albums"), albums)]
        if !types.isEmpty { groups.append((tr("Media Types"), types.map(item))) }
        groups.append((tr("Utilities"), utilities))
        side.groups = groups
        side.selected = place == .spot ? .map : place
        let new = inPlace().filter { library.matches($0, words) }, keep = Set(selecting ?? some(grid.selected).map(\.path))
        let sections: [GridView.Section]
        if new.isEmpty { sections = [] }
        else if place == .all, words.isEmpty, PhotoSettings.now.grouping == .days { sections = [.init(count: new.count)] }
        else if place == .imports { sections = imports(new) }
        else if place == .duplicates {
            sections = duplicateSets.map { set in .init(tr("\(set.count) copies", one: "\(set.count) copy", count: set.count), note: ByteCountFormatter.string(fromByteCount: Int64(library[set[0]]?.size ?? 0), countStyle: .file), count: library.find(set).count) }
        } else { sections = [.init(place == .spot ? spot.title : place.title, note: count(new), count: new.count)] }
        let isSame = new.map(\.path) == photos.map(\.path) && sections == grid.sections
        // The newest ones are at the end, which stays in view while more come.
        let follows = place == .all && selecting == nil && words.isEmpty && !new.isEmpty && (photos.isEmpty || grid.isAtEnd)
        photos = new
        grid.emptyMessage = emptyWords
        header.show(headerView())
        if isSame { grid.refresh(); if let selecting { grid.selected = IndexSet(new.indices.filter { selecting.contains(new[$0].path) }) } }
        else { grid.show(sections, selected: IndexSet(new.indices.filter { keep.contains(new[$0].path) })) }
        if follows, !isSame { grid.scrollToEnd() }
        if place == .all, PhotoSettings.now.grouping != .days {
            let newMoments = Moment.of(new, by: PhotoSettings.now.grouping)
            if newMoments != moments { moments = newMoments; cards.show(moments.count); cards.scrollToEnd() } else { cards.refresh() }
            cards.emptyMessage = emptyWords
        }
        if place == .map { map.show(new) }
        if isViewing { if new.isEmpty { closeViewer() } else { viewer.refresh(new) } }
        pages.show(editor ?? (isViewing ? viewer : place == .map ? map : showsMoments ? cards : grid))
        updateButtons()
    }
    /// What the Trash and the duplicates say above their photos.
    private func headerView() -> View? {
        switch place {
        case .deleted where !deleted.isEmpty:
            let delete = Button(tr("Delete All…")) { [unowned self] in deleteForever(deleted.map(\.photo)) }
            let words = Label(tr("Photos and videos show the days left before they are deleted for good. They can be recovered until then."), font: Font(size: 12), isSecondary: true, maxLines: 3)
            return Stack(.horizontal, spacing: 12, insets: Insets(top: 14, left: 16, bottom: 4, right: 16), alignment: .center, [words, delete]).stretching(words)
        case .duplicates where !duplicateSets.isEmpty:
            let n = duplicateSets.reduce(0) { $0 + $1.count - 1 }
            let merge = Button(tr("Merge All"), style: .prominent) { [unowned self] in merge(duplicateSets) }
            let words = Label(tr("Merging keeps the best copy, with its albums, favourites and words, and moves \(n) others to the Trash.", one: "Merging keeps the best copy, with its albums, favourites and words, and moves \(n) other to the Trash.", count: n), font: Font(size: 12), isSecondary: true, maxLines: 3)
            return Stack(.horizontal, spacing: 12, insets: Insets(top: 14, left: 16, bottom: 4, right: 16), alignment: .center, [words, merge]).stretching(words)
        default: return nil
        }
    }
    /// Days left in the Trash, for those that are there.
    private func badge(_ p: Photo) -> String? {
        guard place == .deleted, let item = deleted.first(where: { $0.photo.path == p.path }) else { return nil }
        let n = RecentlyDeleted.daysLeft(item)
        return tr("\(n) days", one: "\(n) day", count: n)
    }
    private func updateDay() {
        let shows = place == .all && PhotoSettings.now.grouping == .days && !isViewing && editor == nil && !photos.isEmpty && Photo.words(search.text).isEmpty
        dayBadge.text = shows ? grid.firstVisible.flatMap { photos.indices.contains($0) ? Photo.format("dMMMMyyyy", photos[$0].taken) : nil } ?? "" : ""
    }
    private func updateButtons() {
        updateDay()
        let some = selected, isGrid = !isViewing && editor == nil
        window.title = editor != nil ? tr("Edit “\(editor!.photo.name)”") : isViewing ? viewer.photo.map { $0.day } ?? "" : place == .spot ? spot.title : place.title
        backButton.isEnabled = !isGrid || place == .spot
        let gridOnly: [View] = [only]
        toolbar.omitted = editor != nil ? [groups, info, heart, turn, edit, search, share] + gridOnly
            : place == .map ? [groups, info, heart, turn, edit, share, only]
            : place.isTrash ? [groups, heart, turn, edit, share, only] + (isGrid ? [] : [search])
            : isGrid && place == .all ? [turn, edit] + (showsMoments ? [info, heart, share, only] : [])
            : isGrid ? [groups, turn, edit] : [groups, search] + gridOnly
        for b in [info, heart, share] { b.isEnabled = !some.isEmpty }
        info.isEnabled = some.count == 1
        heart.isOn = !some.isEmpty && some.allSatisfy { library.isLoved($0.path) }
        only.isOn = ShowOnly(rawValue: PhotoSettings.now.only) ?? .all != .all
        let canEdit = some.count == 1 && !some[0].isFilm && !place.isTrash
        (turn.isEnabled, edit.isEnabled) = (canEdit, canEdit)
        MainMenu.refresh()
    }
    func editingChanged() { MainMenu.refresh() }
    private func focusPage() { if let editor { window.focus(editor) } else if isViewing { window.focus(viewer) } else if place == .map { window.focus(map) } else if showsMoments { cards.focus() } else { grid.focus() } }

    func show(_ new: Place) {
        guard mayLeave({ [unowned self] in show(new) }) else { side.selected = place; return }
        typing?.cancel()
        viewer.stop()
        (place, search.text, isViewing) = (new, "", false)
        PhotoSettings.change { $0.place = new.word }
        if new == .deleted || new == .duplicates { lookFor(new) }
        refresh()
        if new == .all || new == .recent || new == .imports { grid.scrollToEnd() } else { grid.scrollToStart() }
        focusPage()
    }
    /// The Trash and duplicates are looked for each time, as they change outside.
    private func lookFor(_ which: Place) {
        let folders = Library.folders, all = library.photos, trashes = Trash.shared.folders
        lookedFor = nil
        Application.shared.loop.inBackground({ () -> ([RecentlyDeleted.Item], [[String]]) in
            which == .deleted ? (RecentlyDeleted.find(in: trashes, from: folders), []) : ([], Duplicates.find(all))
        }) { [weak self] found, sets in
            guard let self, place == which else { return }
            if which == .deleted { deleted = found } else { duplicateSets = sets }
            lookedFor = which
            refresh()
        }
    }
    private func showSpot(_ paths: [String], _ title: String) {
        spot = (paths, title)
        (place, isViewing) = (.spot, false)
        refresh()
        grid.scrollToStart()
        grid.focus()
    }
    func setGrouping(_ g: Grouping) {
        // The one in view stays in view.
        let first = showsMoments ? nil : grid.lead ?? (grid.isAtEnd ? nil : grid.firstVisible)
        PhotoSettings.change { $0.grouping = g }
        groups.select(Grouping.allCases.firstIndex(of: g)!)
        moments = []
        refresh()
        if g == .days { if let first { grid.scroll(to: first, animated: false) } else { grid.scrollToEnd() } }
        focusPage()
    }
    /// A year shows its months; a month shows its photos.
    private func openMoment(_ i: Int) {
        guard moments.indices.contains(i) else { return }
        let start = moments[i].range.lowerBound
        if PhotoSettings.now.grouping == .years {
            setGrouping(.months)
            if let m = moments.firstIndex(where: { $0.range.contains(start) }) { cards.selected = [m]; cards.scroll(to: m, animated: false) }
        } else {
            setGrouping(.days)
            grid.selected = [start]
            grid.scroll(to: start, animated: false)
            updateDay()
        }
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
        if isViewing { closeViewer(); grid.focus() } else if place == .spot { show(.map) }
    }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed); PhotoSettings.change { $0.showsSidebar = !split.isCollapsed } }
    func editSearch() { search.edit() }
    var tile: Double { get { grid.tileWidth } set { grid.tileWidth = min(max(newValue, 80), 340); PhotoSettings.change { $0.tile = grid.tileWidth } } }
    func zoom(in isIn: Bool) {
        if isViewing { viewer.zoom(in: isIn) } else if place == .map { map.zoom(in: isIn) }
        else if showsMoments { cards.tileWidth = min(max(cards.tileWidth * (isIn ? 1.25 : 0.8), 220), 640) } else if editor == nil { tile *= isIn ? 1.25 : 0.8 }
    }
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
    // MARK: Hiding, copies, the Trash and duplicates

    func hide() {
        let some = selected.map(\.path)
        guard !some.isEmpty, editor == nil, !place.isTrash else { return }
        let on = !some.allSatisfy(library.isHidden)
        if isViewing, on { closeViewer() }
        library.hide(some, on)
    }
    func duplicate() {
        let some = selected.map(\.path)
        guard !some.isEmpty, editor == nil, !place.isTrash else { return }
        library.duplicate(some) { [weak self] made in
            if made.count < some.count { Alert(tr("Not everything could be copied."), message: tr("Is there enough space, and may you write into that folder?"), style: .warning).show(on: self?.window) }
            self?.wanted = made
        }
    }
    /// Puts photos from the Trash back where they were.
    func recover(_ some: [Photo]) {
        guard place == .deleted, !some.isEmpty else { return }
        Application.shared.loop.inBackground({ some.filter { Trash.putBack($0.path) == nil } }) { [weak self] left in
            guard let self else { return }
            if !left.isEmpty { Alert(tr("\(left.count) files could not be recovered.", one: "\(left.count) file could not be recovered.", count: left.count), message: tr("You may not be allowed to change the folder they were in."), style: .warning).show(on: window) }
            if isViewing { closeViewer() }
            library.look()
            lookFor(.deleted)
        }
    }
    func deleteForever(_ some: [Photo]) {
        guard place == .deleted, !some.isEmpty else { return }
        Alert(some.count == 1 ? tr("Delete “\(some[0].name)” for good?") : tr("Delete \(count(some)) for good?"), message: tr("This can’t be undone."), style: .warning)
            .button(tr("Delete"), role: .destructive) { [unowned self] in
                let paths = some.map(\.path)
                Application.shared.loop.inBackground({ () -> Int in
                    let left = paths.filter { unlink($0) != 0 }
                    Trash.forget(paths.filter { !left.contains($0) })
                    return left.count
                }) { [weak self] left in
                    guard let self else { return }
                    if left > 0 { Alert(tr("\(left) files could not be deleted.", one: "\(left) file could not be deleted.", count: left), style: .warning).show(on: window) }
                    if isViewing { closeViewer() }
                    lookFor(.deleted)
                }
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func merge(_ sets: [[String]]) {
        guard !sets.isEmpty else { return }
        let n = sets.reduce(0) { $0 + $1.count - 1 }
        Alert(tr("Merge \(sets.count) sets of duplicates?", one: "Merge \(sets.count) set of duplicates?", count: sets.count), message: tr("The best copy of each stays, with what was known of the others. \(n) files go to the Trash.", one: "The best copy of each stays, with what was known of the others. \(n) file goes to the Trash.", count: n))
            .button(tr("Merge")) { [unowned self] in
                library.merge(sets) { [weak self] left in
                    guard let self else { return }
                    if !left.isEmpty { Alert(tr("\(left.count) files could not be moved to the Trash.", one: "\(left.count) file could not be moved to the Trash.", count: left.count), message: tr("You may not be allowed to change the folder they are in."), style: .warning).show(on: window) }
                    lookFor(.duplicates)
                }
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// The sets that the chosen photos are in.
    private func sets(of some: [Photo]) -> [[String]] { duplicateSets.filter { set in some.contains { set.contains($0.path) } } }

    /// Changes when they were taken, all by as much as the first.
    func adjustTime() {
        let some = selected
        guard let first = some.first, editor == nil, !place.isTrash else { return }
        let parts = Photo.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: first.taken))
        let region = RegionSettings.store.settings.calendar
        let day = DateField(region.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)) ?? Date()), time = TimeField(parts.hour! * 60 + parts.minute!)
        (day.accessibilityLabel, time.accessibilityLabel) = (tr("Date"), tr("Time", context: "of day"))
        let original = some.count == 1 && first.original != nil ? Label(tr("The camera says \(Photo.format("dMMMMyyyyjmm", first.original!)).") , font: Font(size: 12), isSecondary: true) : nil
        let alert = Alert(some.count == 1 ? tr("Adjust the date and time of “\(first.name)”") : tr("Adjust the date and time of \(count(some))"),
                          message: some.count == 1 ? tr("Photos are put in order by it.") : tr("Each is moved by as much as the first."))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .leading, [Stack(.horizontal, spacing: 8, alignment: .center, [day, time])] + (original.map { [$0] } ?? []))
        alert.button(tr("Adjust")) { [unowned self] in
            let d = region.dateComponents([.year, .month, .day], from: day.date)
            guard let new = Photo.calendar.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: time.minutes / 60, minute: time.minutes % 60, second: parts.second))?.timeIntervalSince1970 else { return }
            library.shiftTime(some.map(\.path), by: new - first.taken)
        }
        if some.count == 1, first.original != nil { alert.button(tr("Back to the Camera’s Time")) { [unowned self] in library.setNotes(first.path) { $0.taken = nil } } }
        alert.button(tr("Cancel"), role: .cancel).show(on: window)
    }

    // MARK: Sharing, showing, smart albums

    func shareItems(_ some: [Photo]) -> [MenuItem] {
        let paths = some.map(\.path), pictures = some.filter { !$0.isFilm }
        return [
            MenuItem(tr("Mail"), isEnabled: !some.isEmpty) { [unowned self] in mail(paths) },
            MenuItem(tr("Add to Album"), submenu: Menu([MenuItem(tr("New Album…")) { [unowned self] in newAlbum(paths) }] + (library.mine.albums.isEmpty ? [] : [.separator]) + library.mine.albums.map { a in MenuItem(a.name) { [unowned self] in library.add(paths, to: a.id) } })),
            .separator,
            MenuItem(tr("Set Wallpaper"), isEnabled: pictures.count == 1) { [unowned self] in useAsWallpaper() },
            MenuItem(tr("Export…"), isEnabled: !some.isEmpty) { [unowned self] in export(some) },
        ]
    }
    private func mail(_ paths: [String]) {
        guard let app = DesktopEntry.find("org.larkspur.Mail") else { Alert(tr("Mail is not there."), style: .warning).show(on: window); return }
        Launcher.open(app, files: paths)
    }
    func showOnlyItems() -> [MenuItem] {
        let now = ShowOnly(rawValue: PhotoSettings.now.only) ?? .all
        return ShowOnly.allCases.flatMap { o -> [MenuItem] in
            let item = MenuItem(o.title, state: o == now ? .on : .off) { [unowned self] in PhotoSettings.change { $0.only = o.rawValue }; refresh() }
            return o == .all ? [item, .separator] : [item]
        }
    }
    func newSmartAlbum() { SmartAlbumSheet.show(nil, on: window) { [unowned self] album in library.saveSmart(album); show(.smart(album.id)) } }
    func editSmartAlbum(_ id: String) {
        guard let old = library.smartAlbum(id) else { return }
        SmartAlbumSheet.show(old, on: window) { [unowned self] album in library.saveSmart(album); refresh() }
    }
    func toggleSquares() { PhotoSettings.change { $0.squares.toggle() }; grid.refresh() }
    func toggleHidden() { PhotoSettings.change { $0.showsHidden.toggle() }; if place == .hidden { show(.all) } else { refresh() } }

    func useAsWallpaper() { if let p = selected.first { WallpaperSettings.store.change { $0.add(photos: [p.path]) } } }

    // MARK: Menus

    func menu(_ some: [Photo]) -> Menu {
        let paths = some.map(\.path), isLoved = !some.isEmpty && some.allSatisfy { library.isLoved($0.path) }, pictures = some.filter { !$0.isFilm }, isOne = some.count == 1
        var items: [MenuItem] = []
        // What is in the Trash can only come back or go for good.
        if place.isTrash {
            return Menu([MenuItem(tr("Recover")) { [unowned self] in recover(some) }, .separator, MenuItem(tr("Delete Immediately…")) { [unowned self] in deleteForever(some) }])
        }
        if place == .duplicates { let sets = sets(of: some); items += [MenuItem(tr("Merge These Duplicates"), isEnabled: !sets.isEmpty) { [unowned self] in merge(sets) }, .separator] }
        if !isViewing, isOne { items += [MenuItem(tr("Open")) { [unowned self] in if let i = photos.firstIndex(where: { $0.path == paths[0] }) { open(i) } }] }
        items += [MenuItem(tr("Edit"), symbol: .sliders, isEnabled: isOne && !pictures.isEmpty) { [unowned self] in beginEditing() }, .separator,
                  MenuItem(isLoved ? tr("Remove from Favorites") : tr("Add to Favorites"), symbol: .heart) { [unowned self] in library.love(paths, !isLoved) },
                  MenuItem(tr("Add to Album"), submenu: Menu([MenuItem(tr("New Album…")) { [unowned self] in newAlbum(paths) }] + (library.mine.albums.isEmpty ? [] : [.separator])
                      + library.mine.albums.map { a in MenuItem(a.name) { [unowned self] in library.add(paths, to: a.id) } }))]
        let isHidden = !some.isEmpty && some.allSatisfy { library.isHidden($0.path) }
        items += [MenuItem(isHidden ? tr("Unhide") : some.count == 1 ? tr("Hide Photo") : tr("Hide \(count(some))")) { [unowned self] in hide() },
                  MenuItem(tr("Duplicate")) { [unowned self] in duplicate() }, MenuItem(tr("Adjust Date and Time…")) { [unowned self] in adjustTime() }]
        if case .album(let id) = place { items.append(MenuItem(tr("Remove from Album")) { [unowned self] in library.edit(id) { a in a.photos.removeAll(where: paths.contains) } }) }
        items += [.separator, MenuItem(tr("Rotate Left"), isEnabled: !pictures.isEmpty) { [unowned self] in rotate(.left) }, MenuItem(tr("Rotate Right"), isEnabled: !pictures.isEmpty) { [unowned self] in rotate(.right) }]
        if some.contains(where: { library.mine.edits[$0.path] != nil }) { items.append(MenuItem(tr("Back to the Original…")) { [unowned self] in revert() }) }
        items += [.separator, MenuItem(tr("Copy")) { Clipboard.shared.copy(files: paths) }, MenuItem(tr("Share"), submenu: Menu(shareItems(some))), MenuItem(tr("Show in Home")) { FilesApp.show(paths) }]
        return Menu(items + [.separator, MenuItem(tr("Move to Trash")) { [unowned self] in trash(some) }])
    }
    private func menu(of place: Place) -> Menu? {
        let new = [MenuItem(tr("New Album…")) { [unowned self] in newAlbum([]) }, MenuItem(tr("New Smart Album…")) { [unowned self] in newSmartAlbum() }]
        if case .smart(let id) = place, let album = library.smartAlbum(id) {
            return Menu([MenuItem(tr("Edit Smart Album…")) { [unowned self] in editSmartAlbum(id) }, MenuItem(tr("Rename…")) { [unowned self] in
                ask(tr("Rename “\(album.name)”"), album.name, tr("Rename")) { [unowned self] name in var a = album; a.name = name; library.saveSmart(a) } }, .separator,
                MenuItem(tr("Delete Smart Album")) { [unowned self] in library.removeSmart(id) }])
        }
        if place == .deleted { return Menu([MenuItem(tr("Delete All…"), isEnabled: !deleted.isEmpty && self.place == .deleted) { [unowned self] in deleteForever(deleted.map(\.photo)) }]) }
        if place == .hidden { return Menu([MenuItem(tr("Hide the Album Hidden")) { [unowned self] in toggleHidden() }]) }
        guard case .album(let id) = place, let album = library.album(id) else { return Menu(new) }
        let sorts: [(AlbumSort?, String)] = [(nil, tr("Keep Order")), (.oldest, tr("Oldest First")), (.newest, tr("Newest First")), (.title, tr("By Title"))]
        return Menu([MenuItem(tr("Sort"), submenu: Menu(sorts.map { sort, title in MenuItem(title, state: album.sort == sort ? .on : .off) { [unowned self] in library.edit(id) { $0.sort = sort } } })), .separator,
                     MenuItem(tr("Rename…")) { [unowned self] in ask(tr("Rename “\(album.name)”"), album.name, tr("Rename")) { [unowned self] name in library.edit(id) { $0.name = name } } },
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
        switch place {
        case .album(let id): library.edit(id) { $0.photos.removeAll(where: paths.contains) }
        case .loved: library.love(paths, false)
        case .deleted: deleteForever(some)
        default: trash(some)
        }
    }
}

private final class Pages: View {
    private var page: View?
    var badge: DayBadge? { didSet { if let badge { addSubview(badge) } } }
    func show(_ new: View) {
        guard page !== new else { return }
        page?.removeFromSuperview()
        page = new
        addSubview(new)
        if let badge { badge.removeFromSuperview(); addSubview(badge) }
        setNeedsLayout()
    }
    override func layout() {
        page?.frame = bounds
        // Above the photos, and so always last.
        if let badge { if subviews.last !== badge { badge.removeFromSuperview(); addSubview(badge) }; badge.frame = Rect(16, 10, bounds.width - 32, 28) }
    }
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
