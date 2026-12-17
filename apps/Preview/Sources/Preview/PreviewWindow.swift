import Foundation
@_spi(Shell) import LarkspurKit
import class LarkspurPages.PageReader
import class LarkspurPages.PageText
import LarkspurSystem

/// A window with one document, or with several pictures.
final class PreviewWindow {
    private(set) static var all: [PreviewWindow] = []
    static var front: PreviewWindow? { all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }

    let window: Window
    private(set) var documents: [Document], current = 0
    var document: Document { documents[current] }
    let desk: Desk
    private let scroller: ScrollView, holder = Holder(), split: SplitView
    private let strip = Strip(), contents = PlaceList(), results = PlaceList(), notes = PlaceList(), bookmarks = PlaceList(), side = View(), markup: MarkupBar
    private let stripScroller: ScrollView, contentsScroller: ScrollView, resultsScroller: ScrollView, notesScroller: ScrollView, bookmarksScroller: ScrollView
    /// All the pages at once, in place of the document.
    private let sheet = Strip(), sheetScroller: ScrollView
    private let search: SearchField?, sideButton: ToolbarButton, markerButton: ToolbarButton, markupButton: ToolbarButton
    enum Side { case pages, contents, notes, bookmarks }
    private(set) var showing = Side.pages
    private(set) var isSheet = false

    // MARK: Opening

    static func askToOpen() {
        FileDialog.open(tr("Open"), [.init(tr("Pictures and PDF Documents"), PictureFile.endings.sorted() + ["pdf"]), .init(tr("All Files"))], in: front.map { ($0.document.path as NSString).deletingLastPathComponent }, on: front?.window) {
            if let files = $0?.files { open(files) }
        }
    }
    /// Each PDF document in a window of its own, pictures that are opened together in one.
    /// `isMarkup` shows the tools for drawing on pictures too.
    static func open(_ paths: [String], token: String? = nil, isMarkup: Bool = false) {
        var pictures: [String] = []
        for path in paths {
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            if let known = all.first(where: { $0.documents.contains { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == real } }) {
                known.show(known.documents.firstIndex { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == real }!)
                known.window.activate(token: token)
                if isMarkup, !known.isMarkupShown { known.toggleMarkup() }
            } else if isPDF(path) { openPDF(path, token: token) } else { pictures.append(path) }
        }
        guard !pictures.isEmpty else { return }
        var opened: [Int: PictureDocument] = [:], failed: [(String, PictureFile.Failure)] = [], left = pictures.count
        Application.shared.staysWithoutWindows = true
        for (i, path) in pictures.enumerated() {
            PictureDocument.open(path) { document, why in
                if let document { opened[i] = document } else { failed.append((path, why)) }
                left -= 1
                guard left == 0 else { return }
                let found = opened.sorted { $0.key < $1.key }.map(\.value)
                let groups: [[Document]] = PreviewSettings.now.eachInItsOwnWindow ? found.map { [$0] } : found.isEmpty ? [] : [found]
                for group in groups {
                    let window = place(group, token)
                    if isMarkup, !window.isMarkupShown { window.toggleMarkup() }
                }
                for document in found.reversed() { PreviewSettings.opened(document.path) }
                if let (path, why) = failed.first {
                    let name = (path as NSString).lastPathComponent
                    fail(failed.count == 1 ? tr("“\(name)” can’t be opened.") : tr("\(failed.count) files can’t be opened.", one: "\(failed.count) file can’t be opened.", count: failed.count), path, why == .unreadable)
                }
            }
        }
    }
    private static func isPDF(_ path: String) -> Bool {
        guard let file = FileHandle(forReadingAtPath: path) else { return path.lowercased().hasSuffix(".pdf") }
        return (try? file.read(upToCount: 1024))?.range(of: Data("%PDF-".utf8)) != nil
    }
    private static func fail(_ title: String, _ path: String, _ unreadable: Bool) {
        let exists = access(path, F_OK) == 0
        if !exists { PreviewSettings.change { $0.recent.removeAll { $0 == path } } }
        Alert(title, message: !exists ? tr("It can’t be found.") : unreadable ? tr("You don’t have permission to read it.") : tr("It may be damaged, or have a format that Preview doesn’t know."), style: .warning).show()
    }
    private static func openPDF(_ path: String, password: String = "", token: String?, _ refused: (() -> Void)? = nil, _ opened: @escaping () -> Void = {}) {
        let name = (path as NSString).lastPathComponent
        PDFDocument.open(path, password: password) { document, trouble in
            if let document {
                opened()
                place([document], token)
                return PreviewSettings.opened(path)
            }
            guard trouble == .password else { opened(); return fail(tr("“\(name)” can’t be opened."), path, trouble == .unreadable) }
            if let refused { return refused() }
            let field = TextField(placeholder: tr("Password"), isSecure: true), alert = Alert(tr("“\(name)” is protected."), message: tr("Type the password of the document to open it."), style: .locked)
            var shown: Window?
            alert.extra = field
            alert.button(tr("Open"), staysOpen: true) {
                alert.setReady(false)
                openPDF(path, password: field.text, token: nil, {
                    alert.setMessage(tr("This is not the right password."))
                    alert.setReady(true)
                    shown?.focus(field)
                    field.selectAll()
                }) { shown?.close() }
            }.button(tr("Cancel"), role: .cancel)
            shown = alert.show()
            shown?.focus(field)
        }
    }
    @discardableResult
    /// Behind the pages, as Settings › General says.
    static func background(_ theme: Theme) -> Color {
        switch PreviewSettings.now.background {
        case .automatic: theme.windowBackground.mixed(with: theme.text, 0.07)
        case .white: Color(1, 1, 1)
        case .lightGrey: Color(0.86, 0.86, 0.87)
        case .darkGrey: Color(0.26, 0.26, 0.28)
        case .black: Color(0, 0, 0)
        }
    }
    /// Settings changed: the windows show them.
    static func settingsChanged() {
        for window in all {
            window.scroller.setNeedsDisplay()
            window.sheetScroller.setNeedsDisplay()
            window.desk.setNeedsDisplay()
            window.desk.scroller.setNeedsLayout()
        }
    }
    private static func place(_ documents: [Document], _ token: String?) -> PreviewWindow {
        let new = PreviewWindow(documents)
        all.append(new)
        new.window.activate(token: token)
        return new
    }

