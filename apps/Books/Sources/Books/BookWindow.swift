import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurPages
import LarkspurSystem

/// A window with an open book.
final class BookWindow {
    private(set) static var all: [BookWindow] = []
    /// The one in front, if it is a book.
    static var current: BookWindow? { all.first { $0.window.isKey } }

    static func open(_ book: Book, token: String? = nil) {
        if let w = all.first(where: { $0.book.path == book.path }) { return w.window.activate(token: token) }
        let host = LibraryWindow.current?.window
        func fail(_ trouble: String?) {
            let t = trouble == "protected" ? (tr("“\(book.title)” is locked by the shop it came from."), tr("Only the shop’s own program can open books with copy protection.")) : (tr("“\(book.title)” can’t be opened."), tr("The file is damaged, or it is no book."))
            if host == nil { LibraryWindow.show(token: token) }
            Alert(t.0, message: t.1, style: .warning).show(on: LibraryWindow.current!.window)
        }
        let spot = Shelf.shared.reading(book.path).spot, look = BookSettings.now.look
        if book.isPDF {
            func ask(_ password: String, _ isWrong: Bool) {
                PDFPane.open(book.path, password: password, spot, look) { answer in
                    switch answer {
                    case .success(let pane): show(book, pane, token)
                    case .failure(.said("password")):
                        if LibraryWindow.current == nil { LibraryWindow.show(token: token) }
                        let field = TextField("", placeholder: tr("Password"), isSecure: true)
                        field.accessibilityLabel = tr("Password")
                        let alert = Alert(isWrong ? tr("That is not the password.") : tr("“\(book.title)” has a password."))
                        alert.extra = field
                        alert.button(tr("Open")) { ask(field.text, true) }.button(tr("Cancel"), role: .cancel)
                        alert.show(on: LibraryWindow.current!.window)
                        field.window?.focus(field)
                    default: fail(nil)
                    }
                }
            }
            return ask("", false)
        }
        Application.shared.loop.inBackground({ Epub.open(book.path) }) { answer in
            switch answer {
            case .success(let e): e.isLocked ? fail("protected") : show(book, EpubPane(e, spot, look), token)
            case .failure(let t): fail(t == .protected ? "protected" : nil)
            }
        }
    }
    private static func show(_ book: Book, _ pane: ReaderPane, _ token: String?) {
        guard !all.contains(where: { $0.book.path == book.path }) else { return }
        let w = BookWindow(book, pane)
        all.append(w)
        w.window.activate(token: token)
        w.window.focus(pane)
    }
    static func saveAll() { all.forEach { $0.keepPlace() } }

    let window: Window, book: Book, pane: ReaderPane
    private let side = BookSide(), split: SplitView, search = SearchField(tr("Search in Book")), mark: ToolbarButton, letters: ToolbarButton
    private var observation: Observation?, popover: Popover?, keeping: EventLoop.Timer?, typing: EventLoop.Timer?, stopSearch: () -> Void = {}
    /// Counts the time spent reading, for the reading goal.
    private var clock: EventLoop.Timer?, lastTurn = Date()
    private var epub: EpubPane? { pane as? EpubPane }
    /// Where one was before following a link.
    private var back: [Spot] = [], backButton: ToolbarButton
    private var shelf: Shelf { .shared }

