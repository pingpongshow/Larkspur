import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import SnapshotWork

extension Symbol {
    static let past = Symbol(path: "M4.2 6.6 A7 7 0 1 1 3 10 M3.6 3 V6.8 H7.4 M10 6 V10.2 L12.8 11.8")
    static let drive = Symbol(path: "M4 4.5 H16 L17.5 12 V15 A1 1 0 0 1 16.5 16 H3.5 A1 1 0 0 1 2.5 15 V12 Z M2.5 12 H17.5 M14 14 H14.1")
}

/// The moments on the left, and on the right a folder as it was then.
final class SnapshotsWindow {
    static private(set) var current: SnapshotsWindow?
    static func show(_ path: String? = nil, token: String? = nil) {
        let window = current ?? SnapshotsWindow()
        current = window
        if let path { window.open(path) }
        window.window.activate(token: token)
    }
    let window: Window
    private let side = SourceList<String>(), table: TableView, foot = RestoreBar()
    private let up = ToolbarButton(.chevronUp, tr("Enclosing Folder")) {}, changed = ToolbarButton(.past, tr("Only What Is Different")) {}, now = ToolbarButton(.plus, tr("Take a Snapshot Now")) {}
    private(set) var folder = Past.home, moments: [Moment] = [], all: [PastFile] = [], shown: [PastFile] = [], onlyChanged = false, isReading = 0, isTaking = false
    private var chosen: Set<String> = [], watch: FolderWatch?, diskWatch: FolderWatch?, stateWatch: FolderWatch?, problem: String?
    /// The file that somebody came for: only the moments with another version of it.
    private var wanted: String?
    /// What was brought back just now, which is said until somebody does something else.
    private var back: (String, [String])?
    private var moment: Moment? { moments.first { $0.snapshot.name == side.selected } }
    private var files: [PastFile] { shown.filter { chosen.contains($0.file.name) } }

    private init() {
        var row: (Int) -> PastFile? = { _ in nil }, refresh: () -> Void = {}
        let name = TableColumn(tr("Name"), width: 240, isFlexible: true, text: { row($0)?.file.title ?? "" })
        name.isMain = true
        name.picture = { i, pixels in row(i).flatMap { Icons.shared.image($0.file.subject, pixels: pixels) { _ in refresh() } } }
        let since = TableColumn(tr("Since Then"), width: 158, text: { row($0)?.note ?? "" })
        since.mark = { i, theme in row(i).flatMap { switch $0.since { case .same: nil; case .changed: Color(hex: 0xF5A623); case .deleted: Color(hex: 0xE5484D) } } }
        table = TableView([name, since, TableColumn(tr("Modified"), width: 172, text: { row($0).map { Date(timeIntervalSince1970: $0.file.modified).formatted(date: .abbreviated, time: .shortened) } ?? "" }),
                           TableColumn(tr("Size"), width: 80, alignment: .trailing, text: { row($0).map { $0.file.isFolder ? "" : FileSize.text($0.file.size) } ?? "" })], rowHeight: 26)
        table.accessibilityLabel = tr("Files")
        table.allowsMultipleSelection = true
        window = Window(title: tr("Snapshots"), size: Size(960, 620), minimumSize: Size(640, 400), toolbar: Toolbar(leading: [up], trailing: [changed, now]), isFullHeight: true)
        window.content.addSubview(Filling(SplitView(side: SidebarBackground(side), main: BelowToolbar(SplitView(side: foot, main: table, edge: .bottom, length: 64, limits: 64...64)), length: 220, limits: 170...320)))
        row = { [unowned self] in shown.indices.contains($0) ? shown[$0] : nil }
        refresh = { [weak self] in self?.table.reload() }
        side.accessibilityLabel = tr("Moments")
        side.onSelect = { [unowned self] _ in back = nil; read() }
        side.menuOf = { [unowned self] id in
            guard let m = moments.first(where: { $0.snapshot.name == id }) else { return nil }
            return Menu([MenuItem(tr("Delete This Snapshot…")) { [unowned self] in delete(m) }])
        }
        table.onSelect = { [unowned self] rows in chosen = Set(rows.compactMap { row($0)?.file.name }); back = nil; tell() }
        table.onOpen = { [unowned self] i in if let f = row(i) { openFile(f) } }
        table.rowMenu = { [unowned self] _ in
            let one = files.count == 1 ? files[0] : nil
            return Menu([MenuItem(tr("Open")) { [unowned self] in if let one { openFile(one) } }, .separator, MenuItem(tr("Restore"), isEnabled: !files.isEmpty) { [unowned self] in restore() },
                         MenuItem(tr("Restore To…"), isEnabled: !files.isEmpty) { [unowned self] in restoreElsewhere() }, .separator,
                         MenuItem(tr("Show Only Moments with Another Version"), isEnabled: one?.file.isFolder == false) { [unowned self] in if let one { only(folder + "/" + one.file.name) } }])
        }
        foot.onRestore = { [unowned self] in restore() }
        foot.onAll = { [unowned self] in only(nil) }
        up.action = { [unowned self] in goUp() }
        changed.action = { [unowned self] in toggleChanged() }
        now.action = { [unowned self] in take() }
        window.onClose = { Self.current = nil }
        watch = FolderWatch(Past.here) { [unowned self] in look() }
        diskWatch = FolderWatch(Past.disk) { [unowned self] in look() }
        look()
        table.focus()
        // A backup disk that is plugged in has older ones.
        if SnapshotSettings.read().disk != nil { Application.shared.loop.inBackground({ KeeperTool.ask(.openDisk) }) { [weak self] _ in self?.look() } }
    }

