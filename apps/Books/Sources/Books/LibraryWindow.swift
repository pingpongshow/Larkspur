import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

extension Symbol {
    static let book = Symbol(path: "M10 5.5 C8.4 4.2 6 3.8 3 4 V15 C6 14.8 8.4 15.2 10 16.5 C11.6 15.2 14 14.8 17 15 V4 C14 3.8 11.6 4.2 10 5.5 Z M10 5.5 V16.5")
    static let bookmark = Symbol(path: "M6 3.5 H14 V16.5 L10 13 L6 16.5 Z")
    static let letters = Symbol(path: "M2.5 15 L6.5 5 L10.5 15 M3.9 11.6 H9.1 M17 9.5 V15 M17 12.2 A2.6 2.8 0 1 1 11.8 12.2 A2.6 2.8 0 1 1 17 12.2")
    static let done = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M6.8 10.2 L9.2 12.6 L13.4 7.8")
    static let stack = Symbol(path: "M10 3.5 L17 7 L10 10.5 L3 7 Z M3 10 L10 13.5 L17 10 M3 13 L10 16.5 L17 13")
}

enum Place: Hashable {
    case home, all, want, finished, epub, pdf, collection(String)
    var word: String { switch self { case .home: "home"; case .all: "all"; case .want: "want"; case .finished: "finished"; case .epub: "epub"; case .pdf: "pdf"; case .collection(let id): "collection " + id } }
    init(_ w: String) {
        switch w {
        // Reading Now became Home.
        case "home", "reading": self = .home
        case "want": self = .want; case "finished": self = .finished; case "epub": self = .epub; case "pdf": self = .pdf
        default: self = w.hasPrefix("collection ") ? .collection(String(w.dropFirst(11))) : .all
        }
    }
    var title: String { switch self { case .home: tr("Home"); case .all: tr("All", context: "books"); case .want: tr("Want to Read"); case .finished: tr("Finished"); case .epub: tr("Books"); case .pdf: tr("PDFs"); case .collection(let id): Shelf.shared.collection(id)?.name ?? tr("Collection") } }
}

/// A book as it stands on the shelf.
final class BookTile: GridTile {
    private var book: Book
    private let find: (Int) -> Book?
    private let cover = CoverArt()
    private var name = CachedText(), author = CachedText()
    init(_ b: Book, _ find: @escaping (Int) -> Book?) { (book, self.find) = (b, find); super.init() }
    override func refresh() { if let new = find(index) { book = new }; setNeedsDisplay() }
    override var label: String { book.title }
    private var reading: Reading { Shelf.shared.reading(book.path) }
    override var note: String { [book.author, reading.isFinished ? tr("finished") : reading.opened > 0 ? tr("\(Int(reading.progress * 100)) percent read") : "", book.trouble == nil ? "" : tr("can’t be read")].filter { !$0.isEmpty }.joined(separator: ", ") }
    static func height(_ w: Double) -> Double { (w * 1.5).rounded() + 40 }

    override func draw(_ canvas: Canvas) {
        let r = cover.draw(book, in: Rect(0, 0, bounds.width, bounds.height - 40), canvas)
        if isSelected || hasRing { canvas.stroke(r.insetBy(-3), radius: 6, width: 3, theme.accent.opacity(isSelected ? 1 : 0.6)) }
        name.draw(book.title, in: Rect(0, bounds.height - 35, bounds.width, 17), font: Font(size: 12.5, weight: 550), color: theme.text, alignment: .center, on: canvas)
        author.draw(book.author, in: Rect(0, bounds.height - 18, bounds.width, 15), font: Font(size: 11.5), color: theme.secondaryText, alignment: .center, on: canvas)
    }
}

