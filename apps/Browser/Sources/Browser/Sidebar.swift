import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem
import LarkspurWeb

/// Groups of tabs, bookmarks, what to read later, and where one has been.
final class Sidebar: View {
    unowned var owner: BrowserWindow!
    enum Part: Int, CaseIterable { case bookmarks, later, history }
    private(set) var part = Part.bookmarks
    private let parts: SegmentedControl, search = SearchField(tr("Search")), list = SideList()
    /// The window's tabs, when they are shown here.
    let tabList = SideTabs()
    private var open = Set<String>()

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        parts = SegmentedControl([tr("Bookmarks"), tr("Later"), tr("History")])
        super.init(frame: frame)
        for v in [tabList, parts, search, list] as [View] { addSubview(v) }
        parts.onChange = { [unowned self] in part = Part(rawValue: $0)!; search.text = ""; refresh(); list.scrollToStart() }
        search.onChange = { [unowned self] _ in refresh() }
        search.onClear = { [unowned self] in refresh() }
        search.onEnter = { [unowned self] in list.focusFirst() }
    }
    func show(_ new: Part) { parts.select(new.rawValue); part = new; refresh() }
    func edit() { search.edit() }
    /// The tabs take the top, up to most of the height, and the rest is below.
    override func layout() {
        let w = bounds.width
        tabList.isHidden = !BrowserSettings.now.tabsInSidebar
        var y = 0.0
        if !tabList.isHidden {
            let h = tabList.height(w, limit: (bounds.height * 0.62).rounded())
            tabList.frame = Rect(0, 0, w, h)
            y = h + 4
        }
        parts.frame = Rect(10, y + 8, w - 20, 24)
        search.frame = Rect(10, y + 40, w - 20, 28)
        list.frame = Rect(0, y + 74, w, max(0, bounds.height - y - 74))
    }
    func tabsChanged() {
        if BrowserSettings.now.tabsInSidebar, !isHidden { tabList.refresh(); setNeedsLayout() }
        if part == .bookmarks { refresh() }
    }

    func refresh() {
        guard window != nil, !isHidden else { return }
        let words = search.text, marks = Bookmarks.shared
        var rows: [SideList.Row] = []
        func go(_ address: String) -> (Modifiers) -> Void {
            { [unowned self] modifiers in if modifiers.contains(.command) { owner.add(address: address, selected: false) } else { owner.tab.load(address) } }
        }
        func row(_ m: Bookmarks.Mark, _ level: Int) -> SideList.Row {
            SideList.Row(id: m.id, title: m.title, address: m.address, isFolder: m.isFolder, isOpen: open.contains(m.id), level: level, menu: { [unowned self] in BookmarkMenu.of(m, owner) },
                         action: m.address.map(go) ?? { [unowned self] _ in if open.remove(m.id) == nil { open.insert(m.id) }; refresh() })
        }
        func walk(_ all: [Bookmarks.Mark], _ level: Int) { for m in all { rows.append(row(m, level)); if m.isFolder, open.contains(m.id) { walk(m.inside ?? [], level + 1) } } }
        switch part {
        case .bookmarks:
            if !words.isEmpty { rows = marks.matches(words, limit: 200).map { row($0, 0) } } else {
                if !owner.session.isPrivate {
                    rows.append(.heading(tr("Tab Groups")))
                    rows.append(SideList.Row(id: "group:", title: tr("Tabs"), note: owner.group == nil ? "\(owner.tabs.count)" : "", symbol: .windows, isOn: owner.group == nil) { [unowned self] _ in owner.show(group: nil) })
                    for g in TabGroups.shared.all {
                        rows.append(SideList.Row(id: "group:" + g.id, title: g.name, note: "\(owner.group == g.id ? owner.tabs.count : g.tabs.count)", symbol: .layers, isOn: owner.group == g.id, menu: { [unowned self] in TabGroups.menu(g, owner) }) { [unowned self] _ in owner.show(group: g.id) })
                    }
                    rows.append(SideList.Row(id: "group+", title: tr("New Group…"), symbol: .plus) { [unowned self] _ in TabGroups.ask(owner) })
                }
                if !marks.now.favorites.isEmpty { rows.append(.heading(tr("Favorites"))); walk(marks.now.favorites, 0) }
                rows.append(.heading(tr("Bookmarks"))); walk(marks.now.other, 0)
                if marks.now.other.isEmpty { rows.append(.note("Press Command-D to keep the page you see.")) }
            }
        case .later:
            let all = marks.now.later.filter { words.isEmpty || ($0.title + $0.address + $0.text).localizedCaseInsensitiveContains(words) }
            for l in all {
                rows.append(SideList.Row(id: l.address, title: l.title, detail: l.text.isEmpty ? Address.short(l.address) : l.text, note: l.isRead ? tr("Read") : "", address: l.address, menu: { [unowned self] in
                    Menu([MenuItem(tr("Open in New Tab")) { [unowned self] in owner.add(address: l.address, selected: false) }, MenuItem(l.isRead ? tr("Mark as Not Read") : tr("Mark as Read")) { marks.setRead(l.address, !l.isRead) }, .separator, MenuItem(tr("Remove")) { marks.removeLater(l.address) }])
                }) { [unowned self] modifiers in marks.setRead(l.address, true); if modifiers.contains(.command) { owner.add(address: l.address, selected: false) } else { owner.tab.load(l.address) } })
            }
            if rows.isEmpty { rows = [.note(words.isEmpty ? "Press Command-Shift-D to keep a page for later." : tr("Nothing found"))] }
        case .history:
            let days = DateFormatter(), times = DateFormatter(), calendar = Calendar.current
            (days.dateStyle, days.doesRelativeDateFormatting, times.timeStyle) = (.full, true, .short)
            var day: Date?
            for v in History.shared.recent(words, limit: 600) {
                let start = calendar.startOfDay(for: v.last)
                if start != day { day = start; rows.append(.heading(days.string(from: start))) }
                rows.append(SideList.Row(id: v.address, title: v.title.isEmpty ? Address.short(v.address) : v.title, note: times.string(from: v.last), address: v.address, menu: { [unowned self] in
                    Menu([MenuItem(tr("Open in New Tab")) { [unowned self] in owner.add(address: v.address, selected: false) }, MenuItem(tr("Add Bookmark")) { marks.add(.init(title: v.title, address: v.address), to: .other) }, .separator, MenuItem(tr("Remove from History")) { History.shared.remove(v.address) }])
                }, action: go(v.address)))
            }
            if rows.isEmpty { rows = [.note(words.isEmpty ? tr("Pages you visit will be here.") : tr("Nothing found"))] }
        }
        list.show(rows)
    }
}

