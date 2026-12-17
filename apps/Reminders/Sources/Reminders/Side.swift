import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be looked at: tiles for what fits from all lists and for pinned lists, the lists in their groups, and the tags.
final class ListSide: View {
    weak var controller: RemindersWindow? { didSet { refresh() } }
    private let tiles = TileGrid(), chips = TagChips(), stack = Stack(.vertical, spacing: 1, insets: Insets(top: 4, left: 10, bottom: 12, right: 10), alignment: .fill), scroller: ScrollView
    private var rows: [Place: ListRow] = [:], groupRows: [String: GroupRow] = [:]
    private(set) var markedList: String?
    /// The mouse is over the lists with something in its hand.
    private(set) var isMarked = false
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(stack)
        super.init(frame: frame)
        addSubview(scroller)
        tiles.onPick = { [unowned self] in controller?.show($0) }
        tiles.menuOf = { [unowned self] in menu(ofTile: $0) }
        chips.onPick = { [unowned self] in controller?.show($0) }
        chips.menuOf = { [unowned self] in menu(ofTag: $0) }
        accessibilityLabel = tr("Lists")
    }
    func refresh() {
        guard let controller else { return }
        let place: Place? = controller.isSearching ? nil : controller.place, accounts = AccountSettings.store.settings, data = ListsData.now
        let all = Todo.shared.lists.map(\.info).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        let pinned = all.filter { data.looks[$0.id]?.isPinned == true }.map { Place.list($0.id) }
        tiles.show(Place.overviews.filter { !data.hiddenTiles.contains($0.id) } + pinned, chosen: place)
        let focused = rows.first { $1.isFocused }?.key
        stack.subviews.forEach { $0.removeFromSuperview() }
        stack.addSubview(tiles)
        var old = rows, oldGroups = groupRows
        (rows, groupRows) = ([:], [:])
        func row(_ p: Place, _ name: String, _ tint: Color, indent: Bool = false) {
            let row = old.removeValue(forKey: p) ?? ListRow(p, self)
            row.show(name, Todo.shared.count(p), tint, symbol: p.symbol, isOn: place == p, indent: indent)
            rows[p] = row
            stack.addSubview(row)
        }
        func lists(_ title: String, _ books: [BookInfo], problem: String? = nil, own: Bool = false) {
            guard !books.isEmpty || own && !data.smart.isEmpty else { return }
            stack.addSubview(GroupTitle(title, problem: problem))
            // Groups first where the first of their lists would be, then lists by themselves.
            var shownGroups = Set<String>()
            for info in books {
                if let gid = data.looks[info.id]?.group, let group = data.groups.first(where: { $0.id == gid }) {
                    guard shownGroups.insert(gid).inserted else { continue }
                    let members = books.filter { data.looks[$0.id]?.group == gid }
                    let g = oldGroups.removeValue(forKey: gid) ?? GroupRow(gid, self)
                    g.show(group.name, isOpen: group.isOpen, count: members.reduce(0) { $0 + Todo.shared.count(.list($1.id)) })
                    groupRows[gid] = g
                    stack.addSubview(g)
                    if group.isOpen { for m in members { row(.list(m.id), m.name, m.tint, indent: true) } }
                } else { row(.list(info.id), info.name, info.tint) }
            }
            if own { for s in data.smart { row(.smart(s.id), s.name, Color(s.color) ?? Color(hex: 0x3B82F6)) } }
        }
        lists(tr("My Lists"), all.filter { one in !accounts.accounts.contains { $0.id == one.account } }, own: true)
        for account in accounts.accounts { lists(account.name, all.filter { $0.account == account.id }, problem: accounts.problems[account.id]) }
        let tags = Todo.shared.tags
        if !tags.isEmpty {
            stack.addSubview(GroupTitle(tr("Tags"), problem: nil))
            chips.show(tags, chosen: place)
            stack.addSubview(chips)
        }
        if let focused, let row = rows[focused], !row.isFocused { controller.window.focus(row) }
        setNeedsLayout()
        accessibilityChanged()
    }
    func pick(_ p: Place) { controller?.show(p) }
    /// Up and down go through the lists.
    func step(from p: Place, _ by: Int) {
        let all = stack.subviews.compactMap { $0 as? ListRow }
        guard let i = all.firstIndex(where: { $0.place == p }), all.indices.contains(i + by) else { return }
        pick(all[i + by].place)
        controller?.window.focus(all[i + by])
    }
    func toggle(group id: String) { ListsData.store.change { d in if let i = d.groups.firstIndex(where: { $0.id == id }) { d.groups[i].isOpen.toggle() } } }

    // MARK: Dropping reminders

    func mark(at p: Point?) {
        let q = p.map { convertFromWindow($0) }
        isMarked = q.map { bounds.contains($0) } ?? false
        markedList = nil
        for (place, row) in rows {
            guard case .list(let id) = place else { row.isMarked = false; continue }
            row.isMarked = isMarked && !Todo.shared.isFixed(id) && row.bounds.contains(row.convertFromWindow(p!))
            if row.isMarked { markedList = id }
        }
    }

    // MARK: Menus

    override func menu(for event: MouseEvent) -> Menu? { controller.map { c in Menu(newItems(c) + [.separator, MenuItem(tr("Show"), submenu: Menu(tileItems()))]) } }
    private func newItems(_ c: RemindersWindow) -> [MenuItem] {
        [MenuItem(tr("New List…")) { c.newList() }, MenuItem(tr("New Group…")) { c.newGroup() }, MenuItem(tr("New Smart List…")) { c.newSmartList() }]
    }
    /// Which overviews are shown.
    func tileItems() -> [MenuItem] {
        let hidden = ListsData.now.hiddenTiles
        return Place.overviews.map { p in
            MenuItem(p.title, state: hidden.contains(p.id) ? .off : .on) { ListsData.store.change { d in if d.hiddenTiles.contains(p.id) { d.hiddenTiles.removeAll { $0 == p.id } } else { d.hiddenTiles.append(p.id) } } }
        }
    }
    private func menu(ofTile p: Place) -> Menu? {
        if case .list = p { return menu(of: p) }
        return Menu([MenuItem(tr("Hide “\(p.title)”")) { ListsData.store.change { $0.hiddenTiles.append(p.id) } }, .separator, MenuItem(tr("Show"), submenu: Menu(tileItems()))])
    }
    private func menu(ofTag t: String) -> Menu? {
        guard let controller else { return nil }
        return Menu([
            MenuItem(tr("Rename Tag…")) { Ask.name(tr("Rename Tag"), t, button: tr("Rename"), on: controller.window) { Todo.shared.renameTag(t, to: Hashtags.clean($0)) } },
            MenuItem(tr("Delete Tag…")) {
                Alert(tr("Delete the tag “#\(t)”?"), message: tr("The reminders stay; only the tag is taken off them."), style: .warning)
                    .button(tr("Delete Tag"), role: .destructive) { Todo.shared.renameTag(t, to: nil) }.button(tr("Cancel"), role: .cancel).show(on: controller.window)
            },
        ])
    }
    func menu(of p: Place) -> Menu? {
        guard let controller else { return nil }
        if case .smart(let id) = p {
            return Menu([
                MenuItem(tr("Edit Smart List…")) { controller.editSmartList(id) },
                MenuItem(tr("Delete Smart List…")) {
                    let name = ListsData.now.smart.first { $0.id == id }?.name ?? ""
                    Alert(tr("Delete “\(name)”?"), message: tr("The reminders it gathers stay in their lists."), style: .warning)
                        .button(tr("Delete"), role: .destructive) { ListsData.store.change { $0.smart.removeAll { $0.id == id } }; if controller.place == p { controller.show(.today) } }
                        .button(tr("Cancel"), role: .cancel).show(on: controller.window)
                },
            ])
        }
        guard case .list(let id) = p, let info = Books.shared[id]?.info else { return nil }
        let fixed = info.isReadOnly || info.subscription != nil, group = Todo.shared.lists.map(\.info).filter { $0.account == info.account }.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        let i = group.firstIndex { $0.id == id } ?? 0, look = ListsData.look(id), data = ListsData.now
        func move(_ by: Int) {
            var new = group
            new.swapAt(i, i + by)
            Books.shared.together { for (n, var one) in new.enumerated() where one.order != n { one.order = n; Books.shared.save(one) } }
        }
        let groups = [MenuItem(tr("None", context: "group"), state: look.group == nil ? .on : .off) { ListsData.change(id) { $0.group = nil } }, .separator]
            + data.groups.map { g in MenuItem(g.name, state: look.group == g.id ? .on : .off) { ListsData.change(id) { $0.group = g.id } } }
            + [.separator, MenuItem(tr("New Group…")) { controller.newGroup(with: [id]) }]
        return Menu([
            MenuItem(tr("Show List Info…")) { controller.editList(info) },
            MenuItem(look.isPinned ? tr("Unpin List") : tr("Pin List")) { ListsData.change(id) { $0.isPinned.toggle() } },
            MenuItem(tr("Move to Group"), submenu: Menu(groups)),
            MenuItem(tr("Move Up"), isEnabled: i > 0) { move(-1) }, MenuItem(tr("Move Down"), isEnabled: i + 1 < group.count) { move(1) }, .separator,
            MenuItem(tr("Save as Template…")) { controller.saveTemplate(of: id) },
            MenuItem(tr("Print…")) { controller.show(p); PrintDialog.show(controller.printPages(), on: controller.window) }, .separator,
            MenuItem(info.subscription == nil ? tr("Delete…") : tr("Unsubscribe…"), isEnabled: !fixed || info.subscription != nil) { BookSheet.delete(info, .tasks, on: controller.window) },
        ])
    }
    func menu(ofGroup id: String) -> Menu? {
        guard let controller, let g = ListsData.now.groups.first(where: { $0.id == id }) else { return nil }
        return Menu([
            MenuItem(tr("Rename Group…")) { Ask.name(tr("Rename Group"), g.name, button: tr("Rename"), on: controller.window) { name in ListsData.store.change { d in if let i = d.groups.firstIndex(where: { $0.id == id }) { d.groups[i].name = name } } } },
            MenuItem(tr("Add Lists…")) { controller.newGroup(editing: id) },
            MenuItem(tr("Ungroup")) { ListsData.store.change { d in d.groups.removeAll { $0.id == id }; for (k, var l) in d.looks where l.group == id { l.group = nil; d.looks[k] = l } } },
        ])
    }
    override func layout() { scroller.frame = bounds }
    override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }
}

