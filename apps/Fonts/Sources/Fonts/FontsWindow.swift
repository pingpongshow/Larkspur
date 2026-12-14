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
        case all, own, fixed, off, script(Script)
        var title: String { switch self { case .all: "All Fonts"; case .own: "My Fonts"; case .fixed: "Fixed Width"; case .off: "Turned Off"; case .script(let s): s.title } }
        func holds(_ f: Family) -> Bool {
            switch self { case .all: true; case .own: f.isOwn; case .fixed: f.isFixed; case .off: f.isOff; case .script(let s): f.languages.contains(s.rawValue) }
        }
    }

    let window: Window
    private let back = ToolbarButton(.chevronLeft, "Back") {}, plus = ToolbarButton(.plus, "Add Fonts") {}, search = SearchField("Search"), pages: SegmentedControl, toolbar: Toolbar
    private let side: TableView, holder: FontsHolder, grid = FontGrid(), message = Label("", font: Font(size: 14), isSecondary: true, alignment: .center, maxLines: 3)
    private let gridScroller: ScrollView
    private(set) var families: [Family] = []
    private var groups: [Group] = [.all], group = Group.all, page = Page.samples
    private(set) var detail: Detail?
    private var watch: FolderWatch?, turn = 0, isLoaded = false, searched = ""

    private init() {
        var turnTo: (Int) -> Void = { _ in }, title: (Int) -> String = { _ in "" }
        pages = SegmentedControl(Page.allCases.map(\.title)) { turnTo($0) }
        pages.accessibilityLabel = "Pages"
        side = TableView(list: 1, style: .sidebar) { title($0) }
        side.accessibilityLabel = "Groups"
        gridScroller = ScrollView(grid)
        gridScroller.background = { $0.fieldBackground }
        holder = FontsHolder(gridScroller, message)
        toolbar = Toolbar(leading: [back], trailing: [pages, plus], search: search)
        window = Window(title: "Fonts", size: Size(920, 620), minimumSize: Size(640, 420), toolbar: toolbar)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: holder, length: 180, limits: 150...280)))
        turnTo = { [unowned self] i in page = Page(rawValue: i)!; detail?.show(page) }
        title = { [unowned self] in groups.indices.contains($0) ? groups[$0].title : "" }
        side.selectedRows = [0]
        side.onSelect = { [unowned self] rows in if let i = rows.first, groups.indices.contains(i) { group = groups[i]; close() } }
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
        let new: [Group] = [.all, .own, .fixed, .off] + Script.allCases.filter { s in families.contains { $0.languages.contains(s.rawValue) } }.map(Group.script)
        if new != groups { groups = new; side.refresh(count: new.count, selected: [new.firstIndex(of: group) ?? 0]); side.reload() }
        let text = search.text.trimmingCharacters(in: .whitespaces)
        let shown = families.filter { group.holds($0) && (text.isEmpty || $0.name.localizedStandardContains(text)) }
        grid.show(shown, in: { if case .script(let script) = group { script } else { nil } }())
        message.text = !isLoaded || !shown.isEmpty ? "" : !text.isEmpty ? "No font has “\(text)” in its name." : group == .own ? "Fonts that you add are shown here.\nDrag font files into this window." : group == .off ? "All fonts are on." : "No Fonts"
        holder.detail = detail
        back.isEnabled = detail != nil
        toolbar.omitted = detail == nil ? [pages] : [plus]
        window.title = detail?.family.name ?? "Fonts"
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
        (f.faces.count == 1 ? "1 style" : "\(f.faces.count) styles") + " · " + (f.isOff ? "Turned off" : f.isNeeded ? "Larkspur writes with it" : f.isOwn ? "Added by you" : "Came with the system")
    }
    private func buttons(_ f: Family) -> [View] {
        var out: [View] = []
        if f.isOwn { out.append(Button("Remove…") { [unowned self] in remove(f) }) }
        if !f.isNeeded { out.append(Button(f.isOff ? "Turn On" : "Turn Off") { [unowned self] in toggle(f) }) }
        return out
    }
    private func menu(of f: Family) -> Menu {
        Menu([MenuItem("Open") { [unowned self] in open(f) }, .separator, MenuItem(f.isOff ? "Turn On" : "Turn Off", isEnabled: !f.isNeeded) { [unowned self] in toggle(f) },
              MenuItem("Remove…", isEnabled: f.isOwn) { [unowned self] in remove(f) }, .separator, MenuItem("Show in Files") { FilesApp.show([f.main.path]) }])
    }
    func toggle(_ f: Family) {
        if let problem = Library.turn(f.name, off: !f.isOff) { Alert("“\(f.name)” can’t be turned \(f.isOff ? "on" : "off").", message: problem, style: .warning).show(on: window) }
        load()
    }
    func remove(_ f: Family) {
        Alert("Remove “\(f.name)”?", message: "Its files go to the Trash. Documents that use it are then shown with another font.", style: .warning).button("Remove", role: .destructive) { [unowned self] in
            let failed = Set(f.faces.map(\.path)).filter { Trash.move($0) == nil }
            if !failed.isEmpty { Alert("Not all files can be removed.", message: failed.sorted().joined(separator: "\n"), style: .warning).show(on: window) }
            _ = Library.turn(f.name, off: false)
            load()
        }.button("Cancel", role: .cancel).show(on: window)
    }
    static func add() {
        FileDialog.open("Add Fonts", kinds: "Fonts", endings: Library.endings, on: current?.window) { paths in if !paths.isEmpty { install(paths) } }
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
            case _ where failed.count > 1: Alert("\(failed.count) fonts were not added.", message: failed.prefix(8).map(\.0).joined(separator: "\n") + "\nThey are there already, or their files are damaged.", style: .warning).show(on: window.window)
            case .already(let name): Alert("“\(name)” is there already.", message: "To replace it, remove the old one first.").show(on: window.window)
            case .damaged: Alert("“\(file)” can’t be added.", message: "It is no font that Larkspur knows, or the file is damaged.", style: .warning).show(on: window.window)
            case .other(let words): Alert("“\(file)” can’t be added.", message: words, style: .warning).show(on: window.window)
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
                Alert("“\((path as NSString).lastPathComponent)” can’t be opened.", message: "It is no font that Larkspur knows, or the file is damaged.", style: .warning).show()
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
        pages.accessibilityLabel = "Pages"
        window = Window(title: (path as NSString).lastPathComponent, size: Size(720, 480), minimumSize: Size(520, 340), toolbar: Toolbar(center: pages))
        let button = Button(isThere ? "Installed" : "Install", style: isThere ? .standard : .prominent) { FontsWindow.install([path]) { close() } }
        button.isEnabled = !isThere
        let detail = Detail(family, page: .samples, note: family.faces.count == 1 ? "1 style" : "\(family.faces.count) styles", buttons: [button])
        window.content.addSubview(Filling(detail))
        turn = { detail.show(Page(rawValue: $0)!) }
        close = { [unowned self] in window.close() }
        window.onClose = { Self.all[path] = nil }
    }
}