    private init(_ book: Book, _ pane: ReaderPane) {
        (self.book, self.pane) = (book, pane)
        let toggle = ToolbarButton(.sidebar, tr("Contents")) {}
        backButton = ToolbarButton(.back, tr("Back to Where You Were")) {}
        mark = ToolbarButton(.bookmark, tr("Bookmark")) {}
        letters = ToolbarButton(.letters, tr("Appearance")) {}
        split = SplitView(side: SidebarBackground(side), main: BelowToolbar(pane), length: 250, limits: 190...400)
        split.minimumMain = 420
        let library = ToolbarButton(.book, tr("Library")) { LibraryWindow.show() }
        window = Window(title: book.title, size: Size(1120, 780), minimumSize: Size(560, 440), toolbar: Toolbar(leading: [ToolbarCapsule([library, toggle]), ToolbarCapsule([backButton])], trailing: [ToolbarCapsule([letters, mark])], search: search), isFullHeight: true)
        window.content.addSubview(Filling(split))
        split.setCollapsed(!BookSettings.now.showsContents, animated: false)
        toggle.action = { [unowned self] in toggleSidebar() }
        backButton.action = { [unowned self] in goBack() }
        mark.action = { [unowned self] in toggleBookmark() }
        letters.action = { [unowned self] in showLook() }
        pane.onMove = { [unowned self] in moved() }
        side.list.onSelect = { [unowned self] in chosen($0) }
        side.list.menuOf = { [unowned self] in menu($0) }
        side.onTab = { [unowned self] in fillSide() }
        search.onChange = { [unowned self] _ in typing?.cancel(); typing = Application.shared.loop.schedule(after: 0.3) { [unowned self] in find() } }
        search.onClear = { [unowned self] in find(); window.focus(pane) }
        search.onEnter = { [unowned self] in typing?.cancel(); find(goes: true) }
        search.onLeave = { [unowned self] in window.focus(pane) }
        if let epub {
            epub.notes = shelf.reading(book.path).notes
            epub.onLink = { [unowned self] in if $0.isEmpty { remember() } else { openLink($0) } }
            epub.onNote = { [unowned self] n, r in editNote(n, r) }
            epub.itemsOf = { [unowned self] r in markItems(r) }
        }
        observation = shelf.observe { [unowned self] in update() }
        clock = Application.shared.loop.schedule(after: Self.tick, every: Self.tick) { [weak self] in self?.count() }
        window.onClose = { [unowned self] in
            keepPlace(); stopSearch(); popover?.close(); keeping?.cancel(); typing?.cancel(); clock?.cancel(); pane.stop()
            Self.all.removeAll { $0 === self }
            if Self.all.isEmpty, LibraryWindow.current == nil { LibraryWindow.show() }
        }
        shelf.edit(book.path) { $0.opened = Date().timeIntervalSince1970 }
        update()
    }

    // MARK: Where one is

    private static let tick = 15.0
    /// A book in front whose pages were turned in the last few minutes is being read.
    private func count() {
        guard window.isKey, Date().timeIntervalSince(lastTurn) < 180 else { return }
        let before = shelf.secondsToday, goal = Double(BookSettings.now.goals.minutes * 60)
        shelf.addReading(Self.tick)
        if BookSettings.now.goals.isOn, before < goal, shelf.secondsToday >= goal { goalMet() }
    }
    /// Says so once, quietly, at the foot of the page.
    private func goalMet() {
        let days = shelf.streak(goal: BookSettings.now.goals.minutes).now
        pane.say(days > 1 ? tr("Daily goal reached · \(days) days in a row") : tr("Daily goal reached"))
    }
    private func moved() {
        lastTurn = Date()
        keeping?.cancel()
        keeping = Application.shared.loop.schedule(after: 1) { [weak self] in self?.keepPlace() }
        updateButtons()
        if side.tab == 0 { side.list.selected = here }
    }
    private var here: BookSide.Row? {
        let s = pane.spot, c = pane.contents
        return c.indices.last { c[$0].chapter == s.chapter && c[$0].fragment == nil }.map { .entry($0) } ?? c.indices.last { c[$0].chapter <= s.chapter }.map { .entry($0) }
    }
    private func keepPlace() {
        keeping?.cancel(); keeping = nil
        let s = pane.spot, p = pane.progress
        shelf.edit(book.path) { r in (r.spot, r.progress) = (s, p); if p >= 0.999 { r.isFinished = true } }
    }
    private func remember() { back.append(pane.spot); if back.count > 50 { back.removeFirst() }; updateButtons() }
    func goBack() { if let s = back.popLast() { pane.go(to: s); updateButtons() } }
    private func update() {
        if let epub { let n = shelf.reading(book.path).notes; if n != epub.notes { epub.notes = n } }
        fillSide()
        updateButtons()
    }
    private func updateButtons() {
        mark.isOn = isMarked
        backButton.isEnabled = !back.isEmpty
        MainMenu.refresh()
    }
    func toggleSidebar() { split.setCollapsed(!split.isCollapsed); BookSettings.change { $0.showsContents = !split.isCollapsed } }
    func showSide(_ tab: Int) { if split.isCollapsed { toggleSidebar() }; side.tab = tab; fillSide() }
    func editSearch() { search.edit() }

    // MARK: Bookmarks