/// Tiles two beside each other: Today, Scheduled and so on, and pinned lists, with how many there are.
private final class TileGrid: View {
    var onPick: (Place) -> Void = { _ in }
    var menuOf: (Place) -> Menu? = { _ in nil }
    private var tiles: [SmartTile] = []
    private static let height = 58.0, gap = 8.0
    func show(_ places: [Place], chosen: Place?) {
        if tiles.map(\.place) != places {
            tiles.forEach { $0.removeFromSuperview() }
            tiles = places.map { place in SmartTile(place, { [unowned self] in onPick(place) }, { [unowned self] in menuOf(place) }) }
            tiles.forEach(addSubview)
            setNeedsLayout()
        }
        for tile in tiles { tile.show(Todo.shared.count(tile.place), isOn: tile.place == chosen) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let lines = Double((tiles.count + 1) / 2)
        return Size(width ?? 200, lines == 0 ? 0 : lines * Self.height + (lines - 1) * Self.gap + 4)
    }
    override func layout() {
        let w = ((bounds.width - Self.gap) / 2).rounded(.down)
        for (i, tile) in tiles.enumerated() {
            // The last one has a line of its own.
            let wide = i == tiles.count - 1 && i % 2 == 0, column = Theme.isRightToLeft ? 1 - i % 2 : i % 2
            tile.frame = Rect(wide ? 0 : Double(column) * (bounds.width - w), Double(i / 2) * (Self.height + Self.gap), wide ? bounds.width : w, Self.height)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Overviews")) }
}
private final class SmartTile: PressControl {
    let place: Place
    private let action: () -> Void, menu: () -> Menu?
    private var count = 0, isOn = false, title = CachedText(), number = CachedText()
    init(_ place: Place, _ action: @escaping () -> Void, _ menu: @escaping () -> Menu?) { (self.place, self.action, self.menu) = (place, action, menu); super.init() }
    func show(_ count: Int, isOn: Bool) { if count != self.count || isOn != self.isOn { (self.count, self.isOn) = (count, isOn); setNeedsDisplay(); accessibilityChanged() } }
    override func press() { action() }
    override func menu(for event: MouseEvent) -> Menu? { menu() }
    override var ringRadius: Double { 10 }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width, tint = place.tint
        canvas.fill(bounds, radius: 10, pressed(isOn ? tint : theme.text.opacity(Theme.appearance == .dark ? 0.09 : 0.055)))
        let spot = Rect(rtl ? w - 34 : 10, 8, 24, 24), white = Color(1, 1, 1)
        canvas.fill(spot, radius: 12, isOn ? white : tint)
        canvas.draw(place.symbol, in: spot, size: 15, weight: 1.9, isOn ? tint : white)
        number.draw(DateWords.number(count), in: Rect(rtl ? 10 : 40, 6, w - 50, 28), font: Font(size: 20, weight: 700), color: isOn ? white : theme.text, alignment: .trailing, on: canvas)
        title.draw(place.title, in: Rect(10, 35, w - 20, 18), font: Font(size: 12, weight: 600), color: isOn ? white : theme.secondaryText, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.radioButton, label: tr("\(place.title), \(count)")); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
}
private final class GroupTitle: View {
    private let title: String, problem: String?
    private var text = CachedText()
    init(_ title: String, problem: String?) { (self.title, self.problem) = (title, problem); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 34) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft
        text.draw(title, in: Rect(rtl ? 24 : 8, 14, bounds.width - 32, 16), font: Font(size: 11, weight: 600), color: theme.secondaryText, on: canvas)
        if problem != nil { canvas.draw(.warning, in: Rect(rtl ? 4 : bounds.width - 22, 13, 18, 18), size: 14, weight: 1.6, Color(hex: 0xF59E0B)) }
    }
    override var accessibility: Accessibility? { var out = Accessibility(.heading, label: title); out.description = problem; return out }
}
/// A list, or a list of one's own that gathers.
private final class ListRow: PressControl {
    let place: Place
    private unowned let side: ListSide
    private var name = "", count = 0, tint = Color(0, 0, 0), symbol = Symbol.list, isOn = false, indent = false, text = CachedText(), number = CachedText()
    /// Something is about to be dropped here.
    var isMarked = false { didSet { if isMarked != oldValue { setNeedsDisplay() } } }
    init(_ place: Place, _ side: ListSide) { (self.place, self.side) = (place, side); super.init() }
    func show(_ name: String, _ count: Int, _ tint: Color, symbol: Symbol, isOn: Bool, indent: Bool) {
        (self.name, self.count, self.tint, self.symbol, self.isOn, self.indent) = (name, count, tint, symbol, isOn, indent)
        setNeedsDisplay(); accessibilityChanged()
    }
    override func press() { side.pick(place) }
    override func menu(for event: MouseEvent) -> Menu? { side.menu(of: place) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.isEmpty, event.key == .up || event.key == .down { side.step(from: place, event.key == .up ? -1 : 1); return true }
        return super.keyDown(event)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 32) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width, white = Color(1, 1, 1), isActive = base?.isActive == true, x = indent ? 22.0 : 8
        let strong = isMarked || isOn && isActive, back = isMarked ? theme.accent : isOn ? isActive ? theme.accent : theme.text.opacity(0.1) : isPressed ? theme.text.opacity(0.06) : nil
        if let back { canvas.fill(bounds, radius: 7, back) }
        let spot = Rect(rtl ? w - x - 22 : x, 5, 22, 22)
        canvas.fill(spot, radius: 11, tint)
        canvas.draw(symbol, in: spot, size: 13, weight: 1.9, white)
        text.draw(name, in: Rect(rtl ? 42 : x + 30, 0, w - x - 72, bounds.height), font: Font(size: 13), color: strong ? white : theme.text, on: canvas)
        number.draw(DateWords.number(count), in: Rect(rtl ? 8 : w - 42, 0, 34, bounds.height), font: Font(size: 12), color: strong ? white : theme.secondaryText, alignment: .trailing, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.radioButton, label: tr("\(name), \(count)")); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
}
/// Lists put together, which open and close.
private final class GroupRow: PressControl {
    let id: String
    private unowned let side: ListSide
    private var name = "", isOpen = true, count = 0, text = CachedText(), number = CachedText()
    init(_ id: String, _ side: ListSide) { (self.id, self.side) = (id, side); super.init() }
    func show(_ name: String, isOpen: Bool, count: Int) { (self.name, self.isOpen, self.count) = (name, isOpen, count); setNeedsDisplay(); accessibilityChanged() }
    override func press() { side.toggle(group: id) }
    override func menu(for event: MouseEvent) -> Menu? { side.menu(ofGroup: id) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.isEmpty, event.key == (Theme.isRightToLeft ? .left : .right), !isOpen { side.toggle(group: id); return true }
        if event.modifiers.isEmpty, event.key == (Theme.isRightToLeft ? .right : .left), isOpen { side.toggle(group: id); return true }
        return super.keyDown(event)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 32) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width
        if isPressed { canvas.fill(bounds, radius: 7, theme.text.opacity(0.06)) }
        canvas.draw(isOpen ? .chevronDown : rtl ? .chevronLeft : .chevronRight, in: Rect(rtl ? w - 22 : 4, 8, 16, 16), size: 11, weight: 2, theme.secondaryText)
        canvas.draw(.folderStack, in: Rect(rtl ? w - 46 : 20, 6, 20, 20), size: 16, weight: 1.6, theme.accent)
        text.draw(name, in: Rect(rtl ? 42 : 46, 0, w - 88, bounds.height), font: Font(size: 13, weight: 500), color: theme.text, on: canvas)
        if !isOpen { number.draw(DateWords.number(count), in: Rect(rtl ? 8 : w - 42, 0, 34, bounds.height), font: Font(size: 12), color: theme.secondaryText, alignment: .trailing, on: canvas) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: name)
        (out.description, out.actions) = (isOpen ? tr("Open", context: "group") : tr("Closed", context: "group"), [.press])
        return out
    }
}
/// The tags as small capsules side by side, which wrap.
private final class TagChips: View {
    var onPick: (Place) -> Void = { _ in }
    var menuOf: (String) -> Menu? = { _ in nil }
    private var chips: [Chip] = []
    func show(_ tags: [String], chosen: Place?) {
        let places = [Place.tags] + tags.map { Place.tag($0) }
        if chips.map(\.place) != places {
            chips.forEach { $0.removeFromSuperview() }
            chips = places.map { p in
                Chip(p, { [unowned self] in onPick(p) }, { [unowned self] in if case .tag(let t) = p { menuOf(t) } else { nil } })
            }
            chips.forEach(addSubview)
        }
        for chip in chips { chip.isOn = chip.place == chosen }
        setNeedsLayout()
    }
    private func arrange(_ width: Double, _ place: (Chip, Rect) -> Void) -> Double {
        var x = 4.0, y = 2.0
        for chip in chips {
            let w = min(width - 8, chip.naturalSize().width)
            if x + w > width - 4, x > 4 { (x, y) = (4, y + 30) }
            place(chip, Rect(Theme.isRightToLeft ? width - x - w : x, y, w, 26))
            x += w + 6
        }
        return chips.isEmpty ? 0 : y + 30
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let w = width ?? 200; return Size(w, arrange(w) { _, _ in }) }
    override func layout() { _ = arrange(bounds.width) { $0.frame = $1 } }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Tags")) }
}
private final class Chip: PressControl {
    let place: Place
    private let action: () -> Void, menu: () -> Menu?
    private var text = CachedText()
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    init(_ place: Place, _ action: @escaping () -> Void, _ menu: @escaping () -> Menu?) { (self.place, self.action, self.menu) = (place, action, menu); super.init() }
    override func press() { action() }
    override func menu(for event: MouseEvent) -> Menu? { menu() }
    override var ringRadius: Double { 13 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(place.title, font: Font(size: 12, weight: 500), color: theme.text).width.rounded(.up) + 22, 26) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 13, pressed(isOn ? theme.accent : theme.text.opacity(Theme.appearance == .dark ? 0.12 : 0.07)))
        text.draw(place.title, in: bounds.insetBy(11, 0), font: Font(size: 12, weight: 500), color: isOn ? theme.onAccent : theme.text, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.radioButton, label: place.title); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
}