    // MARK: Looking

    private func look() {
        let wanted = wanted, isFirst = side.selected == nil
        Application.shared.loop.inBackground({ () -> [Moment] in let all = Past.moments(); return wanted.map { Past.versions(of: $0, in: all) } ?? all }) { [weak self] new in
            guard let self else { return }
            guard new != moments || isFirst else { return }
            moments = new
            side.groups = Self.groups(new)
            if moment == nil { side.selected = new.first?.snapshot.name }
            read()
        }
    }
    static func groups(_ all: [Moment]) -> [(title: String, entries: [SourceList<String>.Entry])] {
        var out: [(title: String, entries: [SourceList<String>.Entry])] = []
        let calendar = Calendar.current
        for m in all {
            let date = m.snapshot.date, days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
            let group = days <= 0 ? tr("Today") : days == 1 ? tr("Yesterday") : days < 31 ? tr("Last 30 Days") : date.formatted(.dateTime.month(.wide).year())
            let title = days <= 1 ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
            if out.last?.title != group { out.append((group, [])) }
            out[out.count - 1].entries.append(.init(m.snapshot.name, title, m.isHere ? .past : .drive))
        }
        return out
    }
    private func read() {
        isReading += 1
        let turn = isReading, folder = folder, showsHidden = showsHidden
        guard let moment else { (all, problem) = ([], nil); return show() }
        Application.shared.loop.inBackground({ Past.files(of: folder, in: moment, showsHidden: showsHidden) }) { [weak self] files in
            guard let self, turn == isReading else { return }
            all = files ?? []
            problem = files == nil ? tr("This folder was not there at that time.") : nil
            show()
        }
    }
    private func show() {
        shown = onlyChanged ? all.filter { $0.since != .same } : all
        chosen.formIntersection(shown.map(\.file.name))
        let selected = IndexSet(shown.indices.filter { chosen.contains(shown[$0].file.name) })
        table.emptyMessage = moments.isEmpty ? Past.isPossible ? tr("The first snapshot is taken within an hour.") : tr("The home folders of this system are on a disk that can’t take snapshots.") : problem ?? (onlyChanged && !all.isEmpty ? tr("Everything here is as it was.") : tr("This folder was empty."))
        table.refresh(count: shown.count, selected: selected)
        if let first = selected.first { table.scrollToRow(first) }
        window.title = folder == Past.home ? tr("Home") : (folder as NSString).lastPathComponent
        up.isEnabled = folder != Past.home
        changed.isOn = onlyChanged
        (now.isEnabled, isTaking) = (Past.isPossible && !isTaking, isTaking)
        tell()
    }
    private func tell() {
        let when = moment.map { $0.snapshot.date.formatted(date: .complete, time: .shortened) } ?? ""
        let text: String
        if moments.isEmpty { text = "" } else if files.isEmpty { text = tr("Choose what you want back.") } else if files.count == 1 { let title = files[0].file.title
            text = files[0].since == .same && !files[0].file.isFolder ? tr("“\(title)” is the same now.") : files[0].since == .deleted ? tr("“\(title)” is not there any more.") : files[0].since == .changed ? tr("“\(title)” has changed since.") : "“\(title)”"
        } else { text = tr("\(files.count) things chosen", one: "\(files.count) thing chosen", count: files.count) }
        foot.show(when, text, canRestore: !files.isEmpty, only: wanted.map { ($0 as NSString).lastPathComponent })
        if let back { foot.done(back.0, back.1) }
    }
    private(set) var showsHidden = false
    func toggleHidden() { showsHidden.toggle(); read() }
    func toggleChanged() { onlyChanged.toggle(); show() }
    /// A folder to look into, or a file whose older versions somebody wants.
    func open(_ path: String) {
        let path = (path as NSString).standardizingPath
        guard path == Past.home || path.hasPrefix(Past.home + "/") else {
            return DispatchQueue.main.async { [weak self] in Alert(tr("There are no snapshots of this place."), message: tr("Snapshots are kept of what is in your home folder."), style: .warning).show(on: self?.window) }
        }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), !isFolder.boolValue { folder = (path as NSString).deletingLastPathComponent; chosen = [(path as NSString).lastPathComponent]; only(path) } else { (folder, chosen) = (path, []); only(nil) }
    }
    private func only(_ path: String?) { back = nil; wanted = path; moments = []; side.selected = nil; look() }
    func goUp() {
        guard folder != Past.home else { return }
        chosen = [(folder as NSString).lastPathComponent]
        folder = (folder as NSString).deletingLastPathComponent
        read()
    }
    var canGoUp: Bool { folder != Past.home }
    private func openFile(_ f: PastFile) {
        if f.file.isFolder, !f.file.isLink { (folder, chosen) = (folder + "/" + f.file.name, []); return read() }
        // It opens as it was, and cannot be changed there.
        FileApps.open([f.file.path]) { [weak self] title, message in Alert(title, message: message, style: .warning).show(on: self?.window) }
    }

    // MARK: Bringing back

    var canRestore: Bool { !files.isEmpty }
    func restore() { bring(files, to: folder) }
    func restoreElsewhere() {
        let files = files
        FileDialog.openFolder(tr("Where should it go?"), on: window) { [weak self] in self?.bring(files, to: $0) }
    }
    private func bring(_ files: [PastFile], to place: String) {
        guard !files.isEmpty else { return }
        let items = files.map { FileWork.Item(from: $0.file.path, to: place + "/" + $0.file.name) }, taken = items.filter { FileEntry($0.to) != nil }
        guard !taken.isEmpty else { return carryOut(items, .replace) }
        let name = (taken[0].to as NSString).lastPathComponent
        let alert = Alert(taken.count == 1 ? tr("“\(name)” is there already.") : tr("\(taken.count) of them are there already.", one: "\(taken.count) of them is there already.", count: taken.count), message: tr("Do you want the one of now replaced by the one from then? What is replaced goes to the Trash."))
        alert.button(tr("Replace")) { [unowned self] in carryOut(items, .replace) }
        alert.button(tr("Keep Both")) { [unowned self] in carryOut(items, .keepBoth) }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window)
    }
    private func carryOut(_ items: [FileWork.Item], _ answer: FileWork.Answer) {
        let work = FileWork(.copy, items), folders = Set(items.map { ($0.to as NSString).deletingLastPathComponent })
        foot.isBusy = true
        Application.shared.loop.inBackground({ () -> FileWork.Result in
            // The folder itself may be gone too.
            for folder in folders { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            return work.run { _, _ in (answer, forAll: true) }
        }) { [weak self] result in
            guard let self else { return }
            foot.isBusy = false
            read()
            if let first = result.failures.first { Alert(tr("Not everything could be brought back."), message: tr("“\(first.name)”: \(first.reason)"), style: .warning).show(on: window); return }
            back = (result.items.count == 1 ? tr("“\((result.items[0].to as NSString).lastPathComponent)” is back.") : tr("\(result.items.count) things are back.", one: "\(result.items.count) thing is back.", count: result.items.count), result.items.map(\.to))
            tell()
        }
    }

    // MARK: Snapshots

    private func ask(_ request: SnapshotRequest, _ title: String, _ done: @escaping () -> Void = {}) {
        Application.shared.loop.inBackground({ KeeperTool.ask(request) }) { [weak self] trouble in
            if let trouble, !trouble.isEmpty { Alert(title, message: KeeperTool.translated(trouble), style: .warning).show(on: self?.window) }
            done()
        }
    }
    func take() {
        guard !isTaking else { return }
        isTaking = true
        show()
        ask(.take, tr("The snapshot could not be taken.")) { [weak self] in self?.isTaking = false; self?.show(); self?.look() }
    }
    private func delete(_ m: Moment) {
        let alert = Alert(tr("Delete this snapshot?"), message: tr("How everybody’s files were on \(m.snapshot.date.formatted(date: .long, time: .shortened)) can’t be looked at any more. Your files of now stay as they are."), style: .warning)
        alert.button(tr("Delete"), role: .destructive) { [unowned self] in ask(.delete(m.snapshot.name), tr("The snapshot can’t be deleted.")) { [weak self] in self?.look() } }
        alert.button(tr("Cancel"), role: .cancel)
        alert.show(on: window)
    }
    func deleteChosen() { if let moment { delete(moment) } }
    var hasMoment: Bool { moment != nil }
}