    private init(_ documents: [Document]) {
        self.documents = documents
        let first = documents[0], isPDF = first is PDFDocument
        desk = Desk(first)
        scroller = ScrollView(desk)
        scroller.fitsWidth = false
        scroller.background = { Self.background($0) }
        desk.scroller = scroller
        desk.arrangement = PreviewSettings.now.arrangement
        desk.firstShown()
        markup = MarkupBar(desk)
        markup.isHidden = true
        (stripScroller, contentsScroller, resultsScroller) = (ScrollView(strip), ScrollView(contents), ScrollView(results))
        (notesScroller, bookmarksScroller, sheetScroller) = (ScrollView(notes), ScrollView(bookmarks), ScrollView(sheet))
        sheetScroller.background = { Self.background($0) }
        sheetScroller.isHidden = true
        search = isPDF ? SearchField() : nil
        sideButton = ToolbarButton(.sidebar, tr("Sidebar")) {}
        markerButton = ToolbarButton(.marker, tr("Highlight")) {}
        markupButton = ToolbarButton(.markup, tr("Markup")) {}
        let smaller = ToolbarButton(.zoomOut, tr("Zoom Out")) {}, larger = ToolbarButton(.zoomIn, tr("Zoom In")) {}, turn = ToolbarButton(.rotateLeft, tr("Rotate Left")) {}
        let sideMenu = ToolbarButton(.chevronDown, tr("Sidebar Options")) {}, markerMenu = ToolbarButton(.chevronDown, tr("Highlight Options")) {}
        let info = ToolbarButton(.info, tr("Show Info")) {}, share = ToolbarButton(.share, tr("Share")) {}
        (sideMenu.isNarrow, markerMenu.isNarrow) = (true, true)
        // As on the Mac: the sidebar and its views, zoom, marking text, rotating, markup, and the document itself.
        let toolbar = Toolbar(leading: [ToolbarCapsule([sideButton, sideMenu])],
                              trailing: [ToolbarCapsule([smaller, larger])] + (isPDF ? [ToolbarCapsule([markerButton, markerMenu])] : []) + [ToolbarCapsule([turn]), ToolbarCapsule([markupButton]), ToolbarCapsule([info, share])],
                              search: search)
        split = SplitView(side: SidebarBackground(side), main: holder, length: PreviewSettings.now.sidebarWidth, limits: 120...400)
        let showsSide = isPDF ? first.count > 1 : documents.count > 1, sideWidth = showsSide ? PreviewSettings.now.sidebarWidth : 0
        window = Window(title: first.name, size: Size(900 + sideWidth, 720), minimumSize: Size(380, 260), toolbar: toolbar, isFullHeight: true)
        window.firstSize = { scale in
            let screen = Application.shared.screens.map(\.pixels).filter { $0.width > 0 }.min { $0.height < $1.height } ?? Size(1280, 800), room = Size(screen.width / scale * 0.8, screen.height / scale * 0.78)
            let unit = first.unit(scale), size = documents.map { $0.extent(0) }.reduce(Size(1, 1)) { Size(max($0.width, $1.width), max($0.height, $1.height)) }
            if isPDF { return Size(min(room.width, max(480, min(size.width * unit * 1.25, 980)) + 28 + sideWidth), min(room.height, max(360, size.height * unit * 1.25 + 28))) }
            let fit = min(1, (room.width - sideWidth) / (size.width * unit), room.height / (size.height * unit))
            return Size(max(420, size.width * unit * fit) + sideWidth, max(280, size.height * unit * fit))
        }
        holder.owner = self
        for view in [scroller, sheetScroller, markup] as [View] { holder.addSubview(view) }
        for view in [stripScroller, contentsScroller, resultsScroller, notesScroller, bookmarksScroller] { side.addSubview(Filling(view)) }
        split.minimumMain = 240
        split.setCollapsed(!showsSide, animated: false)
        let root = Root(split)
        root.owner = self
        window.content.addSubview(root)

        split.onChange = { [unowned self] in if !split.isCollapsed { PreviewSettings.change { $0.sidebarWidth = split.length } }; sideButton.isOn = !split.isCollapsed }
        sideButton.isOn = showsSide
        sideButton.action = { [unowned self] in toggleSide() }
        smaller.action = { [unowned self] in desk.zoomStep(in: false) }
        larger.action = { [unowned self] in desk.zoomStep(in: true) }
        turn.action = { [unowned self] in rotate(-1) }
        sideMenu.menuOnPress = { [unowned self] in Menu(sideItems) }
        markerMenu.menuOnPress = { [unowned self] in Menu(highlightItems) }
        info.action = { [unowned self] in InfoWindow.show(document) }
        share.menuOnPress = { [unowned self] in shareMenu() }
        markupButton.action = { [unowned self] in toggleMarkup() }
        markerButton.action = { [unowned self] in mark("highlight") }
        markerButton.otherMenu = { [unowned self] in Menu(highlightItems) }
        desk.onCurrent = { [unowned self] in pageChanged() }
        desk.onSelect = { [unowned self] in markup.refresh(); titleChanged() }
        desk.onStep = { [unowned self] in step($0) }
        desk.openLink = { [unowned self] in follow($0) }
        strip.accessibilityLabel = isPDF ? tr("Pages") : tr("Pictures")
        strip.count = { [unowned self] in isPDF ? document.count : self.documents.count }
        strip.item = { [unowned self] i in
            if isPDF { return .init(id: document.id(i), label: document.label(i), size: document.extent(i)) { [unowned self] in document.small(i) } }
            let one = self.documents[i]
            return .init(id: i, label: one.name, size: one.extent(0)) { one.small(0) }
        }
        for one in [strip, sheet] {
            one.count = strip.count
            one.item = strip.item
            one.menu = { [unowned self] in stripMenu($0) }
            if let pdf, pdf.canArrange {
                one.onMove = { [unowned self] in self.pdf?.move($0, to: $1) }
                one.onDelete = { [unowned self] in self.pdf?.delete($0) }
            }
        }
        strip.onOpen = { [unowned self] i in if isPDF { desk.go(to: i) } else { show(i) } }
        sheet.isSheet = true
        sheet.accessibilityLabel = tr("Contact Sheet")
        // A page chosen in the contact sheet is shown, as on the Mac with a double click; here with one, or Return.
        sheet.onOpen = { [unowned self] i in strip.show(i) }
        sheet.onActivate = { [unowned self] i in setSheet(false); if isPDF { desk.go(to: i) } else { show(i) } }
        notes.accessibilityLabel = tr("Highlights and Notes")
        notes.empty = tr("This document has no highlights or notes.")
        notes.onOpen = { [unowned self] in openNote($0) }
        bookmarks.accessibilityLabel = tr("Bookmarks")
        bookmarks.empty = tr("There are no bookmarks in this document. To add one, choose Go › Add Bookmark.")
        bookmarks.onOpen = { [unowned self] i in if let mark = shownBookmarks[safe: i], let page = pdf?.index(origin: mark.page) { desk.go(to: page) } }
        bookmarks.menu = { [unowned self] i in Menu([MenuItem(tr("Remove Bookmark")) { [unowned self] in removeBookmark(i) }]) }
        bookmarks.onDelete = { [unowned self] in removeBookmark($0) }
        contents.accessibilityLabel = tr("Table of Contents")
        contents.empty = tr("This document has no table of contents.")
        contents.onOpen = { [unowned self] in openEntry($0) }
        results.accessibilityLabel = tr("Search Results")
        results.onOpen = { [unowned self] in showResult($0) }
        search?.onChange = { [unowned self] in find($0) }
        search?.onEnter = { [unowned self] in findNext(1) }
        search?.onClear = { [unowned self] in find("") }
        search?.onLeave = { [unowned self] in window.focus(desk) }
        window.shouldClose = { [unowned self] in
            let edited = self.documents.filter(\.isEdited)
            guard !edited.isEmpty else { return true }
            review(edited) { [unowned self] in window.close() }
            return false
        }
        window.onClose = { [unowned self] in
            remember()
            Self.all.removeAll { $0 === self }
        }
        for document in documents { connect(document) }
        fillContents()
        fillBookmarks()
        sideChanged()
        pageChanged()
        titleChanged()
        window.focus(desk)
        if isPDF {
            let page = PreviewSettings.page(of: first.path)
            if page > 0, page < first.count { Application.shared.loop.schedule(after: 0.05) { [weak self] in self?.desk.go(to: page, animated: false) } }
        }
    }
    /// Where one is reading, for the next time.
    func remember() { if let pdf { PreviewSettings.left(pdf.path, at: desk.current) } }
    var pdf: PDFDocument? { document as? PDFDocument }
    var picture: PictureDocument? { document as? PictureDocument }