/// The cover of a book, its own picture or a plain one in a colour of its
/// own, with how far it was read.
final class CoverArt {
    private var title: (String, Double, TextLayout)?, author = CachedText(), share = CachedText()
    /// Where the cover is.
    @discardableResult func draw(_ book: Book, in room: Rect, _ canvas: Canvas, showsProgress: Bool = true) -> Rect {
        var r = room
        if let p = Shelf.shared.picture(book) {
            let f = min(room.width / Double(p.width), room.height / Double(p.height)), w = (Double(p.width) * f).rounded(), h = (Double(p.height) * f).rounded()
            r = Rect(room.x + ((room.width - w) / 2).rounded(), room.y + room.height - h, w, h)
            canvas.shadow(r.offsetBy(0, 2), radius: 3, blur: 8, Color(0, 0, 0, 0.3))
            canvas.draw(p, in: r, radius: 3)
        } else {
            // One without a picture gets a plain cover in a colour of its own.
            r = Rect(room.x + (room.width * 0.02).rounded(), room.y, (room.width * 0.96).rounded(), room.height)
            let colors: [(UInt32, UInt32)] = [(0x4B6CB7, 0x2A3F73), (0x9B5A4A, 0x5E2F26), (0x4D8A6A, 0x27503B), (0x7B5EA7, 0x47326B), (0xB0863E, 0x6C4E1C), (0x4A7F95, 0x264756)]
            let c = colors[Int(book.title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffffff }) % colors.count], white = Color(1, 1, 1)
            canvas.shadow(r.offsetBy(0, 2), radius: 3, blur: 8, Color(0, 0, 0, 0.3))
            canvas.clipped(to: r, radius: 3) { canvas.fill(r, from: Color(hex: c.0), to: Color(hex: c.1)); canvas.fill(Rect(r.x + 5, r.y, 1.5, r.height), Color(0, 0, 0, 0.22)) }
            let w = r.width - 32, size = max(11, r.width / 10)
            if title?.0 != book.title || title?.1 != w { title = (book.title, w, TextLayout(book.title, font: Font(size: size, weight: 650, family: "Noto Serif"), color: white, alignment: .center, maxLines: 5, maxWidth: w)) }
            canvas.draw(title!.2, at: Point(r.x + 18, r.y + r.height * 0.16))
            author.draw(book.author, in: Rect(r.x + 18, r.y + r.height * 0.82, w, 18), font: Font(size: max(10, size * 0.72)), color: white.opacity(0.85), alignment: .center, on: canvas)
        }
        let read = Shelf.shared.reading(book.path)
        if showsProgress, read.progress > 0 || read.isFinished {
            let at = Rect(r.x + r.width - 46, r.y + r.height - 25, 40, 19)
            canvas.fill(at, radius: 9.5, Color(0, 0, 0, 0.62))
            if read.isFinished { canvas.draw(.check, in: at, size: 14, Color(1, 1, 1)) }
            else { share.draw("\(Int(read.progress * 100)) %", in: at, font: Font(size: 11, weight: 600), color: Color(1, 1, 1), alignment: .center, on: canvas) }
        }
        if book.trouble != nil {
            canvas.fill(Rect(r.x + 8, r.y + 8, 26, 26), radius: 13, Color(0, 0, 0, 0.62))
            canvas.draw(book.trouble == "protected" ? .lock : .warning, in: Rect(r.x + 8, r.y + 8, 26, 26), size: 16, Color(1, 1, 1))
        }
        return r
    }
}

final class LibraryWindow {
    private(set) static var current: LibraryWindow?
    static func show(token: String? = nil) {
        if current == nil { current = LibraryWindow() }
        current!.window.activate(token: token)
    }
    let window: Window
    private(set) var place: Place
    private(set) var books: [Book] = [] { didSet { shown.books = books } }
    /// What the list's columns read from.
    private final class Shown { var books: [Book] = [] }
    private let shown = Shown()
    private let side = SourceList<Place>(), split: SplitView, search = SearchField(tr("Search")), grid: GridView, table: TableView, home = HomePage(), homeScroll: ScrollView
    private let pane: DropPane, plus: ToolbarButton, options: ToolbarButton
    private var observation: Observation?, settings: Observation?
    private var shelf: Shelf { .shared }
    private var isList: Bool { BookSettings.now.isList }

