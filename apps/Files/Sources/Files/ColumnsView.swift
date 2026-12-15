import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Folders side by side, each one showing what is in the one before it.
final class ColumnsView: View {
    private unowned let browser: Browser
    final class Column {
        let listing: FolderListing, rows = ColumnRows(), scroller: ScrollView
        var width = FilesSettings.now.columnWidth
        /// What to select once the files are there.
        var wanted: Set<String> = []
        init(_ listing: FolderListing) {
            self.listing = listing
            scroller = ScrollView(rows)
            scroller.background = { $0.fieldBackground }
            rows.folder = listing.path
        }
    }
    private(set) var columns: [Column] = []
    private let strip = Strip()
    private let scroller: ScrollView
    private var preview: Preview?
    private(set) var active = 0

    init(_ browser: Browser) {
        self.browser = browser
        scroller = ScrollView(strip)
        super.init()
        scroller.fitsWidth = false
        scroller.background = { $0.fieldBackground }
        strip.owner = self
        addSubview(scroller)
    }
    override func layout() { scroller.frame = bounds }

    var activeRows: ItemsView? { columns.indices.contains(active) ? columns[active].rows : nil }

    /// Shows a folder at the end of the way that leads to it from `root`.
    func show(_ path: String, from root: String, selecting files: Set<String> = []) {
        var folders = [root], now = root
        for part in path.dropFirst(root.count).split(separator: "/") { now = (now == "/" ? "" : now) + "/" + part; folders.append(now) }
        // What shows already stays as it is.
        let same = zip(columns.map(\.listing.path), folders).prefix { $0 == $1 }.count
        cut(to: same)
        for folder in folders[same...] { add(folder) }
        for (i, next) in folders.dropFirst().enumerated() { select([next], in: i) }
        active = folders.count - 1
        if !files.isEmpty { select(files, in: active) }
        else { columns[active].rows.select([], notify: false); setPreview(nil) }
        reveal()
    }
    private func select(_ paths: Set<String>, in i: Int) {
        let column = columns[i]
        if paths.allSatisfy({ column.rows.index(of: $0) != nil }) { column.rows.reveal(paths, notify: i == active) } else { column.wanted = paths }
    }
    /// A file that will appear in a folder soon is to be selected then.
    func want(_ path: String, in folder: String, renaming: Bool) {
        guard let i = columns.firstIndex(where: { $0.listing.path == folder }) else { return }
        (active, renames) = (i, renaming)
        cut(to: i + 1)
        if columns[i].rows.index(of: path) == nil { columns[i].wanted.insert(path) } else { columns[i].rows.reveal([path]); renameIfWanted() }
    }
    private var renames = false
    private func renameIfWanted() {
        guard renames, let rows = activeRows, rows.selection.count == 1 else { return }
        renames = false
        rows.focus()
        rows.beginRenaming()
    }
    private func add(_ folder: String) {
        let column = Column(Place.folder(folder).listing(order: FilesSettings.now.order, showsHidden: FilesSettings.now.showsHidden))
        column.rows.owner = browser
        column.rows.accessibilityLabel = Place.folder(folder).title
        column.listing.onChange = { [unowned self, unowned column] in
            column.rows.show(column.listing.files.map { Item(file: $0) })
            column.rows.message = column.listing.problem ?? ""
            if !column.wanted.isEmpty {
                let wanted = column.wanted
                column.wanted = []
                column.rows.reveal(wanted, notify: columns.indices.contains(active) && columns[active] === column)
                renameIfWanted()
            }
            column.scroller.setNeedsLayout()
            browser.contentChanged()
        }
        columns.append(column)
        strip.addSubview(column.scroller)
        strip.reload(columns.map(\.scroller), preview)
    }
    private func cut(to count: Int) {
        guard columns.count > count else { return }
        for column in columns[count...] { column.scroller.removeFromSuperview() }
        columns.removeSubrange(count...)
        active = min(active, max(0, columns.count - 1))
        strip.reload(columns.map(\.scroller), preview)
    }
    private func setPreview(_ file: FileEntry?) {
        guard preview?.file != file else { return }
        preview?.removeFromSuperview()
        preview = file.map { Preview($0) }
        if let preview { strip.addSubview(preview) }
        strip.reload(columns.map(\.scroller), preview)
    }
    /// Scrolls to the end.
    private func reveal() {
        scroller.setNeedsLayout()
        Application.shared.loop.schedule(after: 0) { [weak self] in
            guard let self else { return }
            let width = strip.naturalSize(forWidth: nil).width
            scroller.scrollToVisible(Rect(Theme.isRightToLeft ? 0 : width - 1, 0, 1, 1))
        }
    }