/// Below the files: which moment this is, and the button that everybody is here for.
private final class RestoreBar: View {
    var onRestore: () -> Void = {}, onAll: () -> Void = {}
    var isBusy = false { didSet { button.isEnabled = !isBusy && canRestore; button.title = isBusy ? tr("Restoring…") : tr("Restore"); setNeedsLayout() } }
    private let time = Label("", font: Font(size: 13, weight: 600)), text = Label("", font: Font(size: 12), isSecondary: true)
    private lazy var button = Button(tr("Restore"), style: .prominent) { [unowned self] in onRestore() }
    private lazy var every = Button(tr("Show All Moments")) { [unowned self] in onAll() }
    private lazy var reveal = Button(tr("Show in Files")) { [unowned self] in FilesApp.show(back) }
    private var canRestore = false, back: [String] = []
    init() { super.init(); for view in [time, text, button, every, reveal] as [View] { addSubview(view) }; (button.isEnabled, every.isHidden, reveal.isHidden) = (false, true, true) }
    func show(_ when: String, _ what: String, canRestore: Bool, only name: String?) {
        (time.text, text.text, self.canRestore) = (when, name.map { tr("Moments with another version of “\($0)”.") + " " + what } ?? what, canRestore)
        button.isEnabled = canRestore && !isBusy
        (every.isHidden, reveal.isHidden) = (name == nil, true)
        setNeedsLayout()
    }
    func done(_ what: String, _ files: [String]) {
        (text.text, back, reveal.isHidden, every.isHidden) = (what, files, files.isEmpty, true)
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.windowBackground); canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator) }
    override func layout() {
        var x = bounds.width - 16
        let rtl = Theme.isRightToLeft
        func place(_ view: View, _ left: Double, _ y: Double, _ w: Double, _ h: Double) { view.frame = Rect(rtl ? bounds.width - left - w : left, y, w, h) }
        for view in [button, reveal, every] as [Button] where !view.isHidden {
            let size = view.naturalSize()
            place(view, x - size.width, (bounds.height - size.height) / 2, size.width, size.height)
            x -= size.width + 10
        }
        place(time, 16, 13, max(0, x - 22), 18)
        place(text, 16, 33, max(0, x - 22), 17)
    }
}