    private init() {
        let now = BookSettings.now
        place = Place(now.place)
        grid = GridView(tileWidth: now.tile)
        table = TableView(Self.columns(shown), style: .plain, rowHeight: 40)
        homeScroll = ScrollView(home)
        pane = DropPane([grid, table, homeScroll])
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(pane), length: 200, limits: 160...300)
        split.minimumMain = 420
        side.accessibilityLabel = tr("Library")
        let toggle = ToolbarButton(.sidebar, tr("Sidebar")) {}
        plus = ToolbarButton(.plus, tr("Add Books")) {}
        options = ToolbarButton(.more, tr("View Options")) {}
        options.hasMenuIndicator = true
        window = Window(title: tr("Books"), size: Size(1040, 700), minimumSize: Size(640, 440), toolbar: Toolbar(leading: [toggle], trailing: [ToolbarCapsule([options, plus])], search: search), isFullHeight: true)
        window.content.addSubview(Filling(split))
        split.setCollapsed(!now.showsSidebar, animated: false)
        pane.onFiles = { [unowned self] in add($0) }
        grid.accessibilityLabel = tr("Books")
        (grid.gap, grid.margin) = (26, 28)
        grid.tileHeight = BookTile.height
        grid.allowsMultipleSelection = true
        grid.makeTile = { [unowned self] i in BookTile(books[i]) { [unowned self] in books.indices.contains($0) ? books[$0] : nil } }
        grid.onOpen = { [unowned self] in if books.indices.contains($0) { BookWindow.open(books[$0]) } }
        grid.onSelect = { _ in MainMenu.refresh() }
        grid.files = { [unowned self] in some($0).map(\.path) }
        grid.tileMenu = { [unowned self] rows in rows.isEmpty ? nil : menu(some(rows)) }
        table.accessibilityLabel = tr("Books")
        table.allowsMultipleSelection = true
        table.onOpen = { [unowned self] in if books.indices.contains($0) { BookWindow.open(books[$0]) } }
        table.onSelect = { _ in MainMenu.refresh() }
        table.files = { [unowned self] in some($0).map(\.path) }
        table.rowMenu = { [unowned self] rows in rows.isEmpty ? nil : menu(some(rows)) }
        table.onSort = { [unowned self] column, _ in
            let names = ["title", "author", "opened", "opened", "added"]
            if names.indices.contains(column) { sort(names[column]) }
        }
        home.onOpen = { BookWindow.open($0) }
        home.menuOf = { [unowned self] in menu($0) }
        toggle.action = { [unowned self] in toggleSidebar() }
        plus.action = { [unowned self] in askToAdd() }
        options.menuOnPress = { [unowned self] in viewMenu() }
        side.onSelect = { [unowned self] in show($0) }
        side.menuOf = { [unowned self] in if case .collection(let id) = $0 { return Menu([MenuItem(tr("Rename…")) { [unowned self] in rename(id) }, MenuItem(tr("Delete Collection")) { [unowned self] in remove(id) }]) }; return nil }
        side.takesFiles = { if case .collection = $0 { true } else if $0 == .want || $0 == .finished { true } else { false } }
        side.onFiles = { [unowned self] p, files in
            switch p {
            case .collection(let id): add(files, to: id)
            case .want: for f in files where shelf[f] != nil { shelf.edit(f) { $0.wantsToRead = true } }
            case .finished: for f in files where shelf[f] != nil { shelf.edit(f) { $0.isFinished = true } }
            default: break
            }
        }
        search.onChange = { [unowned self] _ in if place == .home, !search.text.isEmpty { (place, side.selected) = (.all, .all) }; refresh() }
        search.onClear = { [unowned self] in refresh() }
        search.onEnter = { [unowned self] in focusBooks() }
        search.onLeave = { [unowned self] in focusBooks() }
        observation = shelf.observe { [unowned self] in refresh() }
        window.onClose = { Self.current = nil }
        refresh()
        focusBooks()
    }
    private func focusBooks() { if place == .home { window.focus(homeScroll) } else if isList { window.focus(table) } else { grid.focus() } }
    /// The columns of the list.
    private static func columns(_ shown: Shown) -> [TableColumn] {
        let shelf = Shelf.shared, f = DateFormatter()
        (f.dateStyle, f.timeStyle) = (.medium, .none)
        func book(_ i: Int) -> Book? { shown.books.indices.contains(i) ? shown.books[i] : nil }
        let title = TableColumn(tr("Title"), width: 300, isFlexible: true, canSort: true) { book($0)?.title ?? "" }
        title.picture = { i, _ in book(i).flatMap { shelf.picture($0) } }
        title.pictureSize = 30
        return [title,
                TableColumn(tr("Author"), width: 180, canSort: true) { book($0)?.author ?? "" },
                TableColumn(tr("Progress"), width: 110) { i in
                    guard let b = book(i) else { return "" }
                    let r = shelf.reading(b.path)
                    return r.isFinished ? tr("Finished") : r.progress > 0 ? "\(Int(r.progress * 100)) %" : r.wantsToRead ? tr("Want to Read") : tr("New")
                },
                TableColumn(tr("Kind"), width: 70) { book($0).map { $0.isPDF ? "PDF" : "EPUB" } ?? "" },
                TableColumn(tr("Date Added"), width: 120, canSort: true) { book($0).map { f.string(from: Date(timeIntervalSince1970: $0.added)) } ?? "" }]
    }
    /// View Options: how the books are shown and in what order.
    func viewMenu() -> Menu {
        let list = isList, here = LibraryWindow.current
        return Menu([MenuItem(tr("View as Grid"), state: list ? .off : .on) { here?.showAsList(false) }, MenuItem(tr("View as List"), state: list ? .on : .off) { here?.showAsList(true) }, .separator]
            + LibraryWindow.orders.map { o in MenuItem(o.title, state: BookSettings.now.order == o.name ? .on : .off) { here?.sort(o.name) } }
            + [.separator, MenuItem(BookSettings.now.goals.isOn ? tr("Turn Off Reading Goals") : tr("Turn On Reading Goals")) { BookSettings.change { $0.goals.isOn.toggle() }; here?.refresh() }])
    }
    func showAsList(_ on: Bool) { BookSettings.change { $0.isList = on }; refresh(); focusBooks() }
    static let orders = [(name: "opened", title: tr("Recent")), (name: "title", title: tr("Title")), (name: "author", title: tr("Author")), (name: "added", title: tr("Date Added"))]

    private func some(_ rows: IndexSet) -> [Book] { rows.filter(books.indices.contains).map { books[$0] } }
    var selected: [Book] { place == .home ? [] : some(isList ? table.selectedRows : grid.selected) }
    func refresh() {
        if case .collection(let id) = place, shelf.hasLoaded, shelf.collection(id) == nil { place = .all }
        let all = shelf.books, words = Book.fold(search.text).split(whereSeparator: \.isWhitespace)
        side.groups = [("", [.init(.home, tr("Home"), .home)]),
                       (tr("Library"), [.init(.all, tr("All", context: "books"), .stack), .init(.want, tr("Want to Read"), .bookmark), .init(.finished, tr("Finished"), .done), .init(.epub, tr("Books"), .book)] + (all.contains(where: \.isPDF) ? [.init(.pdf, tr("PDFs"), .document)] : [])),
                       (tr("My Collections"), shelf.mine.collections.map { .init(.collection($0.id), $0.name, .list) })]
        side.selected = place
        let isHome = place == .home
        homeScroll.isHidden = !isHome
        grid.isHidden = isHome || isList
        table.isHidden = isHome || !isList
        options.isEnabled = !isHome
        window.title = place.title
        if isHome { home.refresh(); homeScroll.setNeedsLayout(); books = []; return MainMenu.refresh() }
        var new = all.filter { b in
            let r = shelf.reading(b.path)
            return switch place { case .home, .all: true; case .want: r.wantsToRead; case .finished: r.isFinished; case .epub: !b.isPDF; case .pdf: b.isPDF; case .collection(let id): shelf.collection(id)?.books.contains(b.path) ?? false }
        }
        if !words.isEmpty { new = new.filter { let t = Book.fold($0.title + " " + $0.author); return words.allSatisfy(t.contains) } }
        switch BookSettings.now.order {
        case "title": break
        case "author": new.sort { (Self.surname($0.author), $0.order) < (Self.surname($1.author), $1.order) }
        case "added": new.sort { $0.added > $1.added }
        default: let o = Dictionary(uniqueKeysWithValues: new.map { ($0.path, shelf.reading($0.path).opened) }); new.sort { (o[$0.path]!, $1.order) > (o[$1.path]!, $0.order) }
        }
        let keep = Set(selected.map(\.path)), isSame = new.map(\.path) == books.map(\.path)
        books = new
        let empty = !shelf.hasLoaded ? "" : !words.isEmpty ? tr("Nothing Found for “\(search.text)”") : all.isEmpty ? (shelf.isScanning ? tr("Looking for Books…") : tr("Drop EPUB books and PDF files here.")) : place == .want ? tr("Books that you want to read are here. Choose Add to Want to Read from a book’s menu.") : place == .finished ? tr("Books that you have finished are here.") : tr("Drag books here.")
        let chosen = IndexSet(new.indices.filter { keep.contains(new[$0].path) })
        if isList {
            table.emptyMessage = empty
            if isSame { table.reload() } else { table.refresh(count: new.count, selected: chosen) }
        } else {
            grid.emptyMessage = empty
            if isSame { grid.refresh() } else { grid.show(new.count, selected: chosen) }
        }
        MainMenu.refresh()
    }
    /// “Jane Austen” and “Austen, Jane” stand together.
    static func surname(_ a: String) -> String {
        let first = Book.fold(a)
        if let comma = first.firstIndex(of: ","), !first[..<comma].contains(" ") { return String(first) }
        return (first.split(separator: ",").first?.split(separator: " ").last.map(String.init) ?? "\u{10FFFF}") + " " + first
    }
    func show(_ p: Place) { (place, search.text) = (p, ""); BookSettings.change { $0.place = p.word }; refresh(); grid.scrollToStart(); homeScroll.scroll(to: Point(0, 0), animated: false) }
    func sort(_ by: String) { BookSettings.change { $0.order = by }; refresh(); grid.scrollToStart() }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed); BookSettings.change { $0.showsSidebar = !split.isCollapsed } }
    func editSearch() { search.edit() }
    func zoom(in isIn: Bool) { grid.tileWidth = min(max(grid.tileWidth * (isIn ? 1.2 : 1 / 1.2), 90), 320); BookSettings.change { $0.tile = grid.tileWidth } }

    // MARK: Changing the library

    func askToAdd() {
        FileDialog.open(tr("Add Books"), kinds: tr("Books"), endings: ["epub", "pdf"], on: window) { [weak self] in self?.add($0) }
    }
    func add(_ files: [String], to id: String? = nil) {
        guard files.contains(where: Book.isOne) else { Alert(tr("These files are no books."), message: tr("Books reads EPUB books and PDF files.")).show(on: window); return }
        shelf.add(files) { [weak self] added, problem in
            if let id { Shelf.shared.add(added, toCollection: id) }
            if let self, let problem { Alert(tr("Some books were not added."), message: problem, style: .warning).show(on: window) }
        }
    }
    func newCollection(_ books: [String]) { ask(tr("New Collection"), "", tr("Create")) { [unowned self] in show(.collection(shelf.makeCollection($0, books))) } }
    private func rename(_ id: String) { ask(tr("Rename Collection"), shelf.collection(id)?.name ?? "", tr("Rename")) { [unowned self] n in shelf.editCollection(id) { $0.name = n } } }
    private func ask(_ title: String, _ text: String, _ word: String, _ done: @escaping (String) -> Void) {
        let field = TextField(text, placeholder: tr("Name")), alert = Alert(title)
        field.accessibilityLabel = tr("Name")
        alert.extra = field
        alert.button(word) { done(field.text.trimmingCharacters(in: .whitespacesAndNewlines)) }.button(tr("Cancel"), role: .cancel)
        func check(_ t: String) { alert.setReady(!t.allSatisfy(\.isWhitespace)) }
        field.onChange = check
        check(text)
        alert.show(on: window)
        field.window?.focus(field)
    }
    private func remove(_ id: String) {
        let name = shelf.collection(id)?.name ?? ""
        Alert(tr("Delete the collection “\(name)”?"), message: tr("Its books stay in the library.")).button(tr("Delete"), role: .destructive) { Shelf.shared.removeCollection(id) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func trash(_ some: [Book]) {
        guard !some.isEmpty else { return }
        Alert(some.count == 1 ? tr("Move “\(some[0].title)” to the Trash?") : tr("Move \(some.count) books to the Trash?", one: "Move \(some.count) book to the Trash?", count: some.count), message: tr("Your place, bookmarks and notes are kept in case it comes back.")).button(tr("Move to Trash"), role: .destructive) { [weak self] in
            Shelf.shared.trash(some.map(\.path)) { left in if let self, !left.isEmpty { Alert(tr("Some books could not be moved to the Trash."), style: .warning).show(on: self.window) } }
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func menu(_ some: [Book]) -> Menu {
        let paths = some.map(\.path), isDone = some.allSatisfy { shelf.reading($0.path).isFinished }, isWanted = some.allSatisfy { shelf.reading($0.path).wantsToRead }
        var items = [MenuItem(tr("Open")) { some.prefix(5).forEach { BookWindow.open($0) } }, .separator,
                     MenuItem(isWanted ? tr("Remove from Want to Read") : tr("Add to Want to Read")) { for p in paths { Shelf.shared.edit(p) { $0.wantsToRead = !isWanted } } },
                     MenuItem(isDone ? tr("Mark as Still Reading") : tr("Mark as Finished")) { for p in paths { Shelf.shared.edit(p) { $0.isFinished = !isDone } } },
                     MenuItem(tr("Add to Collection"), submenu: Menu(shelf.mine.collections.map { c in MenuItem(c.name) { Shelf.shared.add(paths, toCollection: c.id) } } + (shelf.mine.collections.isEmpty ? [] : [.separator]) + [MenuItem(tr("New Collection…")) { [unowned self] in newCollection(paths) }]))]
        if case .collection(let id) = place { items.append(MenuItem(tr("Remove from Collection")) { Shelf.shared.editCollection(id) { c in c.books.removeAll { paths.contains($0) } } }) }
        let loose = paths.filter(shelf.mine.loose.contains)
        if loose.count == paths.count { items.append(MenuItem(tr("Remove from Library")) { loose.forEach(Shelf.shared.forget) }) }
        return Menu(items + [.separator, MenuItem(tr("Show in Home")) { FilesApp.show(paths) }, MenuItem(tr("Move to Trash…")) { [unowned self] in trash(some) }])
    }
}

/// Takes books that are dropped on it.
final class DropPane: View {
    private let inner: [View]
    var onFiles: ([String]) -> Void = { _ in }
    init(_ inner: [View]) { self.inner = inner; super.init(); inner.forEach(addSubview) }
    override func layout() { for v in inner { v.frame = bounds } }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles && !drop.isOwn ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { onFiles(files) }
    override func canPerform(_ c: EditCommand) -> Bool { c == .paste ? Clipboard.shared.hasFiles : (c == .delete || c == .copy) && !(LibraryWindow.current?.selected.isEmpty ?? true) }
    override func perform(_ c: EditCommand) {
        guard let w = LibraryWindow.current else { return }
        switch c {
        case .copy: Clipboard.shared.copy(files: w.selected.map(\.path))
        case .delete: w.trash(w.selected)
        case .paste: Clipboard.shared.readFiles { if let files = $0?.paths { LibraryWindow.current?.add(files) } }
        default: break
        }
    }
}