    private func connect(_ document: Document) {
        document.onChange = { [unowned self] in titleChanged() }
        document.onPages = { [unowned self, unowned document] in
            strip.reload()
            sheet.reload()
            guard document === self.document else { return }
            desk.selectNothing()
            desk.looksChanged(nil)
            desk.show(desk.fit)
            desk.scroller.setNeedsLayout()
            pageChanged()
        }
        document.onLook = { [unowned self, unowned document] ids in
            if ids?.isEmpty != true { strip.setNeedsDisplay(); sheet.setNeedsDisplay() }
            if document === self.document { desk.looksChanged(ids) }
            // Marks and notes changed.
            if document === self.document, ids?.isEmpty == false, showing == .notes, isSideShown { fillNotes() }
        }
        document.onDrawn = { [unowned self, unowned document] in
            guard document === self.document else { return }
            desk.drawnChanged()
            if pdf != nil, showing == .notes, isSideShown { fillNotes() }
        }
        document.onReplaced = { [unowned self, unowned document] in if !document.isEdited { reload(document) } }
    }
    /// Reads it again, and stays at the same page.
    private func reload(_ old: Document) {
        func put(_ new: Document?) { if let new { swap(old, for: new) } }
        if let pdf = old as? PDFDocument { pdf.reopen { put($0) } } else { PictureDocument.open(old.path) { new, _ in put(new) } }
    }
    /// Shows another document in place of one, at the same page.
    func swap(_ old: Document, for new: Document) {
        guard let i = documents.firstIndex(where: { $0 === old }) else { return }
        connect(new)
        documents[i] = new
        guard i == current else { return strip.reload() }
        let (page, offset, fit, zoom) = (desk.current, scroller.offset, desk.fit, desk.zoom)
        desk.document = new
        if fit == .none { desk.setZoom(zoom) } else { desk.show(fit) }
        desk.go(to: min(page, new.count - 1), animated: false)
        scroller.scroll(to: offset, animated: false)
        strip.reload()
        fillContents()
        if let text = search?.text, !text.isEmpty { find(text) }
        pageChanged()
        titleChanged()
        markup.refresh()
    }