/// Rows of which only those that can be seen exist as views.
final class SideList: View {
    struct Row {
        var id: String, title: String
        var detail = "", note = ""
        var address: String?
        var symbol: Symbol?
        var isFolder = false, isOpen = false, isHeading = false, isNote = false, isOn = false
        var level = 0
        var menu: (() -> Menu)?
        var action: (Modifiers) -> Void = { _ in }
        static func heading(_ s: String) -> Row { Row(id: "#" + s, title: s, isHeading: true) }
        static func note(_ s: String) -> Row { Row(id: "!", title: s, isNote: true) }
        var height: Double { isHeading ? 30 : isNote ? 44 : detail.isEmpty ? 28 : 46 }
        var isPlain: Bool { isHeading || isNote }
    }
    private let page = Page(), scroller: ScrollView
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(page)
        super.init(frame: frame)
        addSubview(scroller)
        scroller.onScroll = { [unowned self] in page.fill(scroller.visibleRect) }
    }
    func show(_ rows: [Row]) { page.rows = rows; page.measure(); page.setNeedsLayout(); scroller.setNeedsLayout(); setNeedsLayout(); window?.accessibilityNeedsUpdate() }
    func scrollToStart() { scroller.scroll(to: Point(0, 0), animated: false) }
    func focusFirst() { if let i = page.rows.firstIndex(where: { !$0.isPlain }) { page.focus(i) } }
    override func layout() { scroller.frame = bounds; scroller.layout(); page.fill(scroller.visibleRect) }

    private final class Page: View {
        var rows: [Row] = []
        private var tops: [Double] = [0], cells: [String: Cell] = [:]
        func measure() { tops = rows.reduce(into: [4.0]) { $0.append($0.last! + $1.height) } }
        override func naturalSize(forWidth width: Double?) -> Size { Size(width ?? 200, tops.last! + 10) }
        private var seen = Rect(0, 0, 0, 0)
        func fill(_ visible: Rect) {
            seen = visible
            var old = cells
            cells = [:]
            var i = max(0, (tops.firstIndex { $0 > visible.y } ?? tops.count) - 1)
            while i < rows.count, tops[i] < visible.y + visible.height {
                let row = rows[i], cell = old.removeValue(forKey: row.id) ?? Cell()
                cell.page = self
                (cell.row, cell.index) = (row, i)
                cell.frame = Rect(8, tops[i], max(0, bounds.width - 16), row.height)
                if cell.superview == nil { addSubview(cell) }
                cells[row.id] = cell
                i += 1
            }
            // The one with the keyboard stays, as it would lose it.
            for (id, cell) in old { if cell.isFocused, let i = rows.firstIndex(where: { $0.id == id }) { (cell.row, cell.index) = (rows[i], i); cell.frame = Rect(8, tops[i], bounds.width - 16, rows[i].height); cells[id] = cell } else { cell.removeFromSuperview() } }
        }
        override func layout() { fill(seen) }
        func focus(_ i: Int) {
            guard rows.indices.contains(i) else { return }
            let y = tops[i]
            if y < seen.y || tops[i + 1] > seen.y + seen.height { (superview as? ScrollView ?? scrollView)?.scroll(to: Point(0, max(0, y - seen.height / 2)), animated: false) }
            if cells[rows[i].id] == nil { fill(Rect(0, max(0, y - seen.height / 2), seen.width, seen.height)) }
            if let cell = cells[rows[i].id] { window?.focus(cell) }
        }
        private var scrollView: ScrollView? { var v = superview; while let now = v { if let s = now as? ScrollView { return s }; v = now.superview }; return nil }
        func step(_ from: Int, _ by: Int) { var i = from + by; while rows.indices.contains(i), rows[i].isPlain { i += by }; focus(i) }
        override var accessibility: Accessibility? { Accessibility(.list) }
    }
    private final class Cell: PressControl {
        unowned var page: Page!
        var row = Row(id: "", title: "") { didSet { setNeedsDisplay() } }
        var index = 0
        private var title = CachedText(), detail = CachedText(), note = CachedText()
        private var isHovered = false { didSet { setNeedsDisplay() } }
        override func press() { row.action(Application.shared.modifiers) }
        override var acceptsMouse: Bool { !row.isPlain }
        override var acceptsFocus: Bool { !row.isPlain && super.acceptsFocus }
        override func mouseEntered() { super.mouseEntered(); isHovered = true }
        override func mouseExited() { super.mouseExited(); isHovered = false }
        override func menu(for event: MouseEvent) -> Menu? { row.menu?() }
        override func otherButton(_ button: OtherButton, pressed: Bool, _ event: MouseEvent) -> Bool { if button == .middle, pressed, row.address != nil { row.action(.command) }; return button == .middle }
        override func keyDown(_ event: KeyEvent) -> Bool {
            switch event.key {
            case .down: page.step(index, 1); return true
            case .up: page.step(index, -1); return true
            case .returnKey: press(); return true
            case .right where row.isFolder && !row.isOpen, .left where row.isFolder && row.isOpen: press(); return true
            default: return super.keyDown(event)
            }
        }
        override var ringRadius: Double { 6 }
        override var accessibility: Accessibility? {
            if row.isPlain { return Accessibility(row.isHeading ? .heading : .label, label: row.title) }
            var a = Accessibility(.listItem, label: row.title)
            (a.actions, a.description, a.isSelected) = ([.press], row.detail.isEmpty ? row.note : row.detail, row.isOn)
            if row.isFolder { a.isExpanded = row.isOpen }
            return a
        }
        override func draw(_ canvas: Canvas) {
            let h = bounds.height
            if row.isHeading { return title.draw(row.title, in: Rect(8, 8, bounds.width - 16, h - 8), font: Font(size: 11, weight: 600), color: theme.secondaryText, on: canvas) }
            if row.isNote { return canvas.draw(TextLayout(row.title, font: Font(size: 12), color: theme.secondaryText, maxLines: 2, maxWidth: bounds.width - 16), at: Point(8, 4)) }
            if row.isOn { canvas.fill(bounds, radius: 6, theme.accent.opacity(0.18)) } else if isHovered || isPressed { canvas.fill(bounds, radius: 6, theme.text.opacity(isPressed ? 0.1 : 0.05)) }
            var x = 8 + Double(row.level) * 14
            if row.isFolder { canvas.draw(row.isOpen ? .chevronDown : .chevronRight, in: Rect(x - 4, 0, 14, h), size: 11, theme.secondaryText); x += 12 }
            let sign = row.detail.isEmpty ? Rect(x, (h - 16) / 2, 16, 16) : Rect(x, 9, 28, 28)
            if let symbol = row.symbol ?? (row.isFolder ? .folder : nil) { canvas.draw(symbol, in: sign, size: 16, theme.accent) } else { SiteIcons.draw(row.address, row.title, in: sign, on: canvas, theme) }
            x = sign.x + sign.width + 8
            let end = row.note.isEmpty ? 8 : 8 + TextLayout(control: row.note, font: Font(size: 11), color: theme.text).width + 6, w = max(0, bounds.width - x - end)
            title.draw(row.title, in: Rect(x, row.detail.isEmpty ? 0 : 5, w, row.detail.isEmpty ? h : 18), font: Font(size: 13, weight: row.detail.isEmpty ? 400 : 550), color: theme.text, on: canvas)
            if !row.detail.isEmpty { detail.draw(row.detail, in: Rect(x, 23, bounds.width - x - 8, 17), font: Font(size: 11.5), color: theme.secondaryText, on: canvas) }
            if !row.note.isEmpty { note.draw(row.note, in: Rect(bounds.width - end, row.detail.isEmpty ? 0 : 5, end - 8, row.detail.isEmpty ? h : 18), font: Font(size: 11), color: theme.secondaryText, alignment: .trailing, on: canvas) }
        }
    }
}

