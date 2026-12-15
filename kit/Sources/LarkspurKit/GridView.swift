import Foundation

/// Tiles side by side, such as covers and photos, with titles above groups of
/// them. Only those in view exist, so there can be any number.
public final class GridView: View {
    public struct Section: Equatable {
        public var title: String, note: String, count: Int
        public init(_ title: String = "", note: String = "", count: Int) { (self.title, self.note, self.count) = (title, note, count) }
    }
    public private(set) var sections: [Section] = []
    public private(set) var count = 0
    /// The least width of a tile. They grow to fill a row.
    public var tileWidth: Double { didSet { if tileWidth != oldValue { keepPlace { grid.setNeedsLayout(); scroller.setNeedsLayout() } } } }
    /// How tall they are then.
    public var tileHeight: (Double) -> Double = { $0 }
    public var gap = 16.0, margin = 20.0
    /// Makes the tile for a place.
    public var makeTile: (Int) -> GridTile = { _ in GridTile() }
    public var onSelect: (IndexSet) -> Void = { _ in }
    /// A double click, or Return.
    public var onOpen: (Int) -> Void = { _ in }
    /// One click opens already, and nothing stays selected.
    public var opensAtOnce = false
    public var tileMenu: (IndexSet) -> Menu? = { _ in nil }
    /// The files behind tiles, which makes it possible to drag them.
    public var files: ((IndexSet) -> [String])?
    /// Space was pressed.
    public var onSpace: (() -> Void)?
    public var onScroll: () -> Void = {}
    public var emptyMessage = "" { didSet { if emptyMessage != oldValue { grid.setNeedsDisplay(); base?.accessibilityNeedsUpdate() } } }
    /// Stands above everything and is scrolled with it.
    public let header: View?

    fileprivate var selection = ListSelection()
    fileprivate let grid = Grid()
    private let scroller: ScrollView

    public init(tileWidth: Double, header: View? = nil) {
        (self.tileWidth, self.header) = (tileWidth, header)
        scroller = ScrollView(grid)
        super.init()
        grid.owner = self
        scroller.background = { $0.fieldBackground }
        scroller.onScroll = { [unowned self] in onScroll() }
        if let header { grid.addSubview(header) }
        addSubview(scroller)
    }
    public var allowsMultipleSelection: Bool { get { selection.allowsMultiple } set { selection.allowsMultiple = newValue } }
    public var selected: IndexSet { get { selection.rows } set { change { $0.set(newValue) } } }
    /// The one that was chosen last.
    public var lead: Int? { selection.lead }

    /// What there is now. `selected` says where the selected ones are, and nobody is told of it.
    public func show(_ new: [Section], selected: IndexSet = []) {
        sections = new
        count = new.reduce(0) { $0 + $1.count }
        selection.restore(selected, lead: selection.lead, count: count)
        grid.removeTiles()
        // The places are right at once, and the scroller knows of them with the next layout.
        isStale = true
        grid.measure(grid.bounds.width)
        scroller.setNeedsLayout()
        grid.setNeedsLayout()
        grid.setNeedsDisplay()
        base?.accessibilityNeedsUpdate()
    }
    public func show(_ count: Int, selected: IndexSet = []) { show([Section(count: count)], selected: selected) }
    /// The tiles show something else in the same places.
    public func refresh() { grid.tiles.values.forEach { $0.refresh() } }
    public func tile(_ i: Int) -> GridTile? { grid.tiles[i] }
    public func focus() { base?.focus(grid) }
    public func scroll(to i: Int, animated: Bool = true) {
        guard i < count else { return }
        if isStale { wantsEnd = false; kept = i; setNeedsLayout() } else { scroller.scrollToVisible(grid.frame(of: i).insetBy(-gap / 2), animated: animated) }
    }
    private var isStale = false
    public func scrollToStart() { wantsEnd = false; scroller.scroll(to: Point(0, 0), animated: false) }
    /// Also when what there is now is not laid out yet.
    public func scrollToEnd() { wantsEnd = true; kept = nil; setNeedsLayout() }
    private var wantsEnd = false
    public var isAtEnd: Bool { let v = scroller.visibleRect; return wantsEnd || v.y + v.height >= scroller.document.frame.height - 2 }
    /// The first one that can be seen.
    public var firstVisible: Int? { grid.visibleTiles.first }
    private func keepPlace(_ body: () -> Void) {
        let first = selection.lead.flatMap { grid.visibleTiles.contains($0) ? $0 : nil } ?? firstVisible
        body()
        guard let first, host != nil else { return }
        kept = first
        setNeedsLayout()
    }
    private var kept: Int?
    public override func layout() {
        scroller.frame = bounds
        if wantsEnd, bounds.height > 0 {
            wantsEnd = false
            scroller.layout()
            scroller.scroll(to: Point(0, max(0, scroller.document.frame.height - bounds.height)), animated: false)
        }
        guard let i = kept else { return }
        kept = nil
        scroller.layout()
        let f = grid.frame(of: i)
        scroller.scroll(to: Point(0, f.y + f.height / 2 - bounds.height / 2), animated: false)
    }