    // MARK: Showing

    /// Another one of the pictures.
    func show(_ i: Int) {
        guard documents.indices.contains(i), i != current else { return }
        desk.endText()
        current = i
        desk.document = document
        desk.firstShown()
        strip.show(i)
        markup.refresh()
        titleChanged()
        window.focus(window.isActive && strip.isFocused ? strip : desk)
    }
    func step(_ by: Int) { if pdf != nil { desk.step(by) } else { show(current + by) } }
    var canStep: (back: Bool, on: Bool) { let (i, n) = pdf != nil ? (desk.current, document.count) : (current, documents.count); return (i > 0, i < n - 1) }
    func pageChanged() {
        guard let pdf else { return }
        let i = max(0, min(pdf.count - 1, desk.current)), label = pdf.label(i)
        // Under the title, as on the Mac.
        let position = label == "\(i + 1)" ? tr("Page \(i + 1) of \(pdf.count)") : tr("Page \(label) (\(i + 1) of \(pdf.count))")
        window.subtitle = pdf.isFileLocked ? tr("\(position) – Locked") : position
        strip.show(i)
        if showing == .contents { followContents() }
    }
    func titleChanged() {
        window.title = document.name
        if pdf != nil { pageChanged() } else { window.subtitle = document.isFileLocked ? tr("Locked") : "" }
        window.document = (URL(fileURLWithPath: document.path), documents.contains(where: \.isEdited))
        markerButton.isEnabled = pdf?.canEdit == true
    }
    func toggleSide() { split.setCollapsed(!split.isCollapsed) }
    /// The choices of the sidebar's menu, and of View.
    var sideItems: [MenuItem] {
        let isPDF = pdf != nil, shown = isSideShown
        func choice(_ title: String, _ new: Side) -> MenuItem { MenuItem(title, state: shown && showing == new ? .on : .off) { [unowned self] in showSide(new) } }
        var items = [choice(tr("Thumbnails"), .pages)]
        if isPDF { items += [choice(tr("Table of Contents"), .contents), choice(tr("Highlights and Notes"), .notes), choice(tr("Bookmarks"), .bookmarks)] }
        items += [.separator, MenuItem(tr("Contact Sheet"), state: isSheet ? .on : .off) { [unowned self] in setSheet(!isSheet) }, .separator,
                  MenuItem(shown ? tr("Hide Sidebar") : tr("Show Sidebar")) { [unowned self] in toggleSide() }]
        return items
    }
    /// All the pages large, in place of the document. Choosing one shows it again.
    func setSheet(_ on: Bool) {
        guard on != isSheet else { return }
        isSheet = on
        sheet.reload()
        sheetScroller.isHidden = !on
        scroller.isHidden = on
        if on { sheet.show(pdf != nil ? desk.current : current) }
        holder.setNeedsLayout()
        window.focus(on ? sheet : desk)
    }
    var isSideShown: Bool { !split.isCollapsed }
    func showSide(_ new: Side?) {
        if let new { showing = new; sideChanged() }
        split.setCollapsed(new == nil)
    }
    private func sideChanged() {
        let isFinding = search?.text.isEmpty == false
        stripScroller.superview!.isHidden = isFinding || showing != .pages
        contentsScroller.superview!.isHidden = isFinding || showing != .contents
        notesScroller.superview!.isHidden = isFinding || showing != .notes
        bookmarksScroller.superview!.isHidden = isFinding || showing != .bookmarks
        if showing == .notes { fillNotes() }
        resultsScroller.superview!.isHidden = !isFinding
        if showing == .contents { followContents() }
    }
    private func fillContents() {
        let entries = pdf?.info.outline ?? []
        contents.lines = entries.map { entry in .init(text: entry.title.split(whereSeparator: \.isWhitespace).joined(separator: " "), note: entry.page.flatMap { pdf?.index(origin: $0) }.map { document.label($0) } ?? "", level: entry.level) }
    }
    // MARK: Highlights, notes and bookmarks