    private var marksHere: [Bookmark] { let s = pane.shown; return shelf.reading(book.path).bookmarks.filter { s.contains($0.spot) } }
    var isMarked: Bool { !marksHere.isEmpty }
    var isFinished: Bool { shelf.reading(book.path).isFinished }
    func toggleFinished() { let done = !isFinished; shelf.edit(book.path) { $0.isFinished = done } }
    func toggleBookmark() {
        let here = marksHere
        if here.isEmpty {
            let f = pane.footer.middle, b = Bookmark(spot: pane.spot, title: [pane.placeName, f == pane.placeName ? "" : f].filter { !$0.isEmpty }.joined(separator: ", "))
            shelf.edit(book.path) { $0.bookmarks.append(b); $0.bookmarks.sort { $0.spot < $1.spot } }
        } else { shelf.edit(book.path) { $0.bookmarks.removeAll { here.contains($0) } } }
    }

    // MARK: Notes

    var canMark: Bool { !(epub?.selection.isEmpty ?? true) }
    private func markItems(_ r: Range<Int>) -> [MenuItem] {
        let words = epub?.words(r) ?? ""
        let lookUp = LookUp.item(for: words).map { [$0] } ?? []
        return lookUp + [MenuItem(tr("Search in Book")) { [unowned self] in search.text = String(words.prefix(60)); find(); if split.isCollapsed { toggleSidebar() } }, .separator]
            + PageTheme.colors.map { c in MenuItem(PageTheme.isUnderline(c.name) ? tr("Underline") : tr("Mark in \(c.title)")) { [unowned self] in mark(c.name) } } + [MenuItem(tr("Add Note…")) { [unowned self] in addNote() }, .separator]
    }
    @discardableResult func mark(_ color: String) -> Note? {
        guard let epub, !epub.selection.isEmpty else { return nil }
        let r = epub.selection, n = Note(spot: Spot(chapter: epub.spot.chapter, offset: r.lowerBound), end: r.upperBound, color: color, text: "", words: String(epub.words(r).prefix(2000)))
        shelf.edit(book.path) { x in
            // What it covers is part of it now.
            x.notes.removeAll { $0.spot.chapter == n.spot.chapter && $0.spot.offset >= r.lowerBound && $0.end <= r.upperBound && $0.text.isEmpty }
            x.notes.append(n); x.notes.sort { $0.spot < $1.spot }
        }
        epub.selectionView.select(r.upperBound..<r.upperBound)
        return n
    }
    func addNote() { let r = epub?.selectionRect; if let n = mark("yellow"), let r { editNote(n, r) } }
    private func editNote(_ n: Note, _ r: Rect) {
        guard let epub else { return }
        popover?.close()
        let path = book.path
        func edit(_ e: @escaping (inout Note) -> Void) { Shelf.shared.edit(path) { x in if let i = x.notes.firstIndex(where: { $0.id == n.id }) { e(&x.notes[i]) } } }
        let (scroller, text) = TextView.scrolling(n.text)
        text.accessibilityLabel = tr("Note")
        text.placeholder = tr("Write a note")
        text.onChange = { t in edit { $0.text = t } }
        let colors = SegmentedControl(PageTheme.colors.map(\.title), selected: PageTheme.colors.firstIndex { $0.name == n.color } ?? 0) { i in edit { $0.color = PageTheme.colors[i].name } }
        colors.accessibilityLabel = tr("Color")
        let remove = Button(tr("Remove")) { [weak self] in self?.popover?.close(); self?.removeNote(n.id) }, done = Button(tr("Done"), style: .prominent) { [weak self] in self?.popover?.close() }
        let stack = Stack(.vertical, spacing: 10, insets: Insets(12), alignment: .fill, [colors, Sized(scroller, Size(280, 96)), Stack(.horizontal, [remove, Spacer(), done])])
        popover = Popover(stack, width: 304, beside: r, of: epub.selectionView, .below)
        popover!.start(in: text)
    }
    private func removeNote(_ id: String) { shelf.edit(book.path) { $0.notes.removeAll { $0.id == id } } }
    /// All that was marked and written, as text.
    func exportNotes() {
        let r = shelf.reading(book.path), name = { [unowned self] (n: Note) in (epub?.book.entry(at: n.spot.chapter)?.title).map { "\($0)\n" } ?? "" }
        let text = "\(book.title)\(book.author.isEmpty ? "" : "\n\(book.author)")\n\n" + r.notes.map { name($0) + "“\($0.words)”" + ($0.text.isEmpty ? "" : "\n— \($0.text)") }.joined(separator: "\n\n") + "\n"
        FileDialog.save(tr("Export Notes"), name: tr("\(book.title.replacingOccurrences(of: "/", with: "-")) – Notes") + ".txt", on: window) { [weak self] answer in
            guard let path = answer?.files.first else { return }
            do { try SafeFile.write(Data(text.utf8), to: path) } catch { if let self, let p = error as? SafeFile.Problem { Alert(p.title, message: p.message, style: .warning).show(on: window) } }
        }
    }
    var hasNotes: Bool { !shelf.reading(book.path).notes.isEmpty }