    fileprivate func change(_ body: (inout ListSelection) -> Void) {
        let old = selection
        body(&selection)
        guard selection != old else { return }
        grid.showSelection()
        base?.accessibilityNeedsUpdate()
        if selection.rows != old.rows { onSelect(selection.rows) }
    }

    fileprivate final class Grid: View {
        unowned var owner: GridView!
        var tiles: [Int: GridTile] = [:]
        private var titles: [Int: SectionTitle] = [:]
        private struct Place { var y: Double, first: Int, count: Int, rows: Int, top: Double }
        private var places: [Place] = [], columns = 1, size = Size(1, 1), height = 0.0, start = 0.0, pressed: (Int, Point)?

        func removeTiles() {
            tiles.values.forEach { $0.removeFromSuperview() }; titles.values.forEach { $0.removeFromSuperview() }
            (tiles, titles) = ([:], [:])
        }
        func showSelection() {
            for (i, tile) in tiles { tile.isSelected = owner.selection.rows.contains(i); tile.hasRing = isFocused && base?.isKey == true && i == owner.selection.lead }
        }
        func measure(_ width: Double) {
            let room = width - 2 * owner.margin
            columns = max(1, Int((room + owner.gap) / (owner.tileWidth + owner.gap)))
            let w = max(1, (room - Double(columns - 1) * owner.gap) / Double(columns))
            size = Size(w, owner.tileHeight(w).rounded())
            start = owner.header.map { $0.naturalSize(forWidth: width).height } ?? 0
            var y = start + owner.margin, first = 0
            places = owner.sections.map { s in
                let rows = (s.count + columns - 1) / columns, top = s.title.isEmpty ? 0 : 38.0
                defer { y += top + Double(rows) * (size.height + owner.gap) + (top > 0 ? 8 : 0); first += s.count }
                return Place(y: y, first: first, count: s.count, rows: rows, top: top)
            }
            height = y - (owner.count > 0 ? owner.gap : 0) + owner.margin
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { measure(width ?? 600); return Size(width ?? 600, height) }
        private func section(of i: Int) -> Int {
            var (low, high) = (0, places.count - 1)
            while low < high { let mid = (low + high + 1) / 2; if places[mid].first <= i { low = mid } else { high = mid - 1 } }
            // Empty ones begin at the same place.
            while low > 0, places[low].count == 0 { low -= 1 }
            return low
        }
        func frame(of i: Int) -> Rect {
            guard i < owner.count, !places.isEmpty else { return Rect(0, 0, 0, 0) }
            let p = places[section(of: i)], n = i - p.first, column = n % columns
            let x = owner.margin + Double(Theme.isRightToLeft ? columns - 1 - column : column) * (size.width + owner.gap), right = x + size.width
            return Rect(x.rounded(), p.y + p.top + Double(n / columns) * (size.height + owner.gap), right.rounded() - x.rounded(), size.height)
        }
        private func index(at p: Point) -> Int? {
            let all = visibleTiles
            return all.isEmpty ? nil : all.first { frame(of: $0).contains(p) }
        }
        private var visible: Rect { (superview?.superview as? ScrollView)?.visibleRect ?? bounds }
        private var visibleSections: Range<Int> {
            let v = visible
            // Sections are in order, so find the first that ends below the top.
            var (low, high) = (0, places.count)
            func end(_ p: Place) -> Double { p.y + p.top + Double(p.rows) * (size.height + owner.gap) }
            while low < high { let mid = (low + high) / 2; if end(places[mid]) < v.y { low = mid + 1 } else { high = mid } }
            var last = low
            while last < places.count, places[last].y < v.y + v.height { last += 1 }
            return low..<last
        }
        var visibleTiles: Range<Int> {
            let v = visible, some = visibleSections
            guard !some.isEmpty else { return 0..<0 }
            let step = size.height + owner.gap
            func row(_ p: Place, _ y: Double) -> Int { max(0, Int(((y - p.y - p.top) / step).rounded(.down))) }
            let a = places[some.first!], b = places[some.last!]
            let first = min(a.first + row(a, v.y) * columns, a.first + a.count), last = min(b.first + (row(b, v.y + v.height) + 1) * columns, b.first + b.count)
            return first..<max(first, b.y + b.top > v.y + v.height ? b.first : last)
        }
        override func layout() { measure(bounds.width); owner.isStale = false; owner.header?.frame = Rect(0, 0, bounds.width, start); update() }
        override func visibleAreaChanged() { update() }
        private func update() {
            let range = visibleTiles, some = visibleSections
            for (i, tile) in tiles where !range.contains(i) { tile.removeFromSuperview(); tiles[i] = nil }
            for (i, title) in titles where !some.contains(i) { title.removeFromSuperview(); titles[i] = nil }
            for i in some where places[i].top > 0 {
                let title = titles[i] ?? { let new = SectionTitle(owner.sections[i]); titles[i] = new; addSubview(new); return new }()
                title.frame = Rect(owner.margin, places[i].y, bounds.width - 2 * owner.margin, places[i].top)
            }
            for i in range {
                let tile = tiles[i] ?? {
                    let new = owner.makeTile(i)
                    (new.index, new.grid) = (i, owner)
                    new.isSelected = owner.selection.rows.contains(i)
                    new.hasRing = isFocused && base?.isKey == true && i == owner.selection.lead
                    tiles[i] = new
                    addSubview(new)
                    return new
                }()
                tile.frame = frame(of: i)
            }
        }
        override func draw(_ canvas: Canvas) {
            guard owner.count == 0, !owner.emptyMessage.isEmpty else { return }
            let layout = TextLayout(owner.emptyMessage, font: Font(size: 14), color: theme.secondaryText, alignment: .center, maxLines: 4, maxWidth: max(40, visible.width - 60))
            canvas.draw(layout, at: Point(30, max(start + 20, visible.y + (visible.height - layout.height) / 2)))
        }

        // Mouse
        override var acceptsMouse: Bool { true }
        override var takesFocusOnClick: Bool { true }
        override func mouseDown(_ event: MouseEvent) {
            pressed = nil
            guard let i = index(at: event.location) else { if event.modifiers.isEmpty { owner.change { $0.select(nil) } }; return }
            pressed = (i, event.location)
            if owner.opensAtOnce { return }
            if event.clickCount == 2, event.modifiers.isEmpty { pressed = nil; return owner.onOpen(i) }
            if event.modifiers.contains(.command) { owner.change { $0.toggle(i) } } else if event.modifiers.contains(.shift) { owner.change { $0.extend(to: i) } }
            // Several may be about to be dragged; one is chosen when the button is let go.
            else if !owner.selection.rows.contains(i) || owner.selection.rows.count == 1 { owner.change { $0.select(i) } }
        }
        override func mouseDragged(_ event: MouseEvent) {
            guard let (i, at) = pressed, abs(event.location.x - at.x) + abs(event.location.y - at.y) > 5, let files = owner.files else { return }
            pressed = nil
            let dragged = owner.selection.rows.contains(i) ? owner.selection.rows : [i], paths = files(dragged)
            guard !paths.isEmpty else { return }
            let label = TextLayout(paths.count == 1 ? (paths[0] as NSString).lastPathComponent : tr("\(paths.count) items", one: "\(paths.count) item", count: paths.count), font: Font(size: 12, weight: 500), color: theme.text, maxWidth: 240)
            let size = Size(label.width + 24, 28)
            beginDrag(files: paths, size: size, grab: Point(12, 14)) { [theme] canvas in
                canvas.fill(Rect(0, 0, size.width, size.height), radius: 8, theme.windowBackground.opacity(0.94))
                canvas.draw(label, at: Point(12, (28 - label.height) / 2))
            }
        }
        override func mouseUp(_ event: MouseEvent) {
            guard let (i, _) = pressed else { return }
            pressed = nil
            guard frame(of: i).contains(event.location) else { return }
            if owner.opensAtOnce { owner.change { $0.select(i) }; owner.onOpen(i) } else if event.modifiers.isEmpty, event.clickCount == 1 { owner.change { $0.select(i) } }
        }
        override func menu(for event: MouseEvent) -> Menu? {
            guard let i = index(at: event.location) else { return owner.tileMenu([]) }
            if !owner.selection.rows.contains(i) { owner.change { $0.select(i) } }
            return owner.tileMenu(owner.selection.rows)
        }

        // Keys
        override var acceptsFocus: Bool { true }
        override func focusChanged() { showSelection() }
        override func windowActivityChanged() { showSelection() }
        override func focusedByKeyboard() { if owner.selection.lead == nil, owner.count > 0 { owner.change { $0.select(visibleTiles.first) } } }
        /// Up and down stay in their column, also from one group to the next.
        private func below(_ i: Int, _ down: Bool) -> Int {
            let s = section(of: i), p = places[s], n = i - p.first, column = n % columns
            if down {
                if n / columns < p.rows - 1 { return min(i + columns, p.first + p.count - 1) }
                return places[(s + 1)...].first { $0.count > 0 }.map { min($0.first + column, $0.first + $0.count - 1) } ?? i
            }
            if n >= columns { return i - columns }
            return places[..<s].last { $0.count > 0 }.map { min($0.first + ($0.rows - 1) * columns + column, $0.first + $0.count - 1) } ?? i
        }
        override func keyDown(_ event: KeyEvent) -> Bool {
            let shift = event.modifiers.contains(.shift), others = event.modifiers.subtracting(.shift)
            guard owner.count > 0 else { return false }
            func go(_ to: Int) -> Bool {
                owner.change { if shift, $0.allowsMultiple { $0.extend(to: to) } else { $0.select(to) } }
                owner.scroll(to: to)
                return true
            }
            let lead = owner.selection.lead, forward = Theme.isRightToLeft ? -1 : 1
            let page = max(1, Int(visible.height / (size.height + owner.gap)))
            switch (event.key, others) {
            case (.character("a"), .command): owner.change { $0.selectAll() }; return owner.allowsMultipleSelection
            case (.home, []), (.up, .command): return go(0)
            case (.end, []), (.down, .command): return go(owner.count - 1)
            case (.left, []), (.right, []), (.up, []), (.down, []), (.pageUp, []), (.pageDown, []):
                guard var to = lead else { return go(visibleTiles.first ?? 0) }
                switch event.key {
                case .left: to -= forward
                case .right: to += forward
                case .up, .down: to = below(to, event.key == .down)
                default: for _ in 0..<page { to = below(to, event.key == .pageDown) }
                }
                return go(min(max(to, 0), owner.count - 1))
            case (.returnKey, []):
                guard !event.isRepeat, let lead else { return false }
                owner.onOpen(lead)
                return true
            case (.space, []):
                guard let onSpace = owner.onSpace, lead != nil else { return false }
                if !event.isRepeat { onSpace() }
                return true
            default: return false
            }
        }
        override func canPerform(_ command: EditCommand) -> Bool { command == .selectAll && owner.allowsMultipleSelection && owner.count > 0 }
        override func perform(_ command: EditCommand) { if canPerform(command) { owner.change { $0.selectAll() } } }

        override var accessibility: Accessibility? {
            var element = Accessibility(.list, label: owner.accessibilityLabel)
            element.allowsMultipleSelection = owner.allowsMultipleSelection
            if owner.count == 0, !owner.emptyMessage.isEmpty { element.description = owner.emptyMessage }
            return element
        }
        override var accessibilityFocus: UInt64 { owner.selection.lead.flatMap { tiles[$0] }?.accessibilityID ?? accessibilityID }
    }
    fileprivate func press(_ i: Int) {
        change { $0.select(i) }
        scroll(to: i)
        if opensAtOnce { onOpen(i) }
    }
}

/// One of them. It draws what it is, and how it looks when selected.
open class GridTile: View {
    public fileprivate(set) var index = 0
    fileprivate weak var grid: GridView?
    public fileprivate(set) var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    /// The keyboard is here.
    public fileprivate(set) var hasRing = false { didSet { if hasRing != oldValue { setNeedsDisplay() } } }
    /// Its content may have changed.
    open func refresh() { setNeedsDisplay() }
    open var label: String { "" }
    open var note: String { "" }
    open override var accessibility: Accessibility? {
        var element = Accessibility(.listItem, label: label)
        (element.description, element.isSelected, element.actions) = (note, isSelected, [.press])
        element.position = .init(index, grid?.count ?? 1)
        return element
    }
    open override func accessibilityPress() { grid?.press(index) }
}

private final class SectionTitle: View {
    private var texts = [CachedText(), CachedText()]
    private let section: GridView.Section
    init(_ section: GridView.Section) { self.section = section; super.init() }
    override func draw(_ canvas: Canvas) {
        let font = Font(size: 15, weight: 700), width = min(TextLayout(section.title, font: font, color: theme.text).width + 1, bounds.width), rtl = Theme.isRightToLeft
        texts[0].draw(section.title, in: Rect(rtl ? bounds.width - width : 0, 4, width, 26), font: font, color: theme.text, on: canvas)
        texts[1].draw(section.note, in: Rect(rtl ? 0 : width + 10, 5, max(0, bounds.width - width - 10), 26), font: Font(size: 12), color: theme.secondaryText, on: canvas)
    }
    override var accessibility: Accessibility? { Accessibility(.heading, label: section.title) }
}