enum BookmarkMenu {
    static func of(_ m: Bookmarks.Mark, _ owner: BrowserWindow) -> Menu {
        let marks = Bookmarks.shared
        func places(_ action: @escaping (Bookmarks.Place) -> Void) -> Menu {
            Menu([MenuItem(tr("Favorites")) { action(.favorites) }, MenuItem(tr("Bookmarks")) { action(.other) }] + (marks.folders.isEmpty ? [] : [.separator]) + marks.folders.filter { $0.mark.id != m.id }.map { f in MenuItem(String(repeating: "   ", count: f.level) + f.mark.title) { action(.folder(f.mark.id)) } })
        }
        var items: [MenuItem] = []
        if let address = m.address {
            items += [MenuItem(tr("Open in New Tab")) { [weak owner] in owner?.add(address: address, selected: false) }, MenuItem(tr("Open in New Window")) { BrowserWindow.open(address) }, MenuItem(tr("Copy Address")) { Clipboard.shared.copy(address) }, .separator]
        } else { items += [MenuItem(tr("Open All in Tabs"), isEnabled: !(m.inside ?? []).isEmpty) { [weak owner] in for one in m.inside ?? [] { if let a = one.address { owner?.add(address: a, selected: false) } } }, .separator] }
        items += [MenuItem(tr("Edit…")) { [weak owner] in edit(m, owner?.window) }, MenuItem(tr("Move To"), submenu: places { marks.move(m.id, to: $0) }), .separator, MenuItem(tr("Delete")) { marks.remove(m.id) }]
        return Menu(items)
    }
    static func edit(_ m: Bookmarks.Mark, _ window: Window?) {
        let name = TextField(m.title, placeholder: tr("Name")), address = TextField(m.address ?? "", placeholder: tr("Address"))
        let alert = Alert(m.isFolder ? tr("Edit Folder") : tr("Edit Bookmark"))
        alert.extra = Stack(.vertical, spacing: 8, alignment: .fill, m.isFolder ? [name] : [name, address])
        alert.button(tr("Done")) {
            var to = address.text
            if case .address(let a) = Address.meaning(of: to) { to = a }
            Bookmarks.shared.rename(m.id, name.text.isEmpty ? m.title : name.text, address: to.isEmpty ? nil : to)
        }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
    static func newFolder(_ window: Window?) {
        let name = TextField("", placeholder: tr("Name")), alert = Alert(tr("New Folder"))
        alert.extra = name
        alert.button(tr("Create")) { if !name.text.isEmpty { Bookmarks.shared.add(.folder(name.text), to: .other) } }.button(tr("Cancel"), role: .cancel).show(on: window)
    }
}

/// Tabs that belong together, kept under a name.
final class TabGroups {
    struct Saved: Codable, Equatable {
        var address: String, title: String, state: Data?
        var isPinned: Bool?
        /// When it was last looked at, in seconds since 1970.
        var seen: Double?
    }
    struct Group: Codable, Equatable { var id: String, name: String, tabs: [Saved], current: Int }
    static let shared = TabGroups()
    private(set) var all: [Group] = []
    var onChange: () -> Void = {}
    private let path = BrowserFiles.folder + "/groups.json"
    init() { all = FileManager.default.contents(atPath: path).flatMap { try? JSONDecoder().decode([Group].self, from: $0) } ?? [] }
    private func store() { if let data = try? JSONEncoder().encode(all) { try? SafeFile.write(data, to: path) }; onChange() }
    func group(_ id: String) -> Group? { all.first { $0.id == id } }
    func add(_ name: String, _ tabs: [Saved] = []) -> Group { let g = Group(id: UUID().uuidString, name: name, tabs: tabs, current: 0); all.append(g); store(); return g }
    func keep(_ id: String, _ tabs: [Saved], _ current: Int) {
        guard let i = all.firstIndex(where: { $0.id == id }), all[i].tabs != tabs || all[i].current != current else { return }
        (all[i].tabs, all[i].current) = (tabs, current); store()
    }
    func rename(_ id: String, _ name: String) { if let i = all.firstIndex(where: { $0.id == id }) { all[i].name = name; store() } }
    func remove(_ id: String) { all.removeAll { $0.id == id }; store() }