    // MARK: The sidebar

    private var hits: [Hit] = [], isSearching = false
    private func fillSide() {
        let r = shelf.reading(book.path)
        if !search.text.allSatisfy(\.isWhitespace) {
            side.isSearch = true
            side.empty = isSearching ? tr("Searching…") : tr("Nothing Found")
            var groups: [SourceList<BookSide.Row>.Group] = []
            for (i, h) in hits.enumerated() { if groups.last?.title == h.place { groups[groups.count - 1].entries.append(.init(.hit(i), h.words)) } else { groups.append((h.place, [.init(.hit(i), h.words)])) } }
            return side.list.groups = groups
        }
        side.isSearch = false
        switch side.tab {
        case 0:
            side.empty = tr("This book has no contents.")
            side.list.groups = [("", pane.contents.enumerated().map { .init(.entry($0), $1.title, level: $1.level) })]
            side.list.selected = here
        case 1:
            side.empty = tr("Press the ribbon to keep a place.")
            side.list.groups = [("", r.bookmarks.enumerated().map { .init(.bookmark($0), $1.title.isEmpty ? tr("Bookmark") : $1.title, .bookmark) })]
        default:
            side.empty = epub == nil ? tr("PDF files are marked with Preview.") : tr("Select words and mark them with the secondary button.")
            side.list.groups = [("", r.notes.enumerated().map { .init(.note($0), $1.text.isEmpty ? "“\($1.words)”" : $1.text.replacingOccurrences(of: "\n", with: " "), $1.text.isEmpty ? .flag : .pencil) })]
        }
    }
    private func chosen(_ row: BookSide.Row) {
        let r = shelf.reading(book.path), c = pane.contents
        switch row {
        case .entry(let i): if c.indices.contains(i) { pane.go(to: c[i]) }
        case .bookmark(let i): if r.bookmarks.indices.contains(i) { pane.go(to: r.bookmarks[i].spot) }
        case .note(let i): if r.notes.indices.contains(i) { pane.go(to: r.notes[i].spot) }
        case .hit(let i): if hits.indices.contains(i) { pane.go(to: hits[i].spot, length: hits[i].length); side.list.selected = row }
        }
    }
    private func menu(_ row: BookSide.Row) -> Menu? {
        switch row {
        case .bookmark(let i): return Menu([MenuItem(tr("Remove Bookmark")) { [unowned self] in shelf.edit(book.path) { if $0.bookmarks.indices.contains(i) { $0.bookmarks.remove(at: i) } } }])
        case .note(let i):
            let all = shelf.reading(book.path).notes
            guard all.indices.contains(i) else { return nil }
            return Menu([MenuItem(tr("Copy")) { Clipboard.shared.copy("“\(all[i].words)”" + (all[i].text.isEmpty ? "" : "\n\(all[i].text)")) }, MenuItem(tr("Remove")) { [unowned self] in removeNote(all[i].id) }])
        default: return nil
        }
    }
    private func find(goes: Bool = false) {
        stopSearch()
        let words = search.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if goes, words == sought, !hits.isEmpty { return next(1) }
        (hits, at, sought) = ([], -1, words)
        guard !words.isEmpty else { isSearching = false; return fillSide() }
        isSearching = true
        if split.isCollapsed { toggleSidebar() }
        fillSide()
        stopSearch = pane.search(words) { [weak self] some in
            guard let self else { return }
            if let some { let isFirst = hits.isEmpty; hits += some.prefix(max(0, 1000 - hits.count)); if hits.count >= 1000 { stopSearch(); isSearching = false }; if isFirst, goes { next(1) } } else { isSearching = false }
            fillSide()
        }
    }
    private var sought = "", at = -1
    func next(_ by: Int) { guard !hits.isEmpty else { return }; at = ((at + by) % hits.count + hits.count) % hits.count; chosen(.hit(at)) }
    var hasHits: Bool { !hits.isEmpty }