    private var shownNotes: [(page: Int, mark: PDFDocument.Mark)] = [], notesTurn = 0
    /// Every mark and note, page after page, with the words it covers.
    private func fillNotes() {
        guard let pdf else { return }
        notesTurn += 1
        let turn = notesTurn
        if shownNotes.isEmpty { notes.empty = tr("Looking…") }
        pdf.allMarks { [weak self] saved in
            guard let self, turn == notesTurn else { return }
            // Notes not yet saved are among them, in the order of pages.
            let drawn = pdf.drawnNotes.map { one in (index: one.index, mark: PDFDocument.Mark(kind: "note", color: "ffd54a", boxes: [[one.note.points[0].x, one.note.points[0].y, one.note.points[0].x + Drawn.noteSide, one.note.points[0].y + Drawn.noteSide]], text: one.note.text), text: one.note.text) }
            let found = (saved + drawn).enumerated().sorted { ($0.element.index, $0.offset) < ($1.element.index, $1.offset) }.map(\.element)
            shownNotes = found.map { ($0.index, $0.mark) }
            notes.empty = tr("This document has no highlights or notes.")
            notes.lines = found.map { one in
                let words = one.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let kind = switch one.mark.kind { case "underline": tr("Underline"); case "strike": tr("Strikethrough"); case "note": tr("Note"); default: tr("Highlight") }
                return .init(text: words.isEmpty ? kind : words, note: pdf.label(one.index), level: 0)
            }
            notes.setNeedsDisplay()
        }
    }
    private func openNote(_ i: Int) {
        guard let one = shownNotes[safe: i], let box = one.mark.boxes.first, box.count == 4 else { return }
        desk.go(to: one.page, y: pdf?.pages[one.page].quarters == 0 ? box[1] : 0)
    }
    private var shownBookmarks: [PreviewSettings.Bookmark] { PreviewSettings.now.bookmarks.filter { $0.path == document.path }.sorted { $0.page < $1.page } }
    private func fillBookmarks() {
        guard let pdf else { return }
        bookmarks.lines = shownBookmarks.map { .init(text: $0.title, note: pdf.index(origin: $0.page).map(pdf.label) ?? "", level: 0) }
    }
    /// Remembers the page one is at, under the title of the document's contents there, or its number.
    func addBookmark() {
        guard let pdf else { return }
        let origin = pdf.pages[desk.current].origin, path = document.path
        guard !PreviewSettings.now.bookmarks.contains(where: { $0.path == path && $0.page == origin }) else { return showSide(.bookmarks) }
        let entry = pdf.info.outline.last { $0.page.flatMap(pdf.index(origin:)).map { $0 <= desk.current } ?? false }
        let title = entry?.title.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? tr("Page \(pdf.label(desk.current))")
        PreviewSettings.change { $0.bookmarks.append(.init(path: path, page: origin, title: title, date: Date())) }
        fillBookmarks()
        showSide(.bookmarks)
    }
    var isBookmarked: Bool { pdf.map { pdf in PreviewSettings.now.bookmarks.contains { $0.path == document.path && $0.page == pdf.pages[desk.current].origin } } ?? false }
    private func removeBookmark(_ i: Int) {
        guard let mark = shownBookmarks[safe: i] else { return }
        PreviewSettings.change { $0.bookmarks.removeAll { $0 == mark } }
        fillBookmarks()
    }

