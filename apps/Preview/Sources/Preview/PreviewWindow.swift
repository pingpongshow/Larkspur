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
    private let strip = Strip(), contents = PlaceList(), results = PlaceList(), side = View(), markup: MarkupBar
    private let stripScroller: ScrollView, contentsScroller: ScrollView, resultsScroller: ScrollView
    private let search: SearchField?, pageButton = PageButton(), sideButton: ToolbarButton, markerButton: ToolbarButton, markupButton: ToolbarButton
    enum Side { case pages, contents }
    private(set) var showing = Side.pages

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
                if !found.isEmpty, case let window = place(found, token), isMarkup, !window.isMarkupShown { window.toggleMarkup() }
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
        scroller.background = { $0.windowBackground.mixed(with: $0.text, 0.07) }
        desk.scroller = scroller
        desk.arrangement = PreviewSettings.now.arrangement
        desk.firstShown()
        markup = MarkupBar(desk)
        markup.isHidden = true
        (stripScroller, contentsScroller, resultsScroller) = (ScrollView(strip), ScrollView(contents), ScrollView(results))
        search = isPDF ? SearchField() : nil
        sideButton = ToolbarButton(.sidebar, tr("Sidebar")) {}
        markerButton = ToolbarButton(.marker, tr("Highlight")) {}
        markupButton = ToolbarButton(.pen, tr("Markup")) {}
        let smaller = ToolbarButton(.zoomOut, tr("Zoom Out")) {}, larger = ToolbarButton(.zoomIn, tr("Zoom In")) {}, turn = ToolbarButton(.rotateLeft, tr("Rotate Left")) {}
        let toolbar = Toolbar(leading: [sideButton], trailing: (isPDF ? [pageButton] : []) + [smaller, larger, isPDF ? markerButton : markupButton, turn], search: search)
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
        for view in [scroller, markup] as [View] { holder.addSubview(view) }
        for view in [stripScroller, contentsScroller, resultsScroller] { side.addSubview(Filling(view)) }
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
        pageButton.action = { [unowned self] in goToPage() }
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
        strip.onOpen = { [unowned self] i in if isPDF { desk.go(to: i) } else { show(i) } }
        strip.menu = { [unowned self] in stripMenu($0) }
        if let pdf, pdf.canArrange {
            strip.onMove = { [unowned self] in self.pdf?.move($0, to: $1) }
            strip.onDelete = { [unowned self] in self.pdf?.delete($0) }
        }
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
            guard document === self.document else { return }
            desk.selectNothing()
            desk.looksChanged(nil)
            desk.show(desk.fit)
            desk.scroller.setNeedsLayout()
            pageChanged()
        }
        document.onLook = { [unowned self, unowned document] ids in
            if ids?.isEmpty != true { strip.setNeedsDisplay() }
            if document === self.document { desk.looksChanged(ids) }
        }
        document.onReplaced = { [unowned self, unowned document] in if !document.isEdited { reload(document) } }
    }
    /// Reads it again, and stays at the same page.
    private func reload(_ old: Document) {
        func put(_ new: Document?) {
            guard let new, let i = documents.firstIndex(where: { $0 === old }) else { return }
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
        }
        if let pdf = old as? PDFDocument { pdf.reopen { put($0) } } else { PictureDocument.open(old.path) { new, _ in put(new) } }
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
    private func pageChanged() {
        guard let pdf else { return }
        let i = max(0, min(pdf.count - 1, desk.current)), label = pdf.label(i)
        pageButton.text = label == "\(i + 1)" ? tr("\(i + 1) of \(pdf.count)") : tr("\(label) (\(i + 1) of \(pdf.count))")
        strip.show(i)
        if showing == .contents { followContents() }
    }
    private func titleChanged() {
        window.title = document.name
        window.document = (URL(fileURLWithPath: document.path), documents.contains(where: \.isEdited))
        markerButton.isEnabled = pdf?.canEdit == true
    }
    func toggleSide() { split.setCollapsed(!split.isCollapsed) }
    var isSideShown: Bool { !split.isCollapsed }
    func showSide(_ new: Side?) {
        if let new { showing = new; sideChanged() }
        split.setCollapsed(new == nil)
    }
    private func sideChanged() {
        let isFinding = search?.text.isEmpty == false
        stripScroller.superview!.isHidden = isFinding || showing != .pages
        contentsScroller.superview!.isHidden = isFinding || showing != .contents
        resultsScroller.superview!.isHidden = !isFinding
        if showing == .contents { followContents() }
    }
    private func fillContents() {
        let entries = pdf?.info.outline ?? []
        contents.lines = entries.map { entry in .init(text: entry.title.split(whereSeparator: \.isWhitespace).joined(separator: " "), note: entry.page.flatMap { pdf?.index(origin: $0) }.map { document.label($0) } ?? "", level: entry.level) }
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
            return Menu([MenuItem(tr("Show in Files")) { [unowned self] in FilesApp.show(chosen.map { documents[$0].path }) }, .separator,
                         MenuItem(tr("Remove from Window"), isEnabled: chosen.count < documents.count) { [unowned self] in remove(chosen) }])
        }
        return Menu([MenuItem(tr("Rotate Left"), isEnabled: pdf.canArrange) { pdf.turn(chosen, by: -1) }, MenuItem(tr("Rotate Right"), isEnabled: pdf.canArrange) { pdf.turn(chosen, by: 1) }, .separator,
                     MenuItem(chosen.count == 1 ? tr("Delete Page") : tr("Delete \(chosen.count) Pages", one: "Delete \(chosen.count) Page", count: chosen.count), isEnabled: pdf.canArrange && chosen.count < pdf.count) { pdf.delete(chosen) }])
    }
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