    // MARK: How it looks

    func change(_ edit: (inout BookSettings.Look) -> Void) {
        BookSettings.change { edit(&$0.look); $0.look.size = min(48, max(10, $0.look.size)) }
        for w in Self.all { w.pane.look = BookSettings.now.look }
        MainMenu.refresh()
    }
    func showLook() {
        if let popover, !popover.isClosed { popover.close(); return }
        let l = BookSettings.now.look, spacings = [1.2, 1.35, 1.5, 1.7, 2.0]
        let themes = SegmentedControl(PageTheme.choices.map(\.title), selected: PageTheme.choices.firstIndex { $0.name == l.theme } ?? 0) { [unowned self] i in change { $0.theme = PageTheme.choices[i].name } }
        themes.accessibilityLabel = tr("Paper")
        let columns = PopUpButton([tr("As It Fits"), tr("One Page"), tr("Two Pages")], selected: l.columns) { [unowned self] i in change { $0.columns = i } }
        var rows: [View] = [themes]
        if epub != nil {
            let smaller = Button("A−") { [unowned self] in change { $0.size -= 1 } }, larger = Button("A+") { [unowned self] in change { $0.size += 1 } }
            smaller.accessibilityLabel = tr("Smaller Letters"); larger.accessibilityLabel = tr("Larger Letters")
            let fonts = PopUpButton(readingFonts.map(\.title), selected: readingFonts.firstIndex { $0.name == l.font } ?? 0) { [unowned self] i in change { $0.font = readingFonts[i].name } }
            let lines = PopUpButton([tr("Closer", context: "lines"), tr("Close", context: "lines"), tr("Usual", context: "lines"), tr("Wide", context: "lines"), tr("Wider", context: "lines")], selected: spacings.firstIndex { abs($0 - l.spacing) < 0.05 } ?? 2) { [unowned self] i in change { $0.spacing = spacings[i] } }
            let even = Switch(isOn: l.isJustified) { [unowned self] on in change { $0.isJustified = on } }
            rows.append(Card([Row(tr("Size"), smaller, larger), Row(tr("Font"), fonts), Row(tr("Lines"), lines), Row(tr("Straight Right Edge"), even), Row(tr("Pages"), columns)]))
        } else { rows.append(Card([Row(tr("Pages"), columns)])) }
        popover = Popover(Stack(.vertical, spacing: 12, insets: Insets(14), alignment: .fill, rows), width: 310, of: letters, .below)
        popover!.start()
    }

    // MARK: Links

    private func openLink(_ href: String) {
        guard href.lowercased().hasPrefix("http://") || href.lowercased().hasPrefix("https://") || href.lowercased().hasPrefix("mailto:") else { return }
        Alert(tr("Open this address?"), message: href).button(tr("Open")) { _ = Launcher.run(["xdg-open", href]) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func copy() { epub?.copy() }
}

/// Contents, bookmarks and notes, or what was found.
final class BookSide: View {
    enum Row: Hashable { case entry(Int), bookmark(Int), note(Int), hit(Int) }
    let list = SourceList<Row>()
    var onTab: () -> Void = {}
    private let tabs: SegmentedControl, note = Label("", isSecondary: true)
    var tab: Int { get { tabs.selected } set { tabs.select(newValue) } }
    var isSearch = false { didSet { tabs.isHidden = isSearch; setNeedsLayout() } }
    var empty = "" { didSet { setNeedsLayout() } }
    init() {
        var chosen: () -> Void = {}
        tabs = SegmentedControl([tr("Contents"), tr("Marks"), tr("Notes")]) { _ in chosen() }
        super.init()
        chosen = { [unowned self] in onTab() }
        tabs.accessibilityLabel = tr("Show")
        list.accessibilityLabel = tr("Contents")
        (note.alignment, note.maxLines) = (.center, 4)
        for v in [list, note, tabs] as [View] { addSubview(v) }
    }
    override func layout() {
        let top = 52.0, h = isSearch ? 0.0 : 36
        tabs.frame = Rect(12, top, bounds.width - 24, 26)
        list.frame = Rect(0, top + h, bounds.width, max(0, bounds.height - top - h))
        note.isHidden = list.groups.contains { !$0.entries.isEmpty }
        note.text = empty
        note.frame = Rect(18, top + h + 24, bounds.width - 36, 70)
    }
}