    // MARK: Sharing

    private func shareMenu() -> Menu {
        let path = document.path, name = document.name
        return Menu([
            MenuItem(tr("Mail"), symbol: .store) { _ = Launcher.run(["xdg-email", "--subject", name, "--attach", path]) },
            MenuItem(tr("Copy"), symbol: .copy) { Clipboard.shared.copy(files: [path]) }, .separator,
            MenuItem(tr("Show in Home"), symbol: .folder) { FilesApp.show([path]) },
        ])
    }

    private func openEntry(_ i: Int) {
        guard let pdf, pdf.info.outline.indices.contains(i) else { return }
        let entry = pdf.info.outline[i]
        follow(.init(box: Rect(0, 0, 0, 0), uri: entry.uri, page: entry.page, y: entry.y))
    }
    /// The last entry that begins before or on this page.
    private func followContents() {
        guard let pdf else { return }
        contents.show(pdf.info.outline.lastIndex { $0.page.flatMap(pdf.index(origin:)).map { $0 <= desk.current } ?? false })
    }
    func follow(_ link: PDFDocument.Link) {
        if let page = link.page.flatMap({ pdf?.index(origin: $0) }) { return desk.go(to: page, y: pdf?.pages[page].quarters == 0 ? link.y ?? 0 : 0) }
        guard let uri = link.uri, let url = URL(string: uri), let scheme = url.scheme?.lowercased() else { return Sound.alert() }
        // A document must not start programs or open files by itself.
        guard ["http", "https", "mailto"].contains(scheme) else { return Alert(tr("This link can’t be opened."), message: uri, style: .warning).show(on: window).activate() }
        _ = Launcher.run(["xdg-open", uri])
    }

    // MARK: Finding

