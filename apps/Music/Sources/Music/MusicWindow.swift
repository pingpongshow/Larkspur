import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

enum Place: Hashable {
    case recent, artists, albums, songs, genres, loved, list(String), smart(String), folder(String)
    var word: String {
        switch self {
        case .recent: "recent"; case .artists: "artists"; case .albums: "albums"; case .songs: "songs"; case .genres: "genres"; case .loved: "loved"
        case .list(let id): "list " + id; case .smart(let id): "smart " + id; case .folder(let id): "folder " + id
        }
    }
    init(_ word: String) {
        switch word { case "artists": self = .artists; case "albums": self = .albums; case "songs": self = .songs; case "genres": self = .genres; case "loved": self = .loved
        default: self = word.hasPrefix("list ") ? .list(String(word.dropFirst(5))) : word.hasPrefix("smart ") ? .smart(String(word.dropFirst(6))) : word.hasPrefix("folder ") ? .folder(String(word.dropFirst(7))) : .recent }
    }
    var title: String {
        switch self {
        case .recent: tr("Recently Added"); case .artists: tr("Artists"); case .albums: tr("Albums"); case .songs: tr("Songs"); case .genres: tr("Genres"); case .loved: tr("Favorites")
        case .list(let id): Library.shared.playlist(id)?.name ?? tr("Playlist"); case .smart(let id): Library.shared.smart(id)?.name ?? tr("Smart Playlist")
        case .folder(let id): Library.shared.folder(id)?.name ?? tr("Folder")
        }
    }
}

final class MusicWindow {
    private(set) static var current: MusicWindow?
    static func show(token: String? = nil) {
        if current == nil { current = MusicWindow() }
        current!.window.activate(token: token)
    }
    static func setVolume(_ v: Double) { let v = min(max(v, 0), 1); MusicSettings.change { $0.volume = v }; Playback.shared.setVolume(v) }

    let window: Window
    private(set) var place: Place, album: String?
    private let side = SourceList<Place>(), split: SplitView, search = SearchField(tr("Search Music")), backButton: ToolbarButton, pages = Pages()
    private var bar: PlayingBar!, grid: GridView!, songTable: SongList!, albumPage: Headed!, listPage: Headed!, artistPage: ArtistPage!, genrePage: ArtistPage!
    private var shownAlbums: [Album] = [], observations: [Observation] = [], typing: EventLoop.Timer?
    private var library: Library { .shared }

