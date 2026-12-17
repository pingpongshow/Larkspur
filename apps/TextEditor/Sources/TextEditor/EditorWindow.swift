import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A window with one document, or several in tabs.
final class EditorWindow {
    private(set) static var all: [EditorWindow] = []
    static var front: EditorWindow? { all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }

    let window: Window
    private(set) var tabs: [Document] = [], current = 0
    private let bar = TabBar(), find = FindBar(), status = StatusBar(), holder = Holder(), format = FormatBar()
    var document: Document { tabs[current] }

    // MARK: Opening

    @discardableResult
    static func new(inTab: Bool = false) -> EditorWindow {
        let used = Set(all.flatMap(\.tabs).filter { $0.path == nil }.map(\.name))
        let number = (1...).first { !used.contains($0 == 1 ? tr("Untitled") : tr("Untitled \($0)")) }!
        return place(Document(number: number), inTab: inTab)
    }
    @discardableResult
    static func place(_ document: Document, inTab: Bool) -> EditorWindow {
        if inTab, let front = front ?? all.last { front.add(document); return front }
        let window = EditorWindow(document)
        all.append(window)
        return window
    }
    /// Shows files, each only once however often it is opened.
    static func open(_ paths: [String], token: String? = nil) {
        for path in paths {
            if let (window, i) = find(path) { window.select(i); window.window.activate(token: token); continue }
            read(path) { document in
                EditorSettings.opened(path)
                // An empty window makes room for what one wants to see.
                if let front, front.document.isUntouched { front.replace(document); front.window.activate(token: token); return }
                place(document, inTab: EditorSettings.now.opens == .tabs).window.activate(token: token)
            }
        }
    }
    private static func find(_ path: String) -> (EditorWindow, Int)? {
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        for window in all {
            if let i = window.tabs.firstIndex(where: { $0.path.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == real } ?? false }) { return (window, i) }
        }
        return nil
    }
    private static func read(_ path: String, _ done: @escaping (Document) -> Void) {
        let name = (path as NSString).lastPathComponent
        func fail(_ message: String) { Alert(tr("“\(name)” can’t be opened."), message: message, style: .warning).show() }
        var info = stat()
        guard stat(path, &info) == 0 else {
            EditorSettings.change { $0.recent.removeAll { $0 == path } }
            return fail(tr("It can’t be found."))
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return fail(info.st_mode & S_IFMT == S_IFDIR ? tr("It is a folder.") : tr("It isn’t a file with text.")) }
        guard let data = FileManager.default.contents(atPath: path) else { return fail(tr("You don’t have permission to read it.")) }
        func show() {
            do { done(try Document(path: path, data)) }
            catch let problem as TextFile.Problem { Alert(problem.title, message: problem.message, style: .warning).show() }
            catch { fail(error.localizedDescription) }
        }
        if TextFile.looksBinary(data) {
            Alert(tr("“\(name)” doesn’t look like text."), message: tr("Opened as text it shows strange characters, and saving it could damage it."), style: .warning)
                .button(tr("Cancel"), role: .cancel).button(tr("Open Anyway")) { show() }.show()
        } else if data.count > 100_000_000 {
            Alert(tr("“\(name)” is very large."), message: tr("Opening and changing it can take a while."), style: .warning).button(tr("Open"), action: show).button(tr("Cancel"), role: .cancel).show()
        } else { show() }
    }
    static func askToOpen() {
        let folder = front?.document.path.map { ($0 as NSString).deletingLastPathComponent }
        FileDialog.open(tr("Open"), [.init(tr("All Files"))], in: folder, on: front?.window) { if let files = $0?.files { open(files) } }
    }

    private init(_ document: Document) {
        window = Window(title: document.name, size: Size(720, 560), minimumSize: Size(320, 160))
        holder.owner = self
        (bar.isHidden, find.isHidden) = (true, true)
        for view in [bar, format, find, status] as [View] { holder.addSubview(view) }
        window.content.addSubview(Filling(holder))
        bar.onSelect = { [unowned self] in select($0) }
        bar.onClose = { [unowned self] in askToClose($0) }
        bar.onNew = { Self.new(inTab: true) }
        bar.onMove = { [unowned self] from, to in
            tabs.insert(tabs.remove(at: from), at: to)
            current = bar.selected
        }
        bar.menu = { [unowned self] i in tabMenu(tabs[i]) }
        find.onChange = { [unowned self] in search(moves: true) }
        find.onNext = { [unowned self] in findNext(up: $0) }
        find.onDone = { [unowned self] in endFinding() }
        find.onReplace = { [unowned self] in replaceOne() }
        find.onReplaceAll = { [unowned self] in replaceAll() }
        status.encoding.menu = { [unowned self] in Menu(encodingItems) }
        status.ending.menu = { [unowned self] in Menu(endingItems) }
        status.tabs.menu = { [unowned self] in Menu(tabItems) }
        window.shouldClose = { [unowned self] in
            guard tabs.contains(where: \.isEdited) else { return true }
            review(tabs.filter(\.isEdited)) { [unowned self] in window.close() }
            return false
        }
        window.onClose = { [unowned self] in
            tabs.forEach { $0.dropDraft() }
            Self.all.removeAll { $0 === self }
        }
        add(document)
    }
    private func tabMenu(_ document: Document) -> Menu {
        Menu([
            MenuItem(tr("New Tab")) { Self.new(inTab: true) }, .separator,
            MenuItem(tr("Close Tab")) { [unowned self, unowned document] in if let i = index(of: document) { askToClose(i) } },
            MenuItem(tr("Close Other Tabs"), isEnabled: tabs.count > 1) { [unowned self, unowned document] in
                let others = tabs.filter { $0 !== document }
                review(others.filter(\.isEdited)) { [unowned self] in for other in others { if let i = index(of: other) { close(i) } } }
            }, .separator,
            MenuItem(tr("Move Tab to New Window"), isEnabled: tabs.count > 1) { [unowned self, unowned document] in if let i = index(of: document) { moveToWindow(i) } },
            MenuItem(tr("Show in Home"), isEnabled: document.path != nil) { [unowned document] in if let path = document.path { FilesApp.show([path]) } },
        ])
    }

    // MARK: Tabs

    private func connect(_ document: Document) {
        document.onChange = { [unowned self] in titlesChanged() }
        document.onText = { [unowned self, unowned document] in if document === self.document { textChanged() } }
        document.onSelect = { [unowned self, unowned document] in if document === self.document { selectionChanged() } }
        document.rich.onRichChange = { [unowned self, unowned document] in if document === self.document { format.update() } }
    }
    func add(_ document: Document) {
        connect(document)
        let at = tabs.isEmpty ? 0 : current + 1
        tabs.insert(document, at: at)
        show(at)
    }
    private func disconnect(_ document: Document) { (document.onChange, document.onText, document.onSelect, document.rich.onRichChange) = ({}, {}, {}, {}) }
    private func replace(_ document: Document) {
        disconnect(self.document)
        self.document.plainScroller.removeFromSuperview()
        self.document.richScroller.removeFromSuperview()
        connect(document)
        tabs[current] = document
        show(current)
    }
    private func index(of document: Document) -> Int? { tabs.firstIndex { $0 === document } }
    func select(_ i: Int) { if tabs.indices.contains(i), i != current { show(i) } else { window.focus(document.field) } }
    func step(_ by: Int) { select((current + by + tabs.count) % tabs.count) }
    private func show(_ i: Int) {
        current = i
        for (j, tab) in tabs.enumerated() {
            for scroller in [tab.plainScroller, tab.richScroller] where scroller.superview != nil && (j != i || scroller !== tab.scroller) { scroller.removeFromSuperview() }
        }
        if document.scroller.superview == nil { holder.addSubview(document.scroller) }
        format.text = document.rich
        format.isHidden = !document.isRich
        format.update()
        window.onCloseTab = tabs.count > 1 ? { [unowned self] in askToClose(current) } : nil
        bar.isHidden = tabs.count < 2
        holder.setNeedsLayout()
        titlesChanged()
        if !find.isHidden { search(moves: false) }
        selectionChanged()
        window.focus(document.field)
    }
    func askToClose(_ i: Int) {
        let document = tabs[i]
        guard document.isEdited else { return close(i) }
        review([document]) { [unowned self, unowned document] in if let i = index(of: document) { close(i) } }
    }
    private func close(_ i: Int) {
        guard tabs.count > 1 else { return window.close() }
        take(i).dropDraft()
    }
    /// Removes a tab. Its text loses the keyboard on the way, which must not
    /// reach this window any more.
    private func take(_ i: Int) -> Document {
        let document = tabs.remove(at: i)
        disconnect(document)
        document.plainScroller.removeFromSuperview()
        document.richScroller.removeFromSuperview()
        show(i < current ? current - 1 : min(current, tabs.count - 1))
        return document
    }
    func moveToWindow(_ i: Int) {
        guard tabs.count > 1 else { return }
        Self.place(take(i), inTab: false)
    }
    private func titlesChanged() {
        guard tabs.indices.contains(current) else { return }
        // Two of the same name are told apart by their folders.
        func title(_ document: Document) -> String {
            let same = tabs.contains { $0 !== document && $0.name == document.name }
            guard same, let path = document.path else { return document.name }
            return document.name + " — " + (((path as NSString).deletingLastPathComponent) as NSString).lastPathComponent
        }
        window.title = document.name
        window.document = (document.path.map { URL(fileURLWithPath: $0) }, document.isEdited)
        if tabs.count > 1 { bar.show(tabs.map { .init(ObjectIdentifier($0), title($0), hasNews: $0.isEdited) }, selected: current) }
        for choice in [status.encoding, status.ending, status.tabs] { choice.isHidden = document.isRich }
        status.encoding.text = document.encoding.title
        status.ending.text = document.ending.title
        status.tabs.text = document.tabs.usesSpaces ? tr("Spaces: \(document.tabs.width)") : tr("Tabs: \(document.tabs.width)")
    }
    static func settingsChanged() {
        for window in all {
            window.tabs.forEach { $0.settingsChanged() }
            window.holder.setNeedsLayout()
        }
    }

    // MARK: Saving

    /// Asks about documents one after the other, and goes on when all are
    /// saved or given up.
    func review(_ edited: [Document], _ done: @escaping () -> Void) {
        guard let document = edited.first else { return done() }
        if let i = index(of: document) { select(i) }
        window.activate()
        let next = { [weak self] in self?.review(Array(edited.dropFirst()), done) ?? () }
        Alert(tr("Do you want to save the changes you made to “\(document.name)”?"), message: tr("Your changes will be lost if you don’t save them."), style: .warning)
            .button(tr("Save")) { [weak self] in self?.save(document, then: next) }
            .button(tr("Don’t Save"), role: .destructive) { next() }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
    /// `then` runs only if it was saved.
    func save(_ document: Document, then: @escaping () -> Void = {}) {
        // Made plain or rich since, it needs a name of that kind.
        guard let path = document.path, document.fitsItsFile else { return saveAs(document, then: then) }
        guard !document.isStale else {
            Alert(tr("“\(document.name)” was changed by another app."), message: tr("Saving replaces what it contains now with your version."), style: .warning)
                .button(tr("Save Anyway"), role: .destructive) { [weak self] in self?.write(document, path, then) }
                .button(tr("Cancel"), role: .cancel).button(tr("Save As…")) { [weak self] in self?.saveAs(document, then: then) }.show(on: window)
            return
        }
        write(document, path, then)
    }
    private func write(_ document: Document, _ path: String, as encoding: TextEncoding? = nil, _ then: @escaping () -> Void) {
        do {
            try document.save(to: path, as: encoding)
            then()
        } catch let problem as TextFile.Problem {
            let alert = Alert(problem.title, message: problem.message, style: .warning)
            if problem.message == Document.cannotEncode {
                alert.button(tr("Save as UTF-8")) { [weak self] in self?.write(document, path, as: .utf8, then) }.button(tr("Cancel"), role: .cancel)
            } else { alert.button(tr("OK"), role: .cancel).button(tr("Save As…")) { [weak self] in self?.saveAs(document, then: then) } }
            alert.show(on: window)
        } catch { Alert(tr("“\(document.name)” can’t be saved."), message: error.localizedDescription, style: .warning).show(on: window) }
    }
    func saveAs(_ document: Document, then: @escaping () -> Void = {}) {
        let encodings = TextEncoding.all.map(\.encoding), chosen = encodings.firstIndex(of: document.encoding) ?? 0
        let kind = FileDialog.Choice("format", tr("File Format"), options: [("rich", tr("Rich Text Document")), ("plain", tr("Plain Text"))], selected: document.isRich ? "rich" : "plain")
        let choice = FileDialog.Choice("encoding", tr("Plain Text Encoding"), options: TextEncoding.all.enumerated().map { ("\($0)", $1.title) }, selected: "\(chosen)")
        let folder = document.path.map { ($0 as NSString).deletingLastPathComponent }
        FileDialog.save(tr("Save"), name: Self.name(document.name, rich: document.isRich, fresh: document.path == nil), in: folder, choices: [kind, choice], on: window) { [weak self] answer in
            guard let self, let answer, var path = answer.files.first else { return }
            let encoding = answer.choices["encoding"].flatMap(Int.init).flatMap { encodings.indices.contains($0) ? encodings[$0] : nil }
            let rich = (answer.choices["format"] ?? (document.isRich ? "rich" : "plain")) == "rich"
            path = (path as NSString).deletingLastPathComponent + "/" + Self.name((path as NSString).lastPathComponent, rich: rich, fresh: false)
            let go = { [weak self] in self?.write(document, path, as: encoding, then) ?? () }
            if rich, !document.isRich { document.makeRich(); show(current); return go() }
            if !rich, document.isRich {
                // As in TextEdit: plain text loses what makes it rich, so one is asked first.
                Alert(tr("Convert this document to plain text?"), message: tr("Making a rich text document plain will lose all text styles (such as fonts and colors)."), style: .warning)
                    .button(tr("OK")) { [weak self] in document.makePlain(); self?.show(self?.current ?? 0); go() }
                    .button(tr("Cancel"), role: .cancel).show(on: window)
                return
            }
            go()
        }
    }
    /// A name with the ending that its kind of file needs.
    static func name(_ name: String, rich: Bool, fresh: Bool) -> String {
        let ending = (name as NSString).pathExtension.lowercased(), bare = (name as NSString).deletingPathExtension
        if rich { return Document.richEndings.contains(ending) ? name : (ending == "txt" ? bare : name) + ".rtf" }
        if Document.richEndings.contains(ending) { return bare + ".txt" }
        return fresh && ending.isEmpty ? name + ".txt" : name
    }

    // MARK: Plain and rich

    /// Format › Make Plain Text, after asking if it would lose something.
    func makePlain() {
        let document = document
        guard document.isRich else { return }
        let plain = document.rich.richText == RichText(document.rich.text)
        guard !plain else { document.makePlain(); return show(current) }
        Alert(tr("Convert this document to plain text?"), message: tr("Making a rich text document plain will lose all text styles (such as fonts and colors)."), style: .warning)
            .button(tr("OK")) { [weak self] in document.makePlain(); if let self, self.document === document { show(current) } }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
    func makeRich() {
        guard !document.isRich else { return }
        document.makeRich()
        show(current)
    }
    func duplicate() {
        let used = Set(Self.all.flatMap(\.tabs).map(\.name)), source = document
        let number = (1...).first { n in !used.contains(source.duplicate(number: n).name) }!
        Self.place(source.duplicate(number: number), inTab: false).window.activate()
    }
    func rename() {
        guard let path = document.path else { return }
        let document = document, old = (path as NSString).lastPathComponent, field = TextField(old)
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("Rename “\(old)”"))
        alert.extra = field
        alert.button(tr("Rename")) { [weak self] in
            let name = field.text.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name != old else { return }
            self?.move(document, to: (path as NSString).deletingLastPathComponent + "/" + name)
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace) && !$0.contains("/")) }
        alert.show(on: window)
        // The name without its ending is chosen, as one usually changes that.
        let bare = (old as NSString).deletingPathExtension.utf16.count
        Application.shared.loop.schedule(after: 0) { field.select(0..<bare) }
    }
    func moveTo() {
        guard let path = document.path else { return }
        let document = document
        FileDialog.openFolder(tr("Move To"), in: (path as NSString).deletingLastPathComponent, on: window) { [weak self] folder in
            guard let folder else { return }
            self?.move(document, to: folder + "/" + (path as NSString).lastPathComponent)
        }
    }
    private func move(_ document: Document, to new: String) {
        guard let old = document.path, new != old else { return }
        let name = (new as NSString).lastPathComponent
        guard !FileManager.default.fileExists(atPath: new) else {
            Alert(tr("“\(name)” exists already."), message: tr("Choose another name."), style: .warning).show(on: window)
            return
        }
        do { try FileManager.default.moveItem(atPath: old, toPath: new) }
        catch {
            Alert(tr("“\((old as NSString).lastPathComponent)” can’t be moved."), message: tr("You may not be allowed to change the folder it is in."), style: .warning).show(on: window)
            return
        }
        document.moved(to: new)
    }
    func revert() {
        let document = document
        Alert(tr("Do you want to go back to the saved version of “\(document.name)”?"), message: tr("What you changed since then will be lost."), style: .warning)
            .button(tr("Revert"), role: .destructive) { [weak self] in self?.reload(document) }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    private func reload(_ document: Document, as encoding: TextEncoding? = nil) {
        do { try document.reload(as: encoding) }
        catch let problem as TextFile.Problem { Alert(problem.title, message: problem.message, style: .warning).show(on: window) }
        catch { Sound.alert() }
    }

    // MARK: How the text is kept

    private func choice(_ title: String, _ isOn: Bool, _ action: @escaping () -> Void) -> MenuItem { MenuItem(title, state: isOn ? .on : .off, action: action) }
    var encodingItems: [MenuItem] {
        let document = document
        func list(_ action: @escaping (TextEncoding) -> Void) -> Menu { Menu(TextEncoding.all.map { title, encoding in choice(title, encoding == document.encoding) { action(encoding) } }) }
        let reopen = MenuItem(tr("Reopen With"), submenu: list { [unowned self, unowned document] encoding in
            guard document.isEdited else { return reload(document, as: encoding) }
            Alert(tr("Do you want to read “\(document.name)” again?"), message: tr("What you changed since you saved it will be lost."), style: .warning)
                .button(tr("Read Again"), role: .destructive) { [weak self] in self?.reload(document, as: encoding) }.button(tr("Cancel"), role: .cancel).show(on: window)
        })
        reopen.isEnabled = document.path != nil
        return [reopen, MenuItem(tr("Save With"), submenu: list { [unowned self, unowned document] encoding in
            if encoding.encode(document.text) == nil {
                return Alert(tr("This text can’t be saved as \(encoding.title)."), message: Document.cannotEncode, style: .warning).show(on: window).activate()
            }
            document.set(encoding)
        })]
    }
    var endingItems: [MenuItem] { LineEnding.allCases.map { ending in choice(ending.title, ending == document.ending) { [unowned self] in document.set(ending) } } }
    var tabItems: [MenuItem] {
        let now = document.tabs
        return [choice(tr("Use Tabs"), !now.usesSpaces) { [unowned self] in document.tabs.usesSpaces = false }, choice(tr("Use Spaces"), now.usesSpaces) { [unowned self] in document.tabs.usesSpaces = true }, .separator]
            + Set(EditorSettings.widths + [now.width]).sorted().map { width in choice(tr("\(width) Columns", one: "\(width) Column", count: width), width == now.width) { [unowned self] in document.tabs.width = width } }
    }

    // MARK: Finding

    private var searching = 0, delayed: EventLoop.Timer?
    private static let queue = DispatchQueue(label: "search", qos: .userInitiated)

    /// Marks all places. `moves` goes to the nearest one, as while one types.
    private func search(moves: Bool) {
        searching += 1
        delayed?.cancel()
        let pattern = find.pattern, text = document.text, turn = searching, loop = Application.shared.loop
        guard !pattern.text.isEmpty else { return found([], moves: false) }
        if pattern.isExpression, (try? pattern.compiled()) == nil {
            document.marks = []
            return find.show(tr("Not a valid expression"), found: 0)
        }
        if text.utf8.count < 300_000 { return found(pattern.matches(in: text), moves: moves) }
        // A long text is searched beside, so that one can go on typing.
        document.marks = []
        Self.queue.async {
            let ranges = pattern.matches(in: text)
            loop.post { [weak self] in if let self, searching == turn { found(ranges, moves: moves) } }
        }
    }
    private func found(_ ranges: [Range<Int>], moves: Bool) {
        let view = document
        view.marks = ranges
        if moves, !ranges.isEmpty { go(to: nearest(from: view.selectedRange.lowerBound)) } else { showCount() }
    }
    private func nearest(from offset: Int) -> Int {
        let marks = document.marks
        var (low, high) = (0, marks.count)
        while low < high { let middle = (low + high) / 2; if marks[middle].lowerBound < offset { low = middle + 1 } else { high = middle } }
        return low < marks.count ? low : 0
    }
    private func go(to i: Int) {
        document.reveal(document.marks[i])
        showCount()
    }
    private func showCount() {
        guard !find.isHidden else { return }
        let view = document, marks = view.marks, selection = view.selectedRange
        guard !find.pattern.text.isEmpty else { return find.show("", found: 0) }
        guard !marks.isEmpty else { return find.show(tr("Not found"), found: 0) }
        let here = nearest(from: selection.lowerBound)
        view.currentMark = marks[here] == selection ? here : nil
        find.show(view.currentMark.map { tr("\($0 + 1) of \(marks.count)") } ?? tr("\(marks.count) found", one: "\(marks.count) found", count: marks.count), found: marks.count)
    }
    private func textChanged() {
        guard !find.isHidden, !find.pattern.text.isEmpty else { return }
        if document.text.utf8.count < 300_000 { return search(moves: false) }
        // The old places are wrong now.
        searching += 1
        document.marks = []
        delayed?.cancel()
        delayed = Application.shared.loop.schedule(after: 0.3) { [weak self] in self?.search(moves: false) }
    }
    private func selectionChanged() {
        let view = document, selection = view.selectedRange, (line, column) = view.position(of: selection.lowerBound)
        var text = tr("Line \(line), Column \(column)")
        if !selection.isEmpty {
            let count = selection.count < 1_000_000 ? view.selectedText.count : selection.count
            text = tr("Line \(line), Column \(column) — \(count.formatted()) characters selected", one: "Line \(line), Column \(column) — \(count.formatted()) character selected", count: count)
        }
        status.show(text)
        if document.isRich { format.update() }
        if !find.isHidden, !view.marks.isEmpty { showCount() }
    }

    func beginFinding(replaces: Bool = false) {
        let wasHidden = find.isHidden
        find.isHidden = false
        if replaces || wasHidden { find.replaces = replaces }
        // What is selected is often what one looks for.
        let selected = document.selectedText
        if wasHidden, !selected.isEmpty, selected.count < 200, !selected.contains("\n") { find.set(selected) }
        holder.setNeedsLayout()
        find.edit()
        search(moves: false)
    }
    func findNext(up: Bool) {
        let view = document, marks = view.marks
        if find.isHidden, !find.pattern.text.isEmpty {
            find.isHidden = false
            holder.setNeedsLayout()
            search(moves: true)
            return
        }
        if find.isHidden { return beginFinding() }
        guard !marks.isEmpty else { return Sound.alert() }
        let selection = view.selectedRange, next = nearest(from: selection.lowerBound)
        if up {
            let before = marks[next].lowerBound >= selection.lowerBound ? next - 1 : marks.count - 1
            go(to: (before + marks.count) % marks.count)
        } else { go(to: marks[next] == selection ? (next + 1) % marks.count : next) }
    }
    func findSelection() {
        let text = document.selectedText
        guard !text.isEmpty else { return }
        find.isHidden = false
        find.set(text)
        holder.setNeedsLayout()
        search(moves: false)
    }
    func endFinding() {
        find.isHidden = true
        searching += 1
        (document.marks, document.currentMark) = ([], nil)
        holder.setNeedsLayout()
        window.focus(document.field)
    }
    private func replaceOne() {
        let view = document
        // First show what would be replaced.
        guard let here = view.currentMark else { return findNext(up: false) }
        let places = find.pattern.replacements(for: [view.marks[here]], in: view.text, with: find.replacement)
        guard let place = places.first else { return }
        let end = place.range.lowerBound + place.text.utf16.count
        view.replace(places, selecting: end..<end)
        if !view.marks.isEmpty { go(to: nearest(from: end)) }
    }
    private func replaceAll() {
        let view = document, places = find.pattern.replacements(for: view.marks, in: view.text, with: find.replacement)
        guard !places.isEmpty else { return Sound.alert() }
        let start = view.selectedRange.lowerBound
        // Where the caret was, by what changed before it.
        let moved = places.prefix { $0.range.upperBound <= start }.reduce(0) { $0 + $1.text.utf16.count - $1.range.count }
        view.replace(places, selecting: start + moved..<start + moved)
        find.show(tr("\(places.count) replaced", one: "\(places.count) replaced", count: places.count), found: view.marks.count)
    }

    // MARK: Other commands

    func goToLine() {
        let view = document, field = TextField("\(view.position(of: view.selectedRange.lowerBound).line)")
        field.accessibilityLabel = tr("Line")
        let alert = Alert(tr("Go to Line"), message: tr("1 to \(view.lineCount.formatted())"))
        alert.extra = field
        alert.button(tr("Go")) { [weak view] in
            guard let view, let line = Int(field.text.trimmingCharacters(in: .whitespaces)), let range = view.range(ofLine: max(1, min(view.lineCount, line))) else { return Sound.alert() }
            view.reveal(range.lowerBound..<range.lowerBound)
        }.button(tr("Cancel"), role: .cancel).show(on: window)
        field.window?.focus(field)
        field.selectAll()
    }
    /// Changes the letters of what is selected, or of the word at the caret.
    func transform(_ change: (String) -> String) {
        let view = document
        if view.selectedRange.isEmpty { view.selectWord() }
        let range = view.selectedRange, new = change(view.selectedText)
        guard !range.isEmpty, new != view.selectedText else { return }
        view.replace([(range, new)], selecting: range.lowerBound..<range.lowerBound + new.utf16.count)
    }

    /// Places the bars, and the text between them. Files dropped here open.
    private final class Holder: View {
        unowned var owner: EditorWindow!
        override func layout() {
            var y = 0.0, bottom = bounds.height
            if !owner.bar.isHidden { owner.bar.frame = Rect(0, 0, bounds.width, TabBar.height); y = TabBar.height }
            if !owner.format.isHidden { owner.format.frame = Rect(0, y, bounds.width, FormatBar.height); y += FormatBar.height }
            if !owner.find.isHidden { owner.find.frame = Rect(0, y, bounds.width, owner.find.height); y += owner.find.height }
            owner.status.isHidden = !EditorSettings.now.showsStatus
            if !owner.status.isHidden { bottom -= StatusBar.height; owner.status.frame = Rect(0, bottom, bounds.width, StatusBar.height) }
            owner.document.scroller.frame = Rect(0, y, bounds.width, max(0, bottom - y))
        }
        override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
        override func dropped(_ files: [String], _ drop: Drop) { EditorWindow.open(files) }
    }

    /// The text as it is on paper: in the editor's typeface, no larger than 11 points.
    private var printPages: PrintPages {
        let pages = PrintPages(title: document.name)
        let now = EditorSettings.now
        if document.isRich {
            let text = document.rich.richText
            pages.view(forWidth: { width in
                let v = RichTextView(text)
                (v.textInset, v.allowsEditing, v.textSize) = (Size(0, 0), false, now.richSize)
                v.textFamily = now.richFont.isEmpty ? nil : now.richFont
                v.frame = Rect(0, 0, width, 10)
                return v
            })
            return pages
        }
        pages.text(document.text, font: Font(size: min(now.size, 11), family: now.font))
        return pages
    }
    func print() { PrintDialog.show(printPages, on: window) }
    func exportPDF() { PrintDialog.saveAsPDF(printPages, on: window) }
}