    static func ask(_ owner: BrowserWindow, _ old: Group? = nil) {
        let name = TextField(old?.name ?? "", placeholder: tr("Name")), alert = Alert(old == nil ? tr("New Tab Group") : tr("Rename Tab Group"))
        alert.extra = name
        alert.button(old == nil ? tr("Create") : tr("Rename")) { [weak owner] in
            guard !name.text.isEmpty else { return }
            if let old { shared.rename(old.id, name.text) } else { owner?.show(group: shared.add(name.text).id) }
        }.button(tr("Cancel"), role: .cancel).show(on: owner.window)
    }
    static func menu(_ g: Group, _ owner: BrowserWindow) -> Menu {
        Menu([MenuItem(tr("Rename…")) { [weak owner] in if let owner { ask(owner, g) } }, .separator, MenuItem(tr("Delete…")) { [weak owner] in
            Alert(tr("Do you want to delete the group “\(g.name)”?"), message: tr("Its \(g.tabs.count) tabs are closed.", one: "Its tab is closed.", count: g.tabs.count)).button(tr("Delete"), role: .destructive) {
                for w in BrowserWindow.all where w.group == g.id { w.show(group: nil) }
                shared.remove(g.id)
            }.button(tr("Cancel"), role: .cancel).show(on: owner?.window)
        }])
    }
}