    private init() {
        place = Place(MusicSettings.now.place)
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(pages), length: 200, limits: 160...300)
        split.minimumMain = 480
        side.accessibilityLabel = tr("Library")
        let toggle = ToolbarButton(.sidebar, tr("Sidebar")) {}
        backButton = ToolbarButton(.back, tr("Back")) {}
        window = Window(title: tr("Music"), size: Size(1040, 680), minimumSize: Size(680, 420), toolbar: Toolbar(leading: [toggle, backButton], search: search), isFullHeight: true)
        let commands = Commands(split, self)
        window.content.addSubview(Filling(commands))
        split.setCollapsed(!MusicSettings.now.showsSidebar, animated: false)
        bar = PlayingBar(self)
        pages.bar = bar
        grid = GridView(tileWidth: MusicSettings.now.tile)
        grid.accessibilityLabel = tr("Albums")
        grid.tileHeight = AlbumTile.height
        (grid.gap, grid.margin, grid.opensAtOnce) = (22, 24, true)
        grid.makeTile = { [unowned self] i in AlbumTile(shownAlbums[i]) { [unowned self] in shownAlbums.indices.contains($0) ? shownAlbums[$0] : nil } }
        grid.onOpen = { [unowned self] i in if shownAlbums.indices.contains(i) { open(album: shownAlbums[i].key) } }
        grid.tileMenu = { [unowned self] rows in menu(ofAlbums: rows.filter(shownAlbums.indices.contains).map { shownAlbums[$0] }) }
        grid.files = { [unowned self] rows in rows.filter(shownAlbums.indices.contains).flatMap { shownAlbums[$0].songs.map(\.path) } }
        songTable = SongList(.songs, self)
        songTable.table.showSorting(MusicSettings.now.songSort, ascending: MusicSettings.now.songAscending)
        songTable.table.onSort = { [unowned self] column, up in MusicSettings.change { ($0.songSort, $0.songAscending) = (column, up) }; refresh() }
        albumPage = Headed(.album, self)
        listPage = Headed(.list, self)
        listPage.list.table.onMove = { [unowned self] rows, before in
            guard case .list(let id) = place, search.text.isEmpty else { return }
            let shown = listPage.list.songs.map(\.path)
            library.edit(id) { $0.songs = Self.move(shown, rows, before: before) }
        }
        listPage.list.table.onFiles = { [unowned self] files, before in if case .list(let id) = place { add(files, to: id, at: search.text.isEmpty ? before : nil) } }
        artistPage = ArtistPage(self)
        genrePage = ArtistPage(self, byGenre: true)
        toggle.action = { [unowned self] in toggleSidebar() }
        backButton.action = { [unowned self] in goBack() }
        side.onSelect = { [unowned self] in show($0) }
        side.menuOf = { [unowned self] in menu(of: $0) }
        side.onExpand = { [unowned self] place, open in
            guard case .folder(let id) = place else { return }
            MusicSettings.change { s in s.closedFolders.removeAll { $0 == id }; if !open { s.closedFolders.append(id) } }
            refresh()
        }
        side.takesFiles = { if case .list = $0 { true } else { $0 == .loved } }
        side.onFiles = { [unowned self] place, files in
            switch place { case .list(let id): add(files, to: id, at: nil); case .loved: library.love(files.filter { self.library[$0] != nil }, true); default: break }
        }
        search.onChange = { [unowned self] _ in
            typing?.cancel()
            typing = Application.shared.loop.schedule(after: 0.15) { [unowned self] in album = nil; refresh() }
        }
        search.onClear = { [unowned self] in typing?.cancel(); refresh() }
        search.onEnter = { [unowned self] in typing?.cancel(); refresh(); focusPage() }
        search.onLeave = { [unowned self] in focusPage() }
        observations = [library.observe { [unowned self] in refresh(); Playback.shared.libraryChanged() }, Playback.shared.onChange.add { [unowned self] in playingChanged() },
                        Covers.shared.onLoad.add { [unowned self] in coversCame() }]
        window.onClose = { [unowned self] in typing?.cancel(); Self.current = nil }
        refresh()
        focusPage()
    }
    /// The order after some rows were dropped before another.
    static func move<T>(_ all: [T], _ rows: IndexSet, before: Int) -> [T] {
        all.indices.filter { $0 < before && !rows.contains($0) }.map { all[$0] } + rows.filter(all.indices.contains).map { all[$0] } + all.indices.filter { $0 >= before && !rows.contains($0) }.map { all[$0] }
    }

    // MARK: What is seen

    private var words: [String] { Song.words(search.text) }
    private func filtered(_ songs: [Song]) -> [Song] { let w = words; return w.isEmpty ? songs : songs.filter { $0.matches(w) } }
    private func filtered(_ albums: [Album]) -> [Album] { let w = words; return w.isEmpty ? albums : albums.filter { a in a.songs.contains { $0.matches(w) } } }
    private var emptyWords: String {
        !library.hasLoaded ? "" : !words.isEmpty ? tr("Nothing Found for “\(search.text)”") : library.isScanning && library.songs.isEmpty ? tr("Looking for Music…") : library.songs.isEmpty ? tr("Drop music here, or put it into the folder Music.") : tr("Nothing Here Yet")
    }

    func refresh() {
        if case .list(let id) = place, library.hasLoaded, library.playlist(id) == nil { (place, album) = (.recent, nil) }
        if case .smart(let id) = place, library.hasLoaded, library.smart(id) == nil { (place, album) = (.recent, nil) }
        if case .folder(let id) = place, library.hasLoaded, library.folder(id) == nil { (place, album) = (.recent, nil) }
        if let key = album, library.hasLoaded, !library.albums.contains(where: { $0.key == key }) { album = nil }
        side.groups = [(tr("Library"), [.init(.recent, tr("Recently Added"), .clock), .init(.artists, tr("Artists"), .singer), .init(.albums, tr("Albums"), .record), .init(.songs, tr("Songs"), .note),
                                        .init(.genres, tr("Genres"), .guitar)]),
                       (tr("Playlists"), [.init(.loved, tr("Favorites"), .heart)] + playlistEntries())]
        side.selected = place
        backButton.isEnabled = album != nil
        var title = place.title
        if let key = album, let a = library.albums.first(where: { $0.key == key }) {
            title = a.title
            let about = [a.genre, a.year > 0 ? "\(a.year)" : "", songCount(a.songs.count), lengthInWords(a.duration)].filter { !$0.isEmpty }.joined(separator: " · ")
            albumPage.show(a.title, artist: a.artist, note: about, cover: a.cover, songs: a.songs, empty: "") { [unowned self] in show(artist: a.artist) }
            pages.show(albumPage)
        } else {
            switch place {
            case .recent, .albums:
                let all = place == .recent && words.isEmpty ? Array(library.albums.sorted { ($1.added, $0.key) < ($0.added, $1.key) }.prefix(200)) : Self.sorted(filtered(library.albums), by: place == .recent ? "title" : MusicSettings.now.albumSort)
                // Nothing jumps while more is being found.
                let isSame = all.map(\.key) == shownAlbums.map(\.key) && grid.count == all.count
                shownAlbums = all
                grid.emptyMessage = emptyWords
                if isSame { grid.refresh() } else { grid.show(all.count) }
                pages.show(grid)
            case .artists: artistPage.show(filtered(library.albums), empty: emptyWords); pages.show(artistPage)
            case .genres: genrePage.show(filtered(library.albums), empty: emptyWords); pages.show(genrePage)
            case .smart(let id):
                let some = filtered(library.smart(id).map(library.songs) ?? [])
                listPage.list.playlist = nil
                listPage.show(title, note: about(some), cover: some.first { !$0.cover.isEmpty }?.cover ?? "", symbol: .smartList, songs: some, empty: words.isEmpty ? tr("No songs match the rules of this playlist.") : emptyWords)
                pages.show(listPage)
            case .folder(let id):
                let some = filtered(library.songs(inFolder: id))
                listPage.list.playlist = nil
                listPage.show(title, note: about(some), cover: some.first { !$0.cover.isEmpty }?.cover ?? "", symbol: .folder, songs: some,
                              empty: words.isEmpty ? tr("The songs of the playlists in this folder show here.") : emptyWords)
                pages.show(listPage)
            case .songs: songTable.show(sorted(filtered(library.songs)), empty: emptyWords); pages.show(songTable)
            case .loved:
                let some = filtered(library.loved)
                listPage.list.playlist = nil
                listPage.show(tr("Favorites"), note: about(some), symbol: .heart, songs: some, empty: words.isEmpty ? tr("Press the heart of a song that you like.") : emptyWords)
                pages.show(listPage)
            case .list(let id):
                let some = filtered(library.find(library.playlist(id)?.songs ?? []))
                listPage.list.playlist = id
                listPage.show(title, note: about(some), cover: some.first { !$0.cover.isEmpty }?.cover ?? "", symbol: .note, songs: some, empty: words.isEmpty ? tr("Drag songs here.") : emptyWords)
                pages.show(listPage)
            }
        }
        window.title = title
        bar.update()
        MainMenu.refresh()
    }
    /// Folders, then smart playlists, then the others, each folder with what it holds below it while it is open.
    private func playlistEntries() -> [SourceList<Place>.Entry] {
        let mine = library.mine, closed = Set(MusicSettings.now.closedFolders), known = Set(mine.folders.map(\.id))
        // One in a folder that is gone is at the top.
        func parent(_ f: String?) -> String? { f.flatMap { known.contains($0) ? $0 : nil } }
        var out: [SourceList<Place>.Entry] = [], seen = Set<String>()
        func add(_ folder: String?, _ level: Int) {
            for f in mine.folders.filter({ parent($0.folder) == folder }).sorted(by: { Song.isBefore($0.name, $1.name) }) where seen.insert(f.id).inserted {
                let open = !closed.contains(f.id)
                out.append(.init(.folder(f.id), f.name, .folder, level: level, isExpanded: open))
                if open { add(f.id, level + 1) }
            }
            out += mine.smart.filter { parent($0.folder) == folder }.map { .init(.smart($0.id), $0.name, .smartList, level: level) }
            out += mine.playlists.filter { parent($0.folder) == folder }.map { .init(.list($0.id), $0.name, .list, level: level) }
        }
        add(nil, 0)
        return out
    }
    /// The folder that new playlists go into: the one in view, or that of the playlist in view.
    var folderInView: String? {
        guard album == nil else { return nil }
        switch place {
        case .folder(let id): return id
        case .list(let id): return library.playlist(id)?.folder
        case .smart(let id): return library.smart(id)?.folder
        default: return nil
        }
    }
    /// Albums in the order the View menu asks for.
    static func sorted(_ albums: [Album], by: String) -> [Album] {
        switch by {
        case "artist": albums.sorted { Song.key($0.artist) != Song.key($1.artist) ? Song.isBefore($0.artist, $1.artist) : Album.byYear($0, $1) }
        case "year": albums.sorted { $0.year != $1.year ? $0.year > $1.year : Album.byTitle($0, $1) }
        case "added": albums.sorted { ($1.added, $0.key) < ($0.added, $1.key) }
        default: albums.sorted(by: Album.byTitle)
        }
    }
    func sortAlbums(by: String) { MusicSettings.change { $0.albumSort = by }; refresh() }
    private func about(_ songs: [Song]) -> String { songs.isEmpty ? tr("No songs") : songCount(songs.count) + " · " + lengthInWords(songs.reduce(0) { $0 + $1.duration }) }
    private func sorted(_ songs: [Song]) -> [Song] {
        let up = MusicSettings.now.songAscending
        func text(_ a: String, _ b: String) -> Int { let (x, y) = (Song.sortName(a), Song.sortName(b)); return x.isEmpty != y.isEmpty ? (x.isEmpty ? (up ? 1 : -1) : (up ? -1 : 1)) : x.localizedStandardCompare(y).rawValue }
        func number<T: Comparable>(_ a: T, _ b: T) -> Int { a < b ? -1 : a > b ? 1 : 0 }
        let by: (Song, Song) -> Int = switch MusicSettings.now.songSort {
        case 1: { number($0.duration, $1.duration) }
        case 2: { text($0.artistName, $1.artistName) }
        case 3: { text($0.album, $1.album) }
        case 4: { text($0.genre, $1.genre) }
        case 6: { [library] in number(library.note($0.path).plays, library.note($1.path).plays) }
        default: { text($0.title, $1.title) }
        }
        return songs.sorted { a, b in
            let c = by(a, b)
            if c != 0 { return up ? c < 0 : c > 0 }
            return a.albumKey != b.albumKey ? a.albumKey < b.albumKey : Song.inAlbum(a, b)
        }
    }
    private func playingChanged() { bar.update(); list?.table.reload(); MainMenu.refresh() }
    private func coversCame() {
        if pages.page === grid { grid.refresh() } else if let p = pages.page as? ArtistPage { p.refresh() } else if let p = pages.page as? Headed { p.setNeedsDisplay(); p.list.table.reload() }
        bar.update()
        bar.coverCame()
    }
    /// The songs in view, if it is songs that are.
    private var list: SongList? { (pages.page as? Headed)?.list ?? (pages.page as? SongList) ?? (pages.page as? ArtistPage)?.songs }
    /// The songs that are shown, as a list on paper.
    var printPages: PrintPages {
        let title = window.title.isEmpty ? place.title : window.title, pages = PrintPages(title: title)
        pages.heading(title)
        let songs = songsHere
        if songs.isEmpty { pages.text(tr("No songs"), color: Color(hex: 0x555A62)) }
        for (i, song) in songs.enumerated() {
            let length = Int(song.duration.rounded()), time = song.duration > 0 ? "\(length / 60):" + String(format: "%02d", length % 60) : ""
            let who = [song.artist, song.album].filter { !$0.isEmpty }.joined(separator: " — ")
            pages.field("\(i + 1)", (song.title.isEmpty ? (song.path as NSString).lastPathComponent : song.title) + (time.isEmpty ? "" : "   " + time) + (who.isEmpty ? "" : "\n" + who), font: Font(size: 10), nameWidth: 34)
            pages.space(2)
        }
        return pages
    }
    var songsHere: [Song] { list?.songs ?? (pages.page === grid ? shownAlbums.flatMap(\.songs) : []) }
    var selected: [Song] { list?.selected ?? [] }
    private func focusPage() { if let list { list.table.focus() } else { grid.focus() } }

    func show(_ new: Place) {
        typing?.cancel()
        (place, album, search.text) = (new, nil, "")
        MusicSettings.change { $0.place = new.word }
        refresh()
        if new == .recent || new == .albums { grid.scrollToStart() }
    }
    func open(album key: String) { typing?.cancel(); album = key; refresh(); albumPage.list.table.focus() }
    func goBack() { guard album != nil else { return }; album = nil; refresh(); focusPage() }
    func show(artist: String) { show(.artists); artistPage.pick(artist) }
    func revealPlaying() {
        guard let s = Playback.shared.song, library[s.path] != nil else { return }
        search.text = ""
        open(album: s.albumKey)
        albumPage.list.reveal(s.path)
    }
    func reveal(_ song: Song) { search.text = ""; open(album: song.albumKey); albumPage.list.reveal(song.path) }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed); MusicSettings.change { $0.showsSidebar = !split.isCollapsed } }
    func editSearch() { search.edit() }
    func showQueue() { bar.showQueue() }
    func playPlace() { let some = selected.isEmpty ? songsHere : selected; Playback.shared.play(some, at: MusicSettings.now.shuffles ? nil : 0) }
    var tile: Double { get { grid.tileWidth } set { grid.tileWidth = min(max(newValue, 110), 280); MusicSettings.change { $0.tile = grid.tileWidth } } }

    // MARK: Menus

    func menu(_ songs: [Song], in list: SongList) -> Menu {
        let p = Playback.shared, known = songs.filter { library[$0.path] != nil }, loved = !known.isEmpty && known.allSatisfy { library.note($0.path).isLoved }, one = songs.count == 1 ? songs.first : nil
        var items = [MenuItem(tr("Play"), symbol: .play) { p.play(songs, at: 0) }, MenuItem(tr("Play Next")) { p.playNext(songs) }, MenuItem(tr("Play Later")) { p.playLater(songs) }, .separator,
                     MenuItem(loved ? tr("Remove from Favorites") : tr("Add to Favorites"), symbol: .heart, isEnabled: !known.isEmpty) { [unowned self] in library.love(known.map(\.path), !loved) },
                     MenuItem(tr("Add to Playlist"), submenu: addMenu(known))]
        if let id = list.playlist {
            items.append(MenuItem(tr("Remove from Playlist")) { [unowned self] in removeSelected(from: id) })
        }
        items.append(.separator)
        if let one, pages.page !== albumPage { items.append(MenuItem(tr("Go to Album")) { [unowned self] in reveal(one) }) }
        if let one { items.append(MenuItem(tr("Go to Artist")) { [unowned self] in show(artist: one.owner) }) }
        return Menu(items + [MenuItem(tr("Edit Names…"), isEnabled: !known.isEmpty) { [unowned self] in EditSheet.show(known, self) }, MenuItem(tr("Show in Home")) { FilesApp.show(songs.map(\.path)) }, .separator,
                             MenuItem(tr("Move to Trash"), isEnabled: !known.isEmpty) { [unowned self] in trash(known) }])
    }
    private func addMenu(_ songs: [Song]) -> Menu {
        let paths = songs.map(\.path)
        return Menu([MenuItem(tr("New Playlist…")) { [unowned self] in newPlaylist(paths) }] + (library.mine.playlists.isEmpty ? [] : [.separator])
            + library.mine.playlists.map { list in MenuItem(list.name) { [unowned self] in library.edit(list.id) { $0.songs += paths } } })
    }
    func menu(ofAlbums albums: [Album]) -> Menu? {
        guard !albums.isEmpty else { return nil }
        let songs = albums.flatMap(\.songs), p = Playback.shared
        return Menu([MenuItem(tr("Play"), symbol: .play) { p.play(songs, at: 0, shuffled: false) }, MenuItem(tr("Shuffle"), symbol: .shuffle) { p.play(songs, shuffled: true) },
                     MenuItem(tr("Play Next")) { p.playNext(songs) }, MenuItem(tr("Play Later")) { p.playLater(songs) }, .separator,
                     MenuItem(tr("Add to Playlist"), submenu: addMenu(songs)), MenuItem(tr("Edit Names…")) { [unowned self] in EditSheet.show(songs, self) },
                     MenuItem(tr("Show in Home")) { FilesApp.show(songs.map(\.path)) }, .separator, MenuItem(tr("Move to Trash")) { [unowned self] in trash(songs) }])
    }
    func headMenu(_ list: SongList) -> Menu {
        if let id = list.playlist { return menu(of: .list(id)) ?? Menu([]) }
        if list === albumPage.list, let key = album, let a = library.albums.first(where: { $0.key == key }) { return menu(ofAlbums: [a])! }
        let songs = list.songs
        return Menu([MenuItem(tr("Play Next"), isEnabled: !songs.isEmpty) { Playback.shared.playNext(songs) }, MenuItem(tr("Play Later"), isEnabled: !songs.isEmpty) { Playback.shared.playLater(songs) }])
    }
    private func menu(of place: Place) -> Menu? {
        if case .folder(let id) = place, let folder = library.folder(id) {
            let songs = library.songs(inFolder: id), p = Playback.shared
            return Menu([MenuItem(tr("Play"), isEnabled: !songs.isEmpty) { p.play(songs, at: 0, shuffled: false) }, MenuItem(tr("Shuffle"), isEnabled: !songs.isEmpty) { p.play(songs, shuffled: true) },
                         MenuItem(tr("Play Next"), isEnabled: !songs.isEmpty) { p.playNext(songs) }, .separator,
                         MenuItem(tr("New Playlist…")) { [unowned self] in newPlaylist([], in: id) },
                         MenuItem(tr("New Playlist Folder")) { [unowned self] in newFolder(in: id) }, .separator,
                         MenuItem(tr("Rename…")) { [unowned self] in ask(tr("Rename “\(folder.name)”"), folder.name, tr("Rename")) { [unowned self] name in library.renameFolder(id, name) } },
                         moveMenu(id), .separator,
                         MenuItem(tr("Delete Folder…")) { [unowned self] in deleteFolder(id) }])
        }
        if case .smart(let id) = place, let smart = library.smart(id) {
            let songs = library.songs(of: smart), p = Playback.shared
            return Menu([MenuItem(tr("Play"), isEnabled: !songs.isEmpty) { p.play(songs, at: 0, shuffled: false) }, MenuItem(tr("Shuffle"), isEnabled: !songs.isEmpty) { p.play(songs, shuffled: true) },
                         MenuItem(tr("Play Next"), isEnabled: !songs.isEmpty) { p.playNext(songs) }, .separator,
                         MenuItem(tr("Edit Smart Playlist…")) { [unowned self] in editSmart(id) },
                         MenuItem(tr("Duplicate")) { [unowned self] in var copy = smart; copy.id = UUID().uuidString; copy.name = tr("\(smart.name) copy"); library.saveSmart(copy); show(.smart(copy.id)) },
                         MenuItem(tr("Export…"), isEnabled: !songs.isEmpty) { [unowned self] in exportPlaylist(id) }, moveMenu(id), .separator,
                         MenuItem(tr("Delete Playlist…")) { [unowned self] in delete(id) }])
        }
        guard case .list(let id) = place, let list = library.playlist(id) else {
            return Menu([MenuItem(tr("New Playlist…")) { [unowned self] in newPlaylist([]) }, MenuItem(tr("New Playlist Folder")) { [unowned self] in newFolder() }])
        }
        let songs = library.find(list.songs), p = Playback.shared
        return Menu([MenuItem(tr("Play"), isEnabled: !songs.isEmpty) { p.play(songs, at: 0, shuffled: false) }, MenuItem(tr("Shuffle"), isEnabled: !songs.isEmpty) { p.play(songs, shuffled: true) },
                     MenuItem(tr("Play Next"), isEnabled: !songs.isEmpty) { p.playNext(songs) }, .separator,
                     MenuItem(tr("Rename…")) { [unowned self] in ask(tr("Rename “\(list.name)”"), list.name, tr("Rename")) { [unowned self] name in library.edit(id) { $0.name = name } } },
                     MenuItem(tr("Duplicate")) { [unowned self] in show(.list(library.makePlaylist(tr("\(list.name) copy"), list.songs, in: list.folder))) },
                     MenuItem(tr("Export…"), isEnabled: !songs.isEmpty) { [unowned self] in exportPlaylist(id) }, moveMenu(id), .separator,
                     MenuItem(tr("Delete Playlist…")) { [unowned self] in delete(id) }])
    }

    // MARK: Changing

    private func ask(_ title: String, _ text: String, _ button: String, _ done: @escaping (String) -> Void) {
        let field = TextField(text, placeholder: tr("Name")), alert = Alert(title)
        field.accessibilityLabel = tr("Name")
        alert.extra = field
        alert.button(button) { let name = field.text.trimmingCharacters(in: .whitespaces); if !name.isEmpty { done(String(name.prefix(200))) } }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        alert.setReady(!text.isEmpty)
    }
    /// As in Apple Music, a new playlist goes into the folder that is chosen.
    func newPlaylist(_ songs: [String], in folder: String? = nil) {
        let folder = folder ?? folderInView
        ask(tr("New Playlist"), "", tr("Create")) { [unowned self] name in show(.list(library.makePlaylist(name, songs, in: folder))) }
    }
    func newFolder(in parent: String? = nil) {
        let parent = parent ?? folderInView
        ask(tr("New Playlist Folder"), tr("untitled folder"), tr("Create")) { [unowned self] name in
            let id = library.makeFolder(name, in: parent)
            if let parent { MusicSettings.change { $0.closedFolders.removeAll { $0 == parent } } }
            show(.folder(id))
        }
    }
    /// Where a playlist or folder can go: the top, or any folder that is not in it.
    private func moveMenu(_ id: String) -> MenuItem {
        let inside = library.folders(within: id)
        let now = library.playlist(id)?.folder ?? library.smart(id)?.folder ?? library.folder(id)?.folder
        let folders = library.mine.folders.filter { !inside.contains($0.id) }.sorted { Song.isBefore($0.name, $1.name) }
        let items = [MenuItem(tr("Playlists", context: "top level"), state: now == nil ? .on : .off) { [unowned self] in library.move(id, into: nil) }]
            + (folders.isEmpty ? [] : [.separator]) + folders.map { f in MenuItem(f.name, state: now == f.id ? .on : .off) { [unowned self] in library.move(id, into: f.id) } }
        return MenuItem(tr("Move to Folder"), submenu: Menu(items))
    }
    func deleteFolder(_ id: String) {
        guard let folder = library.folder(id) else { return }
        let n = library.count(inFolder: id)
        Alert(tr("Delete the folder “\(folder.name)”?"), message: n == 0 ? tr("The folder is empty.") : tr("The playlists and folders in it are deleted too. The songs stay in the library."), style: .warning)
            .button(tr("Delete"), role: .destructive) { [unowned self] in library.removeFolder(id) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func newSmartPlaylist() {
        let folder = folderInView
        SmartPlaylistSheet.show(nil, on: window) { [unowned self] list in var list = list; list.folder = folder; library.saveSmart(list); show(.smart(list.id)) }
    }
    func editSmart(_ id: String) { if let old = library.smart(id) { SmartPlaylistSheet.show(old, on: window) { [unowned self] in library.saveSmart($0); refresh() } } }
    func delete(_ id: String) {
        if let smart = library.smart(id) {
            Alert(tr("Delete “\(smart.name)”?"), message: tr("The songs in it stay in the library."), style: .warning).button(tr("Delete"), role: .destructive) { [unowned self] in library.removeSmart(id) }.button(tr("Cancel"), role: .cancel).show(on: window)
            return
        }
        guard let list = library.playlist(id) else { return }
        Alert(tr("Delete “\(list.name)”?"), message: tr("The songs in it stay in the library."), style: .warning).button(tr("Delete"), role: .destructive) { [unowned self] in library.removePlaylist(id) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    private func removeSelected(from id: String) {
        // Those that are selected, by place, as a song can be in it twice.
        guard let list, list.playlist == id else { return }
        let rows = list.table.selectedRows
        if words.isEmpty, list.songs.count == library.playlist(id)?.songs.count { library.edit(id) { $0.songs = $0.songs.enumerated().filter { !rows.contains($0.offset) }.map(\.element) } }
        else { let gone = Set(list.selected.map(\.path)); library.edit(id) { $0.songs.removeAll(where: gone.contains) } }
    }
    private func add(_ files: [String], to id: String, at index: Int?) {
        let known = files.filter { library[$0] != nil }, new = files.filter { library[$0] == nil }
        func put(_ paths: [String]) { library.edit(id) { $0.songs.insert(contentsOf: paths, at: min(index ?? .max, $0.songs.count)) } }
        if !known.isEmpty { put(known) }
        if !new.isEmpty { library.add(new) { [weak self] added, problem in put(added.filter { MediaFile.sounds.contains(($0 as NSString).pathExtension.lowercased()) }); self?.tell(problem) } }
    }
    private func tell(_ problem: String?) { if let problem { Alert(tr("Not everything was added."), message: problem, style: .warning).show(on: window) } }
    func add(_ files: [String]) { library.add(files) { [weak self] _, problem in self?.tell(problem) } }
    func askToAdd() { FileDialog.open(tr("Add to Library"), kinds: tr("Music"), endings: MediaFile.sounds.sorted(), on: window) { [weak self] in self?.add($0) } }
    func trash(_ songs: [Song]) {
        Alert(songs.count == 1 ? tr("Move “\(songs[0].title)” to the Trash?") : tr("Move \(songs.count) songs to the Trash?", one: "Move \(songs.count) song to the Trash?", count: songs.count), message: tr("The files leave the library. They can be put back from the Trash."), style: .warning)
            .button(tr("Move to Trash"), role: .destructive) { [unowned self] in
                let paths = songs.map(\.path), window = window
                Application.shared.loop.inBackground({ paths.filter { Trash.move($0) == nil } }) { left in
                    Library.shared.look()
                    if let first = left.first { Alert(left.count == 1 ? tr("“\((first as NSString).lastPathComponent)” could not be moved to the Trash.") : tr("\(left.count) songs could not be moved to the Trash.", one: "\(left.count) song could not be moved to the Trash.", count: left.count), message: tr("You may not be allowed to change the folder they are in."), style: .warning).show(on: window) }
                }
            }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func delete() {
        let some = selected
        guard let list, !some.isEmpty else { return }
        if let id = list.playlist { removeSelected(from: id) } else if place == .loved, album == nil { library.love(some.map(\.path), false) } else { trash(some.filter { library[$0.path] != nil }) }
    }
    func importPlaylist() {
        FileDialog.open(tr("Import Playlist"), kinds: tr("Playlists"), endings: ["m3u", "m3u8"], on: window) { [weak self] in self?.readPlaylists($0) }
    }
    func readPlaylists(_ files: [String]) {
        for file in files {
            guard let data = FileManager.default.contents(atPath: file) else { continue }
            let all = M3U.read(data, in: (file as NSString).deletingLastPathComponent), known = all.filter { library[$0] != nil }, name = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
            let id = library.makePlaylist(name, known)
            show(.list(id))
            if known.count < all.count { Alert(tr("\(all.count - known.count) songs of “\(name)” are not in the library.", one: "\(all.count - known.count) song of “\(name)” is not in the library.", count: all.count - known.count), message: tr("Add their files to the library, and import the playlist again.")).show(on: window) }
        }
    }
    func exportPlaylist(_ id: String) {
        let smart = library.smart(id)
        guard let name = smart?.name ?? library.playlist(id)?.name else { return }
        FileDialog.save(tr("Export Playlist"), name: name.replacingOccurrences(of: "/", with: "-") + ".m3u8", in: Library.folders[0], on: window) { [weak self] in
            guard let self, let out = $0?.files.first else { return }
            let songs = smart.map(library.songs) ?? library.find(library.playlist(id)?.songs ?? [])
            do { try SafeFile.write(Data(M3U.write(songs, in: (out as NSString).deletingLastPathComponent).utf8), to: out) }
            catch let p as SafeFile.Problem { Alert(p.title, message: p.message, style: .warning).show(on: window) } catch {}
        }
    }
    var playlistInView: String? { if album != nil { nil } else if case .list(let id) = place { id } else if case .smart(let id) = place { id } else { nil } }
    /// The folder in view itself, for the menu bar.
    var shownFolder: String? { if album == nil, case .folder(let id) = place { id } else { nil } }
    var smartInView: String? { if album == nil, case .smart(let id) = place { id } else { nil } }
    func showLyrics() { bar.showLyrics() }
}

/// One page, with what plays below it.
private final class Pages: View {
    private(set) var page: View?
    var bar: PlayingBar? { didSet { if let bar { addSubview(bar) } } }
    func show(_ new: View) {
        guard page !== new else { return }
        page?.removeFromSuperview()
        page = new
        addSubview(new)
        setNeedsLayout()
    }
    override func layout() {
        let h = PlayingBar.height
        page?.frame = Rect(0, 0, bounds.width, max(0, bounds.height - h))
        bar?.frame = Rect(0, max(0, bounds.height - h), bounds.width, h)
    }
}

/// Artists at the side, and the albums and songs of one of them.
final class ArtistPage: View {
    let songs: SongList
    private let names: TableView, split: SplitView
    private var artists: [String] = [], albums: [String: [Album]] = [:], chosen = ""
    private let byGenre: Bool
    init(_ owner: MusicWindow, byGenre: Bool = false) {
        self.byGenre = byGenre
        var one: (Int) -> String = { _ in "" }, cover: (Int) -> String = { _ in "" }
        let column = TableColumn("", isFlexible: true) { one($0) }
        column.picture = { row, pixels in Covers.shared.image(cover(row), pixels) }
        column.pictureSize = 30
        names = TableView([column], style: .inset, rowHeight: 40, showsHeader: false)
        names.accessibilityLabel = byGenre ? tr("Genres") : tr("Artists")
        songs = SongList(.list, owner)
        split = SplitView(side: names, main: songs, length: 210, limits: 150...320, canCollapse: false)
        split.minimumMain = 320
        super.init()
        one = { [unowned self] in artists.indices.contains($0) ? artists[$0] : "" }
        cover = { [unowned self] in artists.indices.contains($0) ? albums[Song.key(artists[$0])]?.first { !$0.cover.isEmpty }?.cover ?? "" : "" }
        names.onSelect = { [unowned self] in if let i = $0.first, artists.indices.contains(i) { chosen = artists[i]; showSongs() } }
        names.onOpen = { [unowned self] _ in Playback.shared.play(songs.songs, at: 0) }
        addSubview(split)
    }
    override func layout() { split.frame = bounds }
    private var empty = ""
    func show(_ all: [Album], empty: String) {
        self.empty = empty
        let name: (Album) -> String = byGenre ? { $0.genre.isEmpty ? tr("Other", context: "genre") : $0.genre } : { $0.artist }
        albums = Dictionary(grouping: all) { Song.key(name($0)) }.mapValues { $0.sorted(by: byGenre ? Album.byTitle : Album.byYear) }
        artists = albums.values.map { name($0[0]) }.sorted(by: Song.isBefore)
        if !artists.contains(where: { Song.key($0) == Song.key(chosen) }) { chosen = artists.first ?? "" }
        names.refresh(count: artists.count, selected: row.map { [$0] } ?? [])
        names.reload()
        showSongs()
    }
    private var row: Int? { artists.firstIndex { Song.key($0) == Song.key(chosen) } }
    private func showSongs() { songs.show(albums[Song.key(chosen)]?.flatMap(\.songs) ?? [], empty: empty) }
    func pick(_ artist: String) {
        chosen = artist
        names.refresh(count: artists.count, selected: row.map { [$0] } ?? [])
        if let row { Application.shared.loop.schedule(after: 0.05) { [weak self] in self?.names.scrollToRow(row) } }
        showSongs()
    }
    func refresh() { names.reload(); songs.table.reload() }
}

/// Has what the Edit menu does wherever no text is, and takes files.
private final class Commands: View {
    private unowned let owner: MusicWindow
    private let inner: View
    init(_ inner: View, _ owner: MusicWindow) { (self.inner, self.owner) = (inner, owner); super.init(); addSubview(inner) }
    override func layout() { inner.frame = bounds }
    override func canPerform(_ command: EditCommand) -> Bool { command == .delete && !owner.selected.isEmpty }
    override func perform(_ command: EditCommand) { if command == .delete { owner.delete() } }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .space: Playback.shared.toggle()
        case .deleteBackward, .deleteForward: owner.delete()
        case .escape where owner.album != nil: owner.goBack()
        default: return false
        }
        return true
    }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) {
        let lists = files.filter { ["m3u", "m3u8"].contains(($0 as NSString).pathExtension.lowercased()) }, rest = files.filter { !lists.contains($0) }
        if !lists.isEmpty { owner.readPlaylists(lists) }
        if !rest.isEmpty { owner.add(rest) }
    }
}