    func selectionChanged(in view: ItemsView) {
        guard let i = columns.firstIndex(where: { $0.rows === view }) else { return }
        active = i
        let files = view.selectedFiles
        if files.count == 1, files[0].isFolder, !files[0].isBroken {
            guard columns.count <= i + 1 || columns[i + 1].listing.path != files[0].path else { return }
            setPreview(nil)
            cut(to: i + 1)
            add(files[0].path)
        } else {
            cut(to: i + 1)
            setPreview(files.count == 1 ? files[0] : nil)
        }
        reveal()
    }
    func sideKey(forward: Bool, in view: ItemsView) {
        guard let i = columns.firstIndex(where: { $0.rows === view }) else { return }
        if forward {
            guard columns.count > i + 1 else { return }
            let next = columns[i + 1].rows
            active = i + 1
            next.focus()
            if next.selection.isEmpty, let first = next.items.first { next.reveal([first.file.path]) } else { browser.contentChanged() }
        } else if i > 0 {
            active = i - 1
            let previous = columns[i - 1].rows
            previous.focus()
            cut(to: i + 1)
            if let kept = previous.selection.first { columns[i].rows.select([], notify: false); previous.reveal([kept]) }
            setPreview(nil)
            browser.contentChanged()
        }
    }
    /// The folder that the window stands for: what was chosen last.
    var folder: String {
        guard columns.indices.contains(active) else { return "/" }
        let files = columns[active].rows.selectedFiles
        return files.count == 1 && files[0].isFolder && columns.count > active + 1 ? files[0].path : columns[active].listing.path
    }
    func settingsChanged() {
        for column in columns { (column.listing.order, column.listing.showsHidden) = (FilesSettings.now.order, FilesSettings.now.showsHidden) }
    }
    func redraw() { for column in columns { column.rows.setNeedsDisplay(); column.rows.redrawAll() } }

    fileprivate func resize(_ i: Int, to width: Double, all: Bool) {
        let width = max(120, min(600, width.rounded()))
        if i < columns.count { columns[i].width = width }
        if all { for column in columns { column.width = width }; FilesSettings.change { $0.columnWidth = width } }
        strip.setNeedsLayout()
        scroller.setNeedsLayout()
    }

