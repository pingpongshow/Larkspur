import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class FontsWindow {
    private(set) static var current: FontsWindow?
    static func show(token: String? = nil) {
        if current == nil { current = FontsWindow() }
        current!.window.activate(token: token)
    }
    enum Group: Equatable {
        case all, own, fixed, off, script(Script), collection(String)
        var title: String {
            switch self {
            case .all: tr("All Fonts")
            case .own: tr("My Fonts")
            case .fixed: tr("Fixed Width")
            case .off: tr("Turned Off")
            case .script(let s): s.title
            case .collection(let id): Self.collection(id)?.name ?? ""
            }
        }
        func holds(_ f: Family) -> Bool {
            switch self {
            case .all: true
            case .own: f.isOwn
            case .fixed: f.isFixed
            case .off: f.isOff
            case .script(let s): f.languages.contains(s.rawValue)
            case .collection(let id): Self.collection(id)?.families.contains(f.name) ?? false
            }
        }
        static func collection(_ id: String) -> FontsSettings.Collection? { FontsSettings.store.settings.collections.first { $0.id == id } }
        var collectionID: String? { if case .collection(let id) = self { id } else { nil } }
    }

    let window: Window
    private let back = ToolbarButton(.chevronLeft, tr("Back")) {}, plus = ToolbarButton(.plus, tr("Add Fonts")) {}, search = SearchField(tr("Search")), pages: SegmentedControl, toolbar: Toolbar
    private let side: TableView, holder: FontsHolder, grid = FontGrid(), message = Label("", font: Font(size: 14), isSecondary: true, alignment: .center, maxLines: 3)
    private let gridScroller: ScrollView
    private(set) var families: [Family] = []
    private var groups: [Group] = [.all], group = Group.all, page = Page.samples
    private(set) var detail: Detail?
    private var names: [String] = []
    private var watch: FolderWatch?, turn = 0, isLoaded = false, searched = ""

    private init() {
        var turnTo: (Int) -> Void = { _ in }, title: (Int) -> String = { _ in "" }
        pages = SegmentedControl(Page.allCases.map(\.title)) { turnTo($0) }
        pages.accessibilityLabel = tr("Pages")
        side = TableView(list: 1, style: .sidebar) { title($0) }
        side.accessibilityLabel = tr("Groups")
        gridScroller = ScrollView(grid)
        gridScroller.background = { $0.fieldBackground }
        holder = FontsHolder(gridScroller, message)
        toolbar = Toolbar(leading: [back], trailing: [pages, plus], search: search)
        window = Window(title: tr("Fonts"), size: Size(920, 620), minimumSize: Size(640, 420), toolbar: toolbar)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: holder, length: 180, limits: 150...280)))
        turnTo = { [unowned self] i in page = Page(rawValue: i)!; detail?.show(page) }
        title = { [unowned self] in groups.indices.contains($0) ? groups[$0].title : "" }
        side.selectedRows = [0]
        side.onSelect = { [unowned self] rows in if let i = rows.first, groups.indices.contains(i) { group = groups[i]; close() } }
        side.rowMenu = { [unowned self] rows in
            guard let i = rows.first, groups.indices.contains(i), let id = groups[i].collectionID else { return nil }
            return Menu([MenuItem(tr("Rename Collection…")) { [unowned self] in renameCollection(id) }, MenuItem(tr("Delete Collection")) { [unowned self] in deleteCollection(id) }])
        }
        FontsSettings.store.onChange = { Self.current?.refresh() }
        search.onChange = { [unowned self] text in
            // Leaving the field changes nothing.
            guard text != searched else { return }
            (searched, detail) = (text, nil)
            refresh()
        }
        search.onClear = { [unowned self] in refresh() }
        search.onEnter = { [unowned self] in grid.focus(family: nil) }
        search.onLeave = { [unowned self] in grid.focus(family: nil) }
        back.action = { [unowned self] in close() }
        plus.action = { Self.add() }
        grid.onOpen = { [unowned self] in open($0) }
        grid.menuOf = { [unowned self] in menu(of: $0) }
        holder.onFiles = { Self.install($0) }
        try? FileManager.default.createDirectory(atPath: Library.folder, withIntermediateDirectories: true)
        watch = FolderWatch(Library.folder) { [unowned self] in load() }
        window.onClose = { [unowned self] in watch = nil; Self.current = nil }
        refresh()
        load()
    }
    /// Asks anew which there are.
    func load(then: @escaping () -> Void = {}) {
        turn += 1
        let turn = turn
        Application.shared.loop.inBackground({ Library.all() }) { [weak self] all in
            guard let self, turn == self.turn else { return then() }
            let isFirst = !isLoaded
            (families, isLoaded) = (all, true)
            if let shown = detail?.family { if let new = all.first(where: { $0.name == shown.name }) { if new != shown { open(new) } } else { close() } }
            refresh()
            if isFirst, !search.isEditing { grid.focus(family: nil) }
            then()
        }
    }
    private func refresh() {
        let collections = FontsSettings.store.settings.collections
        if case .collection(let id) = group, !collections.contains(where: { $0.id == id }) { (group, detail) = (.all, nil) }
        let new: [Group] = [.all, .own, .fixed, .off] + Script.allCases.filter { s in families.contains { $0.languages.contains(s.rawValue) } }.map(Group.script) + collections.map { .collection($0.id) }
        // Names change without the list changing.
        if new != groups || names != collections.map(\.name) { (groups, names) = (new, collections.map(\.name)); side.refresh(count: new.count, selected: [new.firstIndex(of: group) ?? 0]); side.reload() }
        let text = search.text.trimmingCharacters(in: .whitespaces)
        let shown = families.filter { group.holds($0) && (text.isEmpty || $0.name.localizedStandardContains(text)) }
        grid.show(shown, in: { if case .script(let script) = group { script } else { nil } }())
        let isEmptyCollection = group.collectionID.map { Group.collection($0)?.families.isEmpty ?? true } ?? false
        message.text = !isLoaded || !shown.isEmpty ? "" : isEmptyCollection ? tr("Add fonts to this collection with Add to Collection in the menu of a font.") : !text.isEmpty ? tr("No font has “\(text)” in its name.") : group == .own ? tr("Fonts that you add are shown here.\nDrag font files into this window.") : group == .off ? tr("All fonts are on.") : tr("No Fonts")
        holder.detail = detail
        back.isEnabled = detail != nil
        toolbar.omitted = detail == nil ? [pages] : [plus]
        window.title = detail?.family.name ?? tr("Fonts")
        MainMenu.refresh()
        window.accessibilityNeedsUpdate()
    }
    func open(_ family: Family) {
        pages.select(page.rawValue)
        detail = Detail(family, page: page, note: Self.note(family), buttons: buttons(family))
        refresh()
    }
    func close() {
        let name = detail?.family.name
        detail = nil
        refresh()
        if name != nil { grid.focus(family: name) }
    }
    func find() { search.edit() }
    static func note(_ f: Family) -> String {
        tr("\(f.faces.count) styles", one: "\(f.faces.count) style", count: f.faces.count) + " · " + (f.isOff ? tr("Turned off") : f.isNeeded ? tr("Larkspur writes with it") : f.isOwn ? tr("Added by you", context: "font") : tr("Came with the system"))
    }
    private func buttons(_ f: Family) -> [View] {
        var out: [View] = []
        if f.isOwn { out.append(Button(tr("Remove…")) { [unowned self] in remove(f) }) }
        if !f.isNeeded { out.append(Button(f.isOff ? tr("Turn On") : tr("Turn Off")) { [unowned self] in toggle(f) }) }
        return out
    }
    private func menu(of f: Family) -> Menu {
        Menu([MenuItem(tr("Open")) { [unowned self] in open(f) }, .separator, MenuItem(f.isOff ? tr("Turn On") : tr("Turn Off"), isEnabled: !f.isNeeded) { [unowned self] in toggle(f) },
              MenuItem(tr("Remove…"), isEnabled: f.isOwn) { [unowned self] in remove(f) }, .separator] + collectionItems(f) + [.separator, MenuItem(tr("Show in Home")) { FilesApp.show([f.main.path]) }])
    }
    /// Add to Collection, and Remove from it in one.
    func collectionItems(_ f: Family) -> [MenuItem] {
        let collections = FontsSettings.store.settings.collections
        let into = collections.map { c in MenuItem(c.name, state: c.families.contains(f.name) ? .on : .off) { [unowned self] in put(f, into: c.id, !c.families.contains(f.name)) } }
        var out = [MenuItem(tr("Add to Collection"), submenu: Menu(into + (into.isEmpty ? [] : [.separator]) + [MenuItem(tr("New Collection…")) { [unowned self] in newCollection(with: f) }]))]
        if let id = group.collectionID { out.append(MenuItem(tr("Remove from Collection")) { [unowned self] in put(f, into: id, false) }) }
        return out
    }
    private func put(_ f: Family, into id: String, _ isIn: Bool) {
        FontsSettings.store.change { s in
            guard let i = s.collections.firstIndex(where: { $0.id == id }) else { return }
            s.collections[i].families.removeAll { $0 == f.name }
            if isIn { s.collections[i].families.append(f.name) }
        }
    }
    /// Asks for a name, and makes it with the font if there is one.
    func newCollection(with f: Family? = nil) {
        let name = FontsSettings.store.settings.freeName(tr("Collection")), field = TextField(name)
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("New Collection"), message: f.map { tr("It will hold “\($0.name)”.") } ?? tr("Fonts are added to it with Add to Collection in the menu of a font."))
        alert.extra = field
        alert.button(tr("Create")) { [unowned self] in
            let text = field.text.trimmingCharacters(in: .whitespaces), collection = FontsSettings.Collection(name: FontsSettings.store.settings.freeName(text.isEmpty ? name : text), families: f.map { [$0.name] } ?? [])
            FontsSettings.store.change { $0.collections.append(collection) }
            if f == nil { refresh(); choose(.collection(collection.id)) }
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        Application.shared.loop.schedule(after: 0) { field.select(0..<name.utf16.count) }
    }
    func renameCollection(_ id: String? = nil) {
        guard let id = id ?? group.collectionID, let old = Group.collection(id)?.name else { return }
        let field = TextField(old)
        field.accessibilityLabel = tr("Name")
        let alert = Alert(tr("Rename “\(old)”"))
        alert.extra = field
        alert.button(tr("Rename")) {
            let text = field.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, text != old else { return }
            FontsSettings.store.change { s in
                let name = s.collections.contains { $0.id != id && $0.name.lowercased() == text.lowercased() } ? s.freeName(text) : text
                if let i = s.collections.firstIndex(where: { $0.id == id }) { s.collections[i].name = name }
            }
        }.button(tr("Cancel"), role: .cancel)
        field.onChange = { [weak alert] in alert?.setReady(!$0.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        Application.shared.loop.schedule(after: 0) { field.select(0..<old.utf16.count) }
    }
    /// The fonts stay; only the collection goes.
    func deleteCollection(_ id: String? = nil) {
        guard let id = id ?? group.collectionID else { return }
        if group.collectionID == id { group = .all; detail = nil; side.selectedRows = [0] }
        FontsSettings.store.change { $0.collections.removeAll { $0.id == id } }
    }
    var collectionID: String? { group.collectionID }
    func toggle(_ f: Family) {
        if let problem = Library.turn(f.name, off: !f.isOff) { Alert(f.isOff ? tr("“\(f.name)” can’t be turned on.") : tr("“\(f.name)” can’t be turned off."), message: problem, style: .warning).show(on: window) }
        load()
    }
    func remove(_ f: Family) {
        Alert(tr("Remove “\(f.name)”?"), message: tr("Its files go to the Trash. Documents that use it are then shown with another font."), style: .warning).button(tr("Remove"), role: .destructive) { [unowned self] in
            let failed = Set(f.faces.map(\.path)).filter { Trash.move($0) == nil }
            if !failed.isEmpty { Alert(tr("Not all files can be removed."), message: failed.sorted().joined(separator: "\n"), style: .warning).show(on: window) }
            _ = Library.turn(f.name, off: false)
            load()
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    static func add() {
        FileDialog.open(tr("Add Fonts"), kinds: tr("Fonts"), endings: Library.endings, on: current?.window) { paths in if !paths.isEmpty { install(paths) } }
    }
    /// Installs files, tells what went wrong, and shows what is new.
    static func install(_ paths: [String], then: @escaping () -> Void = {}) {
        let loop = Application.shared.loop
        loop.inBackground({ () -> ([String], [(String, Library.Problem)]) in
            let known = Library.all()
            var new: [String] = [], failed: [(String, Library.Problem)] = []
            for path in paths { switch Library.install(path, known: known) { case .success(let name): new.append(name); case .failure(let problem): failed.append(((path as NSString).lastPathComponent, problem)) } }
            return (new, failed)
        }) { new, failed in
            show()
            let window = current!
            window.load { if let name = new.first, let family = window.families.first(where: { $0.name == name }) { if Set(new).count == 1 { window.open(family) } else { window.choose(.own) } } }
            then()
            guard let (file, problem) = failed.first else { return }
            switch problem {
            case _ where failed.count > 1: Alert(tr("\(failed.count) fonts were not added.", one: "\(failed.count) font was not added.", count: failed.count), message: failed.prefix(8).map(\.0).joined(separator: "\n") + "\n" + tr("They are there already, or their files are damaged."), style: .warning).show(on: window.window)
            case .already(let name): Alert(tr("“\(name)” is there already."), message: tr("To replace it, remove the old one first.")).show(on: window.window)
            case .damaged: Alert(tr("“\(file)” can’t be added."), message: tr("It is no font that Larkspur knows, or the file is damaged."), style: .warning).show(on: window.window)
            case .other(let words): Alert(tr("“\(file)” can’t be added."), message: words, style: .warning).show(on: window.window)
            }
        }
    }
    func choose(_ new: Group) { group = new; detail = nil; side.selectedRows = [groups.firstIndex(of: new) ?? 0]; refresh() }
}

final class FontsHolder: View {
    private let grid: View, message: Label
    var onFiles: ([String]) -> Void = { _ in }
    private var isOver = false { didSet { if isOver != oldValue { setNeedsDisplay() } } }
    var detail: View? {
        didSet {
            guard detail !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let detail { addSubview(detail) }
            (grid.isHidden, message.isHidden) = (detail != nil, detail != nil)
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    init(_ grid: View, _ message: Label) { (self.grid, self.message) = (grid, message); super.init(); addSubview(grid); addSubview(message) }
    override func layout() {
        grid.frame = bounds
        detail?.frame = bounds
        let h = message.naturalSize(forWidth: bounds.width - 60).height
        message.frame = Rect(30, bounds.height * 0.4, bounds.width - 60, h)
    }
    private func fits(_ drop: Drop) -> Bool { drop.hasFiles && (drop.files?.contains { Library.endings.contains(($0 as NSString).pathExtension.lowercased()) } ?? true) }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { isOver = fits(drop); return isOver ? .copy : .none }
    override func dropExited() { isOver = false }
    override func dropped(_ files: [String], _ drop: Drop) { isOver = false; onFiles(files.filter { Library.endings.contains(($0 as NSString).pathExtension.lowercased()) }) }
}

/// A font file that was opened, before it is installed.
final class FileWindow {
    private static var all: [String: FileWindow] = [:]
    private let window: Window, path: String
    static func show(_ path: String, token: String?) {
        if let old = all[path] { return old.window.activate(token: token) }
        Application.shared.loop.inBackground({ () -> (Family?, Bool) in
            let faces = FontFile(path) == nil ? [] : Library.faces(in: path), known = Library.all()
            guard let first = faces.first else { return (nil, false) }
            let family = Family(name: first.family, faces: faces)
            return (family, known.contains { $0.name == family.name && $0.faces.contains { $0.style == first.style } })
        }) { family, isThere in
            guard let family else {
                Alert(tr("“\((path as NSString).lastPathComponent)” can’t be opened."), message: tr("It is no font that Larkspur knows, or the file is damaged."), style: .warning).show()
                return
            }
            all[path] = FileWindow(path, family, isThere)
            all[path]!.window.activate(token: token)
        }
    }
    private init(_ path: String, _ family: Family, _ isThere: Bool) {
        self.path = path
        var turn: (Int) -> Void = { _ in }, close: () -> Void = {}
        let pages = SegmentedControl(Page.allCases.map(\.title)) { turn($0) }
        pages.accessibilityLabel = tr("Pages")
        window = Window(title: (path as NSString).lastPathComponent, size: Size(720, 480), minimumSize: Size(520, 340), toolbar: Toolbar(center: pages))
        let button = Button(isThere ? tr("Installed") : tr("Install"), style: isThere ? .standard : .prominent) { FontsWindow.install([path]) { close() } }
        button.isEnabled = !isThere
        let detail = Detail(family, page: .samples, note: tr("\(family.faces.count) styles", one: "\(family.faces.count) style", count: family.faces.count), buttons: [button])
        window.content.addSubview(Filling(detail))
        turn = { detail.show(Page(rawValue: $0)!) }
        close = { [unowned self] in window.close() }
        window.onClose = { Self.all[path] = nil }
    }
}
