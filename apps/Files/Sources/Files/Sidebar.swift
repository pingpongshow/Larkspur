import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The places beside a window's files.
final class Sidebar: View {
    unowned let browser: Browser
    private let list: List
    private let scroller: ScrollView

    init(_ browser: Browser) {
        self.browser = browser
        list = List(browser)
        scroller = ScrollView(list)
        super.init()
        scroller.background = { $0.sidebar }
        addSubview(scroller)
        reload()
    }
    override func layout() { scroller.frame = bounds }
    func reload() { list.reload(); scroller.setNeedsLayout() }
    /// The place that the window shows changed.
    func update() { for row in list.rows { row.setNeedsDisplay() }; window?.accessibilityNeedsUpdate() }

    enum Entry: Equatable {
        case heading(String)
        case place(Place, isFavorite: Bool)
        case disk(Disks.Disk)
        var height: Double { if case .heading = self { 28 } else { 28 } }
        var place: Place? {
            switch self {
            case .heading: nil
            case .place(let place, _): place
            case .disk(let disk): disk.mount.map { .folder($0) }
            }
        }
    }

    fileprivate final class List: View {
        unowned let browser: Browser
        private(set) var rows: [Row] = []
        /// Where a folder that is dragged here would go among the favorites.
        private var gap: Int? { didSet { if gap != oldValue { line.isHidden = gap == nil; setNeedsLayout() } } }
        private let line = Line()
        private var spring: EventLoop.Timer?

        init(_ browser: Browser) { self.browser = browser; super.init() }

        func reload() {
            var entries: [Entry] = [.heading(tr("Favorites"))] + FilesSettings.favoritePlaces.map { .place($0, isFavorite: true) }
            entries += [.heading(tr("Locations")), .place(.folder("/"), isFavorite: false)] + Disks.shared.all.map { .disk($0) } + [.place(.trash, isFavorite: false)]
            entries += [.heading(tr("Tags"))] + FileTags.usual.map { .place(.tag($0), isFavorite: false) }
            guard entries != rows.map(\.entry) else { return update() }
            for row in rows { row.removeFromSuperview() }
            rows = entries.map { Row(self, $0) }
            for row in rows { addSubview(row) }
            line.removeFromSuperview()
            (gap, line.isHidden) = (nil, true)
            addSubview(line)
            setNeedsLayout()
            window?.accessibilityNeedsUpdate()
        }
        private func update() { for row in rows { row.setNeedsDisplay() } }
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 180, rows.reduce(10) { $0 + $1.entry.height }) }
        override func layout() {
            var y = 0.0
            for row in rows {
                row.frame = Rect(0, y, bounds.width, row.entry.height)
                y += row.entry.height
            }
            if let gap { line.frame = Rect(12, rows[gap].frame.y - 3, bounds.width - 20, 6) }
        }
        override var accessibility: Accessibility? { Accessibility(.list, label: tr("Places")) }
        func row(at p: Point) -> Row? { rows.first { $0.frame.contains(p) } }

        // MARK: Dropping

        private var target: Row? { didSet { if target !== oldValue { target?.setNeedsDisplay(); oldValue?.setNeedsDisplay() } } }
        func isTarget(_ row: Row) -> Bool { target === row }
        override var acceptsMouse: Bool { true }
        override var dropCanCopyOrMove: Bool { target != nil }
        private var favorites: Range<Int> { 1..<(rows.firstIndex { $0.entry == .heading(tr("Locations")) } ?? 1) }

        override func dropMoved(_ drop: Drop) -> Drop.Operation {
            guard drop.hasFiles, let row = row(at: drop.location), let index = rows.firstIndex(where: { $0 === row }) else { clear(); return .none }
            // Between two favorites, a folder becomes one itself.
            let y = drop.location.y - row.frame.y, edge = 6.0
            if let files = drop.files, files.allSatisfy({ FileEntry($0)?.isFolder == true }) {
                let at = y < edge ? index : y > row.frame.height - edge ? index + 1 : nil
                if let at, at >= favorites.lowerBound, at <= favorites.upperBound {
                    (target, gap) = (nil, at)
                    endSpring()
                    return .copy
                }
            }
            gap = nil
            let operation: Drop.Operation = switch row.entry.place {
            case .folder(let path): ItemsView.operation(for: drop, into: path)
            case .trash: drop.files?.contains { Trash.shared.contains(($0 as NSString).deletingLastPathComponent) } == true ? .none : .move
            case .tag: .copy
            default: .none
            }
            if operation == .none { clear(); return .none }
            if target !== row {
                target = row
                endSpring()
                if let place = row.entry.place, place.folder != nil {
                    spring = Application.shared.loop.schedule(after: 0.9) { [weak self] in self?.browser.spring(to: place) }
                }
            }
            return operation
        }
        private func clear() { (target, gap) = (nil, nil); endSpring() }
        private func endSpring() { spring?.cancel(); spring = nil }
        override func dropExited() { clear() }
        override func dropped(_ files: [String], _ drop: Drop) {
            // The drag is over, and with it what it pointed at.
            _ = dropMoved(drop)
            if let gap {
                let at = gap - favorites.lowerBound
                var places = FilesSettings.favoritePlaces
                let new = files.map { Place.folder($0) }
                let before = places.prefix(at).filter { !new.contains($0) }.count
                places.removeAll { new.contains($0) }
                places.insert(contentsOf: new, at: before)
                FilesSettings.change { $0.favorites = places }
            } else {
                switch target?.entry.place {
                case .folder(let path): browser.drop(files, into: path, drop.operation)
                case .trash: Operations.shared.trash(files, on: window)
                case .tag(let tag): Operations.shared.setTags(files.map { let old = FileTags.read($0); return ($0, old.contains(tag) ? old : old + [tag]) }, on: window)
                default: break
                }
            }
            clear()
        }
    }

    /// Where a new favorite would go.
    private final class Line: View {
        override func draw(_ canvas: Canvas) {
            canvas.stroke(Rect(1, 1, 4, 4), radius: 2, width: 1.5, theme.accent)
            canvas.fill(Rect(6, 2.25, bounds.width - 6, 1.5), theme.accent)
        }
    }

    final class Row: View {
        private unowned let list: List
        let entry: Entry
        private var cache = CachedText(), isPressed = false, isEjecting = false

        fileprivate init(_ list: List, _ entry: Entry) { self.list = list; self.entry = entry; super.init() }
        private var title: String {
            switch entry {
            case .heading(let text): text
            case .place(let place, _): place.title
            case .disk(let disk): disk.name
            }
        }
        private var isCurrent: Bool { entry.place.map { $0 == list.browser.sidebarPlace } ?? false }
        private var eject: Rect? {
            guard case .disk(let disk) = entry, disk.canEject, disk.mount != nil else { return nil }
            return Rect(Theme.isRightToLeft ? 12 : bounds.width - 34, (bounds.height - 22) / 2, 22, 22)
        }

        override var acceptsMouse: Bool { if case .heading = entry { false } else { true } }
        override func mouseDown(_ event: MouseEvent) {
            if event.modifiers.contains(.command), let place = entry.place { Browser.open(place); return }
            isPressed = true
            isEjecting = eject?.contains(event.location) == true
            if isEjecting { setNeedsDisplay() }
        }
        private var start: Point?
        override func mouseDragged(_ event: MouseEvent) {
            guard isPressed, !isEjecting, case .place(let place, true) = entry else { return }
            guard let start else { self.start = event.location; return }
            guard abs(event.location.y - start.y) + abs(event.location.x - start.x) > 5, let path = place.folder else { return }
            (isPressed, self.start) = (false, nil)
            // Let go of outside, it is no favorite any more.
            beginDrag(files: [path], size: Size(200, 28), grab: Point(20, 14)) { _ in } draw: { [title, theme] canvas in
                canvas.draw(place.symbol, in: Rect(0, 0, 28, 28), size: 18, theme.accent)
                canvas.draw(TextLayout(title, font: Font(size: 13), color: theme.text), at: Point(32, 6))
            }
        }
        override func mouseUp(_ event: MouseEvent) {
            let wasPressed = isPressed && bounds.contains(event.location)
            defer { (isPressed, isEjecting, start) = (false, false, nil); setNeedsDisplay() }
            guard wasPressed else { return }
            if isEjecting, case .disk(let disk) = entry { if eject?.contains(event.location) == true { Disks.shared.eject(disk, on: window) }; return }
            open()
        }
        private func open() {
            switch entry {
            case .heading: break
            case .place(let place, _): list.browser.go(to: place)
            case .disk(let disk): Disks.shared.mount(disk, on: window) { [weak browser = list.browser] in browser?.go(to: .folder($0)) }
            }
        }
        override func menu(for event: MouseEvent) -> Menu? {
            var items: [MenuItem] = []
            if let place = entry.place {
                if list.browser.chooser == nil { items.append(MenuItem(tr("Open in New Tab")) { [weak browser = list.browser] in browser?.newTab(place) }) }
                items.append(MenuItem(tr("Open in New Window")) { Browser.open(place) })
            }
            switch entry {
            case .heading: return nil
            case .disk(let disk):
                if disk.mount == nil { items.append(MenuItem(tr("Open")) { [self] in open() }) }
                else if disk.canEject { items.append(MenuItem(tr("Eject “\(disk.name)”")) { [window] in Disks.shared.eject(disk, on: window) }) }
            case .place(.trash, _): items += [.separator, MenuItem("Empty Trash…", isEnabled: Trash.shared.isFull) { Trash.shared.empty() }]
            case .place(let place, true):
                if let path = place.folder {
                    items.append(MenuItem(tr("Show in Enclosing Folder")) { [browser = list.browser] in browser.show([path]) })
                    items.append(MenuItem(tr("Get Info")) { InfoWindow.show([path]) })
                }
                items += [.separator, MenuItem(tr("Remove from Sidebar")) { FilesSettings.change { $0.favorites = FilesSettings.favoritePlaces.filter { $0 != place } } }]
            case .place: break
            }
            return Menu(items)
        }

        override func draw(_ canvas: Canvas) {
            let rtl = Theme.isRightToLeft, inner = Rect(8, 1, bounds.width - 16, bounds.height - 2), isActive = window?.isActive == true
            func across(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? bounds.width - x - width : x, 0, width, bounds.height) }
            if case .heading(let text) = entry {
                return cache.draw(text, in: across(18, bounds.width - 30).offsetBy(0, 3), font: Font(size: 11, weight: 600), color: theme.secondaryText.opacity(0.85), on: canvas)
            }
            let isTarget = list.isTarget(self)
            if isTarget { canvas.fill(inner, radius: 6, theme.accent) } else if isCurrent { canvas.fill(inner, radius: 6, theme.text.opacity(0.10)) }
            let strong = isTarget ? theme.onAccent : theme.text
            if case .place(.tag(let tag), _) = entry, let color = TagColor.of(tag) {
                let r = across(18, 18)
                canvas.fill(Rect(r.x + 3.5, bounds.height / 2 - 5.5, 11, 11), radius: 5.5, color)
            } else {
                let symbol: Symbol = if case .disk(let disk) = entry { disk.isRemote ? .server : .drive } else { entry.place!.symbol }
                canvas.draw(symbol, in: across(17, 20), size: 18, isTarget ? theme.onAccent : isActive ? theme.accent : theme.secondaryText)
            }
            let isFaint: Bool = if case .disk(let disk) = entry { disk.mount == nil } else { false }
            cache.draw(title, in: across(44, bounds.width - 54 - (eject == nil ? 0 : 26)), font: Font(size: 13), color: isFaint ? theme.secondaryText : strong, on: canvas)
            if let eject {
                if isEjecting { canvas.fill(eject, radius: 5, theme.text.opacity(0.12)) }
                canvas.draw(.eject, in: eject, size: 15, isTarget ? theme.onAccent : theme.secondaryText)
            }
        }
        override func windowActivityChanged() { setNeedsDisplay() }
        override var accessibility: Accessibility? {
            if case .heading = entry { return Accessibility(.heading, label: title) }
            var element = Accessibility(.listItem, label: title)
            element.isSelected = isCurrent
            element.actions = [.press]
            return element
        }
        override func accessibilityPress() { open() }
    }
}