    private var hits: [(origin: Int, range: Range<Int>)] = [], hit: Int?, searchTurn = 0
    private func find(_ text: String) {
        searchTurn += 1
        let turn = searchTurn, pattern = PageText.pattern(text)
        (hits, hit) = ([], nil)
        (desk.found, desk.currentFound) = ([:], nil)
        results.lines = []
        results.empty = pattern.isEmpty ? "" : tr("Searching…")
        sideChanged()
        guard let pdf, !pattern.isEmpty else { return }
        if split.isCollapsed { split.setCollapsed(false) }
        var lines: [PlaceList.Line] = []
        // Page after page, so that the first ones show at once.
        func go(_ i: Int) {
            guard turn == searchTurn, pdf === self.pdf else { return }
            guard i < pdf.count else {
                if lines.count != results.lines.count { results.lines = lines }
                results.empty = tr("Nothing was found.")
                results.setNeedsDisplay()
                return
            }
            let origin = pdf.pages[i].origin, label = pdf.label(i)
            pdf.text(origin: origin, urgency: 0) { page in
                Application.shared.loop.inBackground({ () -> [(Range<Int>, String)] in page?.find(pattern).prefix(2000).map { ($0, page!.surroundings($0)) } ?? [] }) { [weak self] found in
                    guard let self, turn == searchTurn else { return }
                    if !found.isEmpty {
                        let start = hits.count
                        desk.found[origin] = found.enumerated().map { (start + $0.offset, $0.element.0) }
                        hits += found.map { (origin, $0.0) }
                        lines += found.map { .init(text: $0.1, note: label, level: 0) }
                        if hits.count == found.count || lines.count - results.lines.count > 200 { let lead = results.lead; results.lines = lines; results.show(lead) }
                        // The first one after where one is reading.
                        if hit == nil, i >= desk.current { showResult(hits.count - found.count) }
                    }
                    if hits.count > 20_000 { return go(pdf.count) }
                    go(i + 1)
                }
            }
        }
        go(0)
    }
    private func showResult(_ i: Int) {
        guard hits.indices.contains(i), let page = pdf?.index(origin: hits[i].origin) else { return }
        hit = i
        desk.currentFound = i
        if results.lines.indices.contains(i) { results.show(i) }
        desk.reveal(hits[i].range, page: page)
    }
    func findNext(_ by: Int) {
        guard !hits.isEmpty else { return search?.text.isEmpty == false ? Sound.alert() : beginFinding() }
        showResult(((hit ?? (by > 0 ? -1 : 0)) + by + hits.count) % hits.count)
    }
    func beginFinding() { search?.edit() }
    func findSelection() { if let search, desk.hasText { search.text = desk.selectedText.split(whereSeparator: \.isWhitespace).joined(separator: " "); find(search.text) } }
    var canFind: Bool { search != nil }

    // MARK: Changing

    private func stripMenu(_ chosen: IndexSet) -> Menu? {
        guard let pdf else {
            return Menu([MenuItem(tr("Show in Home")) { [unowned self] in FilesApp.show(chosen.map { documents[$0].path }) }, .separator,
                         MenuItem(tr("Remove from Window"), isEnabled: chosen.count < documents.count) { [unowned self] in remove(chosen) }])
        }
        return Menu([MenuItem(tr("Rotate Left"), isEnabled: pdf.canArrange) { pdf.turn(chosen, by: -1) }, MenuItem(tr("Rotate Right"), isEnabled: pdf.canArrange) { pdf.turn(chosen, by: 1) }, .separator,
                     MenuItem(chosen.count == 1 ? tr("Delete Page") : tr("Delete \(chosen.count) Pages", one: "Delete \(chosen.count) Page", count: chosen.count), isEnabled: pdf.canArrange && chosen.count < pdf.count) { pdf.delete(chosen) }, .separator,
                     MenuItem(tr("Insert Page from File…"), isEnabled: canInsert) { [unowned self] in insertFromFile() }, MenuItem(tr("Insert Blank Page"), isEnabled: canInsert) { [unowned self] in insertBlankPage() }])
    }
    /// The pages chosen in the sidebar, or the one in view.
    private var chosenPages: IndexSet { isSideShown && showing == .pages && !strip.selected.isEmpty ? strip.selected : IndexSet([desk.current]) }
    var canDeletePage: Bool { pdf.map { $0.canArrange && chosenPages.count < $0.count } ?? false }
    func deletePage() { pdf?.delete(chosenPages) }
    private func remove(_ chosen: IndexSet) {
        review(chosen.map { documents[$0] }.filter(\.isEdited)) { [weak self] in
            guard let self else { return }
            let now = document, gone = chosen.map { self.documents[$0] }
            let next = gone.contains { $0 === now } ? documents.first { one in !gone.contains { $0 === one } }! : now
            documents.removeAll { one in gone.contains { $0 === one } }
            current = documents.firstIndex { $0 === next }!
            if desk.document !== next { desk.document = next; desk.firstShown() }
            strip.reload()
            strip.show(current)
            titleChanged()
        }
    }
    func rotate(_ quarters: Int) {
        if let picture { return picture.canEdit ? picture.turn(quarters > 0 ? .right : .left) : Sound.alert() }
        guard let pdf, pdf.canArrange else { return Sound.alert() }
        pdf.turn(strip.selected.contains(desk.current) ? strip.selected : [desk.current], by: quarters)
    }
    var canRotate: Bool { picture?.canEdit ?? (pdf?.canArrange == true) }
    var highlightItems: [MenuItem] {
        Inks.menu(Inks.marks, PreviewSettings.now.highlight) { [unowned self] hex in PreviewSettings.change { $0.highlight = hex }; if desk.hasText { mark("highlight") } }
            + [.separator, MenuItem(tr("Underline"), isEnabled: desk.hasText) { [unowned self] in mark("underline") }, MenuItem(tr("Strikethrough"), isEnabled: desk.hasText) { [unowned self] in mark("strike") }]
    }
    func mark(_ kind: String) {
        guard pdf?.canEdit == true else { return Sound.alert() }
        guard desk.hasText else { return Alert(tr("Select some text first."), message: tr("Then this button marks it. Its other colors are in its menu, with the right mouse button or two fingers.")).show(on: window).activate() }
        desk.mark(kind, kind == "highlight" ? PreviewSettings.now.highlight : "e5484d")
    }
    func refreshMarkup() { markup.refresh() }
    func reloadStrip() { strip.reload(); sheet.reload() }
    func toggleMarkup() {
        markup.isHidden.toggle()
        markupButton.isOn = !markup.isHidden
        if markup.isHidden { desk.endText(); desk.tool = .select }
        markup.refresh()
        holder.setNeedsLayout()
    }
    func choose(_ tool: Desk.Tool) { desk.tool = tool; markup.refresh(); window.focus(desk) }
    var isMarkupShown: Bool { !markup.isHidden }