    private final class Strip: View {
        unowned var owner: ColumnsView!
        private var lists: [ScrollView] = [], handles: [Handle] = [], preview: Preview?
        func reload(_ lists: [ScrollView], _ preview: Preview?) {
            (self.lists, self.preview) = (lists, preview)
            for handle in handles { handle.removeFromSuperview() }
            handles = lists.indices.map { Handle(owner, $0) }
            for handle in handles { addSubview(handle) }
            superview?.superview?.setNeedsLayout()
            setNeedsLayout()
            setNeedsDisplay()
        }
        override func naturalSize(forWidth width: Double?) -> Size { Size(owner.columns.reduce(0) { $0 + $1.width + 1 } + (preview == nil ? 0 : Preview.width), 0) }
        override func layout() {
            let rtl = Theme.isRightToLeft
            func put(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? bounds.width - x - width : x, 0, width, bounds.height) }
            var x = 0.0
            for (i, list) in lists.enumerated() {
                let width = owner.columns[i].width
                list.frame = put(x, width)
                x += width
                handles[i].frame = put(x - 4, 9)
                x += 1
            }
            preview?.frame = put(x, max(Preview.width, bounds.width - x))
        }
    }
    /// The line between two columns.
    private final class Handle: View {
        private unowned let owner: ColumnsView
        private let index: Int
        private var start: (x: Double, width: Double)?
        init(_ owner: ColumnsView, _ index: Int) { self.owner = owner; self.index = index; super.init() }
        override var acceptsMouse: Bool { true }
        override var cursor: CursorShape { .resizeHorizontal }
        override func mouseDown(_ event: MouseEvent) { start = (convertToWindow(event.location).x, owner.columns[index].width) }
        override func mouseDragged(_ event: MouseEvent) {
            guard let start else { return }
            let moved = (convertToWindow(event.location).x - start.x) * (Theme.isRightToLeft ? -1 : 1)
            owner.resize(index, to: start.width + moved, all: event.modifiers.contains(.option))
        }
        override func mouseUp(_ event: MouseEvent) { start = nil }
        override func draw(_ canvas: Canvas) { canvas.fill(Rect(4, 0, 1, bounds.height), theme.separator) }
    }
}

/// A large picture of a file and the facts about it.
final class Preview: View {
    static let width = 260.0
    let file: FileEntry
    private let stack: Stack
    private let picture: Picture

    init(_ file: FileEntry) {
        self.file = file
        picture = Picture(file)
        let name = Label(file.title, font: Font(size: 14, weight: 700), alignment: .center, maxLines: 3)
        let kind = Label(file.hasSize ? tr("\(file.kind) – \(FileSize.text(file.size))") : file.kind, font: Font(size: 12), isSecondary: true, alignment: .center, maxLines: 2)
        var facts: [View] = [(tr("Created"), file.created), (tr("Modified"), file.modified)].filter { $0.1 > 0 }.map { Fact($0, Names.date($1)) }
        if !file.tags.isEmpty { facts.append(Fact(tr("Tags"), file.tags.joined(separator: ", "))) }
        stack = Stack(.vertical, spacing: 4, insets: Insets(top: 24, left: 16, bottom: 16, right: 16), alignment: .fill, [picture, name, kind] + facts)
            .spacing(14, after: picture).spacing(16, after: kind)
        super.init()
        clipsToBounds = true
        addSubview(stack)
    }
    override func layout() { stack.frame = bounds }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }

    private final class Picture: View {
        private let file: FileEntry
        private var image: Image?
        init(_ file: FileEntry) { self.file = file; super.init() }
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 160, 168) }
        override func draw(_ canvas: Canvas) {
            let side = min(bounds.width, bounds.height)
            let found = Icons.shared.image(file.subject, pixels: Int(side * (window?.scale ?? 1))) { [weak self] in self?.image = $0; self?.setNeedsDisplay() }
            if let image = image ?? found { canvas.draw(image, in: Rect((bounds.width - side) / 2, 0, side, side)) }
        }
    }
    final class Fact: View {
        private let name: String, value: String
        private var caches = (CachedText(), CachedText())
        init(_ name: String, _ value: String) { self.name = name; self.value = value; super.init() }
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 200, 22) }
        override var accessibility: Accessibility? { Accessibility(.label, value: "\(name): \(value)") }
        override func draw(_ canvas: Canvas) {
            let rtl = Theme.isRightToLeft, left = 64.0
            canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator)
            caches.0.draw(name, in: Rect(rtl ? bounds.width - left : 0, 0, left, 22), font: Font(size: 11), color: theme.secondaryText, on: canvas)
            caches.1.draw(value, in: Rect(rtl ? 0 : left, 0, bounds.width - left, 22), font: Font(size: 11), color: theme.text, alignment: .trailing, on: canvas)
        }
    }
}
