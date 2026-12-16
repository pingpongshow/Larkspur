import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be looked at: tiles for what fits from all lists, and the lists.
final class ListSide: View {
    weak var controller: RemindersWindow? { didSet { refresh() } }
    private let tiles = TileGrid(), stack = Stack(.vertical, spacing: 1, insets: Insets(top: 4, left: 10, bottom: 12, right: 10), alignment: .fill), scroller: ScrollView
    private var rows: [String: ListRow] = [:]
    private(set) var markedList: String?
    /// The mouse is over the lists with something in its hand.
    private(set) var isMarked = false
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(stack)
        super.init(frame: frame)
        addSubview(scroller)
        tiles.onPick = { [unowned self] in controller?.show($0) }
        accessibilityLabel = tr("Lists")
    }
    func refresh() {
        guard let controller else { return }
        let place: Place? = controller.isSearching ? nil : controller.place, accounts = AccountSettings.store.settings
        tiles.show(place)
        let focused = rows.first { $1.isFocused }?.key
        stack.subviews.forEach { $0.removeFromSuperview() }
        stack.addSubview(tiles)
        var old = rows
        rows = [:]
        func group(_ title: String, _ books: [BookInfo], problem: String? = nil) {
            guard !books.isEmpty else { return }
            stack.addSubview(GroupTitle(title, problem: problem))
            for info in books {
                let row = old.removeValue(forKey: info.id) ?? ListRow(info.id, self)
                row.show(info.name, Todo.shared.count(.list(info.id)), info.tint, isOn: place == .list(info.id))
                rows[info.id] = row
                stack.addSubview(row)
            }
        }
        let all = Todo.shared.lists.map(\.info).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        group(tr("My Lists"), all.filter { one in !accounts.accounts.contains { $0.id == one.account } })
        for account in accounts.accounts { group(account.name, all.filter { $0.account == account.id }, problem: accounts.problems[account.id]) }
        if let focused, let row = rows[focused], !row.isFocused { controller.window.focus(row) }
        setNeedsLayout()
        accessibilityChanged()
    }
    func pick(_ id: String) { controller?.show(.list(id)) }
    /// Up and down go through the lists.
    func step(from id: String, _ by: Int) {
        let all = stack.subviews.compactMap { $0 as? ListRow }
        guard let i = all.firstIndex(where: { $0.id == id }), all.indices.contains(i + by) else { return }
        pick(all[i + by].id)
        controller?.window.focus(all[i + by])
    }

    // MARK: Dropping reminders

    func mark(at p: Point?) {
        let q = p.map { convertFromWindow($0) }
        isMarked = q.map { bounds.contains($0) } ?? false
        markedList = nil
        for (id, row) in rows {
            row.isMarked = isMarked && !Todo.shared.isFixed(id) && row.bounds.contains(row.convertFromWindow(p!))
            if row.isMarked { markedList = id }
        }
    }

    // MARK: Menus

    override func menu(for event: MouseEvent) -> Menu? { controller.map { c in Menu([MenuItem(tr("New List…")) { c.newList() }]) } }
    func menu(of id: String) -> Menu? {
        guard let controller, let info = Books.shared[id]?.info else { return nil }
        let fixed = info.isReadOnly || info.subscription != nil, group = Todo.shared.lists.map(\.info).filter { $0.account == info.account }.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        let i = group.firstIndex { $0.id == id } ?? 0
        func move(_ by: Int) {
            var new = group
            new.swapAt(i, i + by)
            Books.shared.together { for (n, var one) in new.enumerated() where one.order != n { one.order = n; Books.shared.save(one) } }
        }
        return Menu([
            MenuItem(tr("Change Name or Color…")) { BookSheet.show(.tasks, info, on: controller.window) },
            MenuItem(tr("Move Up"), isEnabled: i > 0) { move(-1) }, MenuItem(tr("Move Down"), isEnabled: i + 1 < group.count) { move(1) }, .separator,
            MenuItem(tr("New List…")) { controller.newList() }, .separator,
            MenuItem(info.subscription == nil ? tr("Delete…") : tr("Unsubscribe…"), isEnabled: !fixed || info.subscription != nil) { BookSheet.delete(info, .tasks, on: controller.window) },
        ])
    }
    override func layout() { scroller.frame = bounds }
    override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }
}

/// Two tiles beside each other: Today, Scheduled and so on, with how many there are.
private final class TileGrid: View {
    var onPick: (Place) -> Void = { _ in }
    private var tiles: [SmartTile] = []
    private static let height = 58.0, gap = 8.0
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        tiles = Place.smart.map { place in SmartTile(place) { [unowned self] in onPick(place) } }
        tiles.forEach(addSubview)
    }
    func show(_ place: Place?) { for tile in tiles { tile.show(Todo.shared.count(tile.place), isOn: tile.place == place) } }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, 3 * Self.height + 2 * Self.gap + 4) }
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
    private let action: () -> Void
    private var count = 0, isOn = false, title = CachedText(), number = CachedText()
    init(_ place: Place, _ action: @escaping () -> Void) { (self.place, self.action) = (place, action); super.init() }
    func show(_ count: Int, isOn: Bool) { if count != self.count || isOn != self.isOn { (self.count, self.isOn) = (count, isOn); setNeedsDisplay(); accessibilityChanged() } }
    override func press() { action() }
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
private final class ListRow: PressControl {
    let id: String
    private unowned let side: ListSide
    private var name = "", count = 0, tint = Color(0, 0, 0), isOn = false, text = CachedText(), number = CachedText()
    /// Something is about to be dropped here.
    var isMarked = false { didSet { if isMarked != oldValue { setNeedsDisplay() } } }
    init(_ id: String, _ side: ListSide) { (self.id, self.side) = (id, side); super.init() }
    func show(_ name: String, _ count: Int, _ tint: Color, isOn: Bool) { (self.name, self.count, self.tint, self.isOn) = (name, count, tint, isOn); setNeedsDisplay(); accessibilityChanged() }
    override func press() { side.pick(id) }
    override func menu(for event: MouseEvent) -> Menu? { side.menu(of: id) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.isEmpty, event.key == .up || event.key == .down { side.step(from: id, event.key == .up ? -1 : 1); return true }
        return super.keyDown(event)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 32) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width, white = Color(1, 1, 1), isActive = base?.isActive == true
        let strong = isMarked || isOn && isActive, back = isMarked ? theme.accent : isOn ? isActive ? theme.accent : theme.text.opacity(0.1) : isPressed ? theme.text.opacity(0.06) : nil
        if let back { canvas.fill(bounds, radius: 7, back) }
        let spot = Rect(rtl ? w - 30 : 8, 5, 22, 22)
        canvas.fill(spot, radius: 11, tint)
        canvas.draw(.list, in: spot, size: 13, weight: 1.9, white)
        text.draw(name, in: Rect(rtl ? 42 : 38, 0, w - 80, bounds.height), font: Font(size: 13), color: strong ? white : theme.text, on: canvas)
        number.draw(DateWords.number(count), in: Rect(rtl ? 8 : w - 42, 0, 34, bounds.height), font: Font(size: 12), color: strong ? white : theme.secondaryText, alignment: .trailing, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.radioButton, label: tr("\(name), \(count)")); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
}