    // MARK: Saving

    /// Asks about documents one after the other, and goes on when all are saved or given up.
    func review(_ edited: [Document], _ done: @escaping () -> Void) {
        guard let document = edited.first else { return done() }
        if let i = documents.firstIndex(where: { $0 === document }) { show(i) }
        window.activate()
        let next = { [weak self] in self?.review(Array(edited.dropFirst()), done) ?? () }
        Alert(tr("Do you want to save the changes you made to “\(document.name)”?"), message: tr("Your changes will be lost if you don’t save them."), style: .warning)
            .button(tr("Save")) { [weak self] in self?.save(document, then: next) }
            .button(tr("Don’t Save"), role: .destructive) { next() }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// `then` runs only if it was saved.
    func save(_ document: Document, then: @escaping () -> Void = {}) {
        desk.endText()
        // Formats that can only be read.
        if let picture = document as? PictureDocument, !picture.canSave { return export(picture, then: then) }
        let write = { [weak self] in
            document.save { problem in
                guard let problem else { return then() }
                guard let self else { return }
                Alert(problem.title, message: problem.message, style: .warning).button(tr("OK"), role: .cancel).button(tr("Save a Copy…")) { self.export(document, then: then) }.show(on: self.window)
            }
        }
        guard document.isStale else { return write() }
        Alert(tr("“\(document.name)” was changed by another app."), message: tr("Saving replaces what it contains now with your version."), style: .warning)
            .button(tr("Save Anyway"), role: .destructive) { write() }.button(tr("Cancel"), role: .cancel).show(on: window)
    }

    /// Places the bar for drawing, and the pages below it.
    private final class Holder: View {
        unowned var owner: PreviewWindow!
        override func layout() {
            var top = window?.titleBarHeight ?? 0
            if !owner.markup.isHidden { owner.markup.frame = Rect(0, top, bounds.width, MarkupBar.height); top += MarkupBar.height }
            owner.scroller.frame = Rect(0, top, bounds.width, max(0, bounds.height - top))
            owner.sheetScroller.frame = owner.scroller.frame
        }
    }
    /// Holds all of the window: undoing and dropping files mean the same everywhere in it.
    private final class Root: View {
        unowned var owner: PreviewWindow!
        private let inner: View
        init(_ inner: View) { self.inner = inner; super.init(); addSubview(inner) }
        override func layout() { if let superview { frame = superview.bounds }; inner.frame = bounds }
        override func canPerform(_ command: EditCommand) -> Bool { command == .undo && owner.document.undoTitle != nil || command == .redo && owner.document.redoTitle != nil }
        override func perform(_ command: EditCommand) { owner.desk.endText(); if command == .undo { owner.document.undo() } else { owner.document.redo() } }
        override func title(of command: EditCommand) -> String? {
            command == .undo ? owner.document.undoTitle.map { tr("Undo \($0)") } : command == .redo ? owner.document.redoTitle.map { tr("Redo \($0)") } : nil
        }
        override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
        override func dropped(_ files: [String], _ drop: Drop) { PreviewWindow.open(files) }
    }
}
