import Foundation

public final class TableColumn {
    public let title: String
    public var width: Double
    public var minimumWidth: Double
    public var alignment: TextAlignment
    /// Takes the room that the others leave.
    public var isFlexible: Bool
    public var canSort: Bool
    /// Names what the row is. The first column does, unless another one says so.
    public var isMain = false
    let text: (Int) -> String
    let symbol: ((Int) -> Symbol?)?
    let view: ((Int) -> View)?
    /// A small picture before the text, such as the icon of an app. Gets the row
    /// and how many pixels are wanted.
    public var picture: ((_ row: Int, _ pixels: Int) -> Image?)?
    public var pictureSize = 18.0
    /// A coloured dot before the text. The text has to say the same for those who can't see it.
    public var mark: ((_ row: Int, _ theme: Theme) -> Color?)?

    /// A column that shows text, with a symbol before it if wanted.
    public init(_ title: String, width: Double = 120, minimumWidth: Double = 40, alignment: TextAlignment = .leading, isFlexible: Bool = false,
                canSort: Bool = false, symbol: ((Int) -> Symbol?)? = nil, text: @escaping (Int) -> String) {
        (self.title, self.width, self.minimumWidth, self.alignment) = (title, width, minimumWidth, alignment)
        (self.isFlexible, self.canSort, self.symbol, self.text, view) = (isFlexible, canSort, symbol, text, nil)
    }
    /// A column with a view in each row. `text` says what it shows, for screen
    /// readers and for finding rows by typing.
    public init(_ title: String, width: Double = 120, minimumWidth: Double = 40, isFlexible: Bool = false, canSort: Bool = false,
                text: @escaping (Int) -> String, view: @escaping (Int) -> View) {
        (self.title, self.width, self.minimumWidth, alignment) = (title, width, minimumWidth, .leading)
        (self.isFlexible, self.canSort, symbol, self.text, self.view) = (isFlexible, canSort, nil, text, view)
    }
}

/// Rows that belong to others and can be folded away.
public struct TableOutline {
    /// How deep a row lies, 0 for the outermost.
    var level: (Int) -> Int
    /// Nil for a row that has none below it.
    var isExpanded: (Int) -> Bool?
    /// Put in the rows or take them out, and call `refresh`.
    var toggle: (_ row: Int, _ expand: Bool) -> Void
    public init(level: @escaping (Int) -> Int, isExpanded: @escaping (Int) -> Bool?, toggle: @escaping (Int, Bool) -> Void) {
        (self.level, self.isExpanded, self.toggle) = (level, isExpanded, toggle)
    }
}

/// Rows with one or more columns. Only the rows in view exist, so a list can
/// be of any length.
public final class TableView: View {
    public enum Style: Sendable {
        /// Full-width rows on alternating backgrounds.
        case plain
        /// Rows with rounded selection, for short lists.
        case inset
        /// For the places beside a window's content.
        case sidebar
    }

    public let columns: [TableColumn]
    public let style: Style
    public var rowHeight: Double { didSet { reload() } }
    public var rowCount: Int { didSet { if !isRefreshing { selection.resize(rowCount); reload() } } }
    public var allowsMultipleSelection: Bool {
        get { selection.allowsMultiple }
        set { selection.allowsMultiple = newValue }
    }
    public var selectedRows: IndexSet {
        get { selection.rows }
        set { change { $0.set(newValue) } }
    }
    public var onSelect: (IndexSet) -> Void = { _ in }
    /// A row was double-clicked, or Return pressed.
    public var onOpen: (Int) -> Void = { _ in }
    /// A column's title was clicked. Put the rows in order and call `reload`.
    public var onSort: (_ column: Int, _ ascending: Bool) -> Void = { _, _ in }
    public var outline: TableOutline? { didSet { reload() } }
    public var rowMenu: (IndexSet) -> Menu? = { _ in nil }
    /// Rows that only name those below them, such as the letters of a list of
    /// people: they are drawn small and are never chosen.
    public var isHeading: ((Int) -> Bool)?
    fileprivate func heading(_ row: Int) -> Bool { isHeading?(row) ?? false }
    /// For the column titles, such as to choose which columns are shown.
    public var headerMenu: () -> Menu? {
        get { header?.menu ?? { nil } }
        set { header?.menu = newValue }
    }
    /// The files behind rows. With it, pressing the mouse on a row and moving drags them.
    public var files: ((IndexSet) -> [String])?
    /// Rows were dropped between others here: put them before this one.
    public var onMove: ((IndexSet, Int) -> Void)?
    /// Files were dropped, to be put before a row. Nil takes none.
    public var onFiles: (([String], Int) -> Void)?
    public private(set) var sorting: (column: Int, ascending: Bool)? { didSet { header?.sorting = sorting } }
    /// Shown while there are no rows.
    public var emptyMessage = "" { didSet { if emptyMessage != oldValue { rows.setNeedsDisplay(); base?.accessibilityNeedsUpdate() } } }

    fileprivate var selection = ListSelection()
    fileprivate let header: ColumnHeader?
    fileprivate let places: ColumnLayout
    fileprivate let rows = Rows()
    private let scroller: ScrollView

    public init(_ columns: [TableColumn], rowCount: Int = 0, style: Style = .plain, rowHeight: Double? = nil, showsHeader: Bool = true) {
        precondition(!columns.isEmpty)
        self.columns = columns; places = ColumnLayout(columns); self.style = style; self.rowCount = rowCount
        self.rowHeight = rowHeight ?? (style == .sidebar ? 28 : 24)
        header = showsHeader ? ColumnHeader(places, margin: style == .plain ? 10 : 16) : nil
        scroller = ScrollView(rows)
        super.init()
        selection.resize(rowCount)
        rows.table = self
        scroller.background = { [weak self] in self?.style == .sidebar ? $0.sidebar : $0.fieldBackground }
        scroller.onScroll = { [unowned self] in header?.offset = scroller.offset.x; onScroll() }
        addSubview(scroller)
        if let header {
            header.onSort = { [unowned self] in sort($0) }
            header.onFit = { [unowned self] in fitColumn($0) }
            header.onResize = { [unowned self] in setNeedsLayout() }
            addSubview(header)
        }
    }
    /// A list with a title, and perhaps a symbol, in each row.
    public convenience init(list count: Int, style: Style = .inset, symbol: ((Int) -> Symbol?)? = nil, text: @escaping (Int) -> String) {
        self.init([TableColumn("", isFlexible: true, symbol: symbol, text: text)], rowCount: count, style: style, showsHeader: false)
    }

    /// The content of the rows changed.
    public func reload() {
        rows.removeRows()
        setNeedsLayout()
        setNeedsDisplay()
    }
    /// Something in the rows may have changed, again and again. Only what looks
    /// different is drawn anew. `selected` says where the selected rows are now,
    /// and `lead` the one among them that was chosen last; nobody is told of it.
    public func refresh(count: Int, selected: IndexSet, lead: Int? = nil) {
        let isLonger = count != rowCount, old = selection
        selection.restore(selected, lead: lead, count: count)
        if isLonger { isRefreshing = true; rowCount = count; isRefreshing = false }
        rows.refresh()
        if selection != old || isLonger { base?.accessibilityNeedsUpdate() }
        if isLonger { setNeedsLayout(); rows.setNeedsDisplay() }
    }
    /// The same after rows came `above` all others, or with a negative number
    /// after some went away there. What is in view stays where it is.
    public func refresh(count: Int, selected: IndexSet, above: Int) {
        refresh(count: count, selected: selected)
        scroller.documentChanged(height: Double(count) * rowHeight + 2 * padding, shift: Double(above) * rowHeight)
    }
    private var isRefreshing = false
    public var onScroll: () -> Void = {}
    /// Whether the first or the last row is in view.
    public var isAtStart: Bool { scroller.visibleRect.y < rowHeight }
    public var isAtEnd: Bool { let seen = scroller.visibleRect; return seen.y + seen.height > Double(rowCount) * rowHeight + 2 * padding - rowHeight / 2 }
    public func scrollToEnd() { scroller.scroll(to: Point(scroller.offset.x, .greatestFiniteMagnitude), animated: false) }
    /// What Copy does with the rows that are selected.
    public var onCopy: ((IndexSet) -> Void)?
    public func scrollToRow(_ row: Int) { scroller.scrollToVisible(Rect(scroller.offset.x, rows.y(row) - padding, 1, rowHeight + 2 * padding)) }
    /// Gives the list the keyboard.
    public func focus() { base?.focus(rows) }

    fileprivate var padding: Double { style == .plain ? 0 : 6 }

    public override func layout() {
        let top = header == nil ? 0 : 25.0
        header?.frame = Rect(0, 0, bounds.width, top)
        scroller.frame = Rect(0, top, bounds.width, max(0, bounds.height - top))
        places.fit(to: bounds.width)
        // The header and the rows are laid out right after this. Asking for it here
        // would go on for ever.
        scroller.fitsWidth = places.width <= bounds.width + 0.5
        rows.setNeedsDisplay()
    }
    fileprivate var contentWidth: Double { max(bounds.width, places.width) }
    /// Where a row begins that lies deeper, with room for the triangles.
    fileprivate func indent(_ row: Int) -> Double { outline.map { Double($0.level(row)) * 16 + 16 } ?? 0 }
    fileprivate func triangle(_ row: Int) -> Range<Double> {
        let (x, width) = place(0), start = (style == .plain ? 10 : 16) + indent(row) - 18
        return Theme.isRightToLeft ? x + width - start - 20..<x + width - start : x + start..<x + start + 20
    }
    fileprivate func place(_ column: Int) -> (x: Double, width: Double) { places.place(column) }

    fileprivate func change(_ body: (inout ListSelection) -> Void) {
        let old = selection
        body(&selection)
        guard selection != old else { return }
        rows.setNeedsDisplay()
        base?.accessibilityNeedsUpdate()
        if selection.rows != old.rows { onSelect(selection.rows) }
    }
    fileprivate func sort(_ column: Int) {
        guard columns[column].canSort else { return }
        sorting = (column, sorting?.column == column ? !sorting!.ascending : true)
        onSort(column, sorting!.ascending)
    }
    /// Shows the order the rows are in already.
    public func showSorting(_ column: Int, ascending: Bool) { sorting = (column, ascending) }

    fileprivate func fitColumn(_ column: Int) {
        let font = Font(size: 13)
        let widest = rows.visibleRows.map { TextLayout(columns[column].text($0), font: font, color: theme.text).width }.max() ?? 0
        columns[column].width = max(columns[column].minimumWidth, (widest + 20 + (columns[column].symbol == nil ? 0 : 24)).rounded(.up))
        setNeedsLayout()
    }

    // MARK: Rows

    fileprivate final class Rows: View {
        unowned var table: TableView!
        private var shown: [Int: Row] = [:]
        private var typed = (text: "", time: 0.0)
        private var dragPoint: Point?
        private var autoscroll: EventLoop.Timer?
        private var pressed: (row: Int, at: Point)?, moved: IndexSet?
        private var insertion: Int? { didSet { if insertion != oldValue { line.isHidden = insertion == nil; placeLine() } } }
        private let line = InsertionLine()

        func y(_ row: Int) -> Double { table.padding + Double(row) * table.rowHeight }
        func row(at y: Double) -> Int? {
            let i = Int(((y - table.padding) / table.rowHeight).rounded(.down))
            return i >= 0 && i < table.rowCount ? i : nil
        }
        private var visible: Rect { (superview?.superview as? ScrollView)?.visibleRect ?? bounds }
        var visibleRows: Range<Int> {
            let first = max(0, Int(((visible.y - table.padding) / table.rowHeight).rounded(.down)))
            let last = min(table.rowCount, Int(((visible.y + visible.height - table.padding) / table.rowHeight).rounded(.up)))
            return min(first, last)..<max(first, last)
        }

        override func naturalSize(forWidth width: Double?) -> Size {
            Size(width ?? table.contentWidth, 2 * table.padding + Double(table.rowCount) * table.rowHeight)
        }
        func refresh() {
            for (i, row) in shown { if i < table.rowCount { row.refresh() } else { row.removeFromSuperview(); shown[i] = nil } }
        }
        func removeRows() { for row in shown.values { row.removeFromSuperview() }; shown = [:] }
        override func layout() { update() }
        override func visibleAreaChanged() { update() }
        private func update() {
            let range = visibleRows
            for (i, row) in shown where !range.contains(i) { row.removeFromSuperview(); shown[i] = nil }
            for i in range {
                let row = shown[i] ?? { let new = Row(table, i); shown[i] = new; addSubview(new); return new }()
                row.frame = Rect(0, y(i), bounds.width, table.rowHeight)
            }
        }
        private func placeLine() {
            guard let insertion else { return }
            // Above all rows.
            line.removeFromSuperview()
            addSubview(line)
            line.frame = Rect(4, max(0, y(insertion) - 3), bounds.width - 8, 6)
        }

        // Dragging rows
        private func drag(_ from: Point) {
            guard let (hit, at) = pressed, abs(from.x - at.x) + abs(from.y - at.y) > 5, let files = table.files else { return }
            pressed = nil
            if !table.selection.rows.contains(hit) { table.change { $0.select(hit) } }
            let rows = table.selection.rows, paths = files(rows)
            guard !paths.isEmpty else { return }
            moved = rows
            let words = rows.count == 1 ? table.columns.lazy.map { $0.text(hit) }.first { !$0.isEmpty } ?? "" : tr("\(rows.count) items", one: "\(rows.count) item", count: rows.count)
            let label = TextLayout(words, font: Font(size: 12, weight: 500), color: theme.text, maxWidth: 260), size = Size(label.width + 24, 28)
            beginDrag(files: paths, size: size, grab: Point(12, 14), ended: { [weak self] _ in self?.moved = nil }) { [theme] canvas in
                canvas.fill(Rect(0, 0, size.width, size.height), radius: 8, theme.windowBackground.opacity(0.94))
                canvas.draw(label, at: Point(12, (28 - label.height) / 2))
            }
        }
        private func place(_ drop: Drop) -> Int { max(0, min(table.rowCount, Int(((drop.location.y - table.padding) / table.rowHeight).rounded()))) }
        override func dropMoved(_ drop: Drop) -> Drop.Operation {
            guard drop.hasFiles, moved != nil && drop.isOwn ? table.onMove != nil : table.onFiles != nil else { insertion = nil; return .none }
            insertion = place(drop)
            return .copy
        }
        override func dropExited() { insertion = nil }
        override func dropped(_ files: [String], _ drop: Drop) {
            let to = place(drop)
            if drop.isOwn, let moved, let onMove = table.onMove { self.moved = nil; onMove(moved, to) } else { table.onFiles?(files, to) }
        }

        override func draw(_ canvas: Canvas) {
            if table.style == .plain {
                // The stripes go on below the last row.
                for i in stride(from: Int(visible.y / table.rowHeight) | 1, through: Int((visible.y + visible.height) / table.rowHeight), by: 2) {
                    canvas.fill(snapped(Rect(0, Double(i) * table.rowHeight, bounds.width, table.rowHeight)), theme.text.opacity(0.035))
                }
            }
            if table.rowCount == 0, !table.emptyMessage.isEmpty {
                var cache = CachedText()
                cache.draw(table.emptyMessage, in: Rect(visible.x + 20, visible.y, visible.width - 40, min(visible.height, 120)), font: Font(size: 13),
                           color: theme.secondaryText, alignment: .center, on: canvas)
            }
        }

        // Mouse
        override var acceptsMouse: Bool { true }
        override var takesFocusOnClick: Bool { true }
        override func mouseDown(_ event: MouseEvent) {
            let hit = row(at: event.location.y)
            if let hit, table.heading(hit) { return }
            guard let hit else { if !event.modifiers.contains(.command) { table.change { $0.select(nil) } }; return }
            if let outline = table.outline, let isExpanded = outline.isExpanded(hit), table.triangle(hit).contains(event.location.x) { return outline.toggle(hit, !isExpanded) }
            if event.clickCount == 2, event.modifiers.isEmpty { return table.onOpen(hit) }
            pressed = (hit, event.location)
            // Several may be about to be dragged; one is chosen when the button is let go.
            if table.files != nil, event.modifiers.isEmpty, table.selection.rows.count > 1, table.selection.rows.contains(hit) { return }
            table.change {
                if event.modifiers.contains(.command) { $0.toggle(hit) } else if event.modifiers.contains(.shift) { $0.extend(to: hit) } else { $0.select(hit) }
            }
            table.scrollToRow(hit)
        }
        override func mouseDragged(_ event: MouseEvent) {
            if table.files != nil { return drag(event.location) }
            dragPoint = convertToWindow(event.location)
            extendDrag()
            let outside = event.location.y < visible.y || event.location.y > visible.y + visible.height
            if outside, autoscroll == nil {
                autoscroll = Application.shared.loop.schedule(after: 0.05, every: 0.05) { [weak self] in self?.extendDrag() }
            } else if !outside { autoscroll?.cancel(); autoscroll = nil }
        }
        private func extendDrag() {
            guard let dragPoint, table.rowCount > 0, table.selection.anchor != nil else { return }
            let at = convertFromWindow(dragPoint).y
            let hit = row(at: at) ?? (at < table.padding ? 0 : table.rowCount - 1)
            guard hit != table.selection.lead else { return }
            table.change { $0.allowsMultiple ? $0.extend(to: hit) : $0.select(hit) }
            table.scrollToRow(hit)
        }
        override func mouseUp(_ event: MouseEvent) {
            if let (hit, _) = pressed, table.files != nil, event.modifiers.isEmpty, event.clickCount == 1 { table.change { $0.select(hit) } }
            pressed = nil
            dragPoint = nil; autoscroll?.cancel(); autoscroll = nil
        }
        override func menu(for event: MouseEvent) -> Menu? {
            guard let hit = row(at: event.location.y) else { return table.rowMenu([]) }
            if !table.selection.rows.contains(hit) { table.change { $0.select(hit) } }
            return table.rowMenu(table.selection.rows)
        }

        // Keys
        override var acceptsFocus: Bool { true }
        override func focusChanged() { setNeedsDisplay() }
        override func windowActivityChanged() { setNeedsDisplay() }
        /// So that it is clear where the keyboard went.
        override func focusedByKeyboard() { if table.selection.lead == nil, table.rowCount > 0 { table.change { $0.select(visibleRows.first) } } }
        override func keyDown(_ event: KeyEvent) -> Bool {
            let shift = event.modifiers.contains(.shift), others = event.modifiers.subtracting(.shift)
            let page = max(1, Int(visible.height / table.rowHeight) - 1)
            /// Headings are passed over; at the end, the way back is taken.
            func skip(_ way: Int) {
                guard let lead = table.selection.lead, table.heading(lead) else { return }
                var to = lead + way
                while to >= 0, to < table.rowCount, table.heading(to) { to += way }
                if !(0..<table.rowCount).contains(to) { to = lead - way; while to >= 0, to < table.rowCount, table.heading(to) { to -= way } }
                if (0..<table.rowCount).contains(to) { table.change { $0.move(by: to - lead, extending: shift) } }
            }
            func move(_ by: Int) -> Bool {
                table.change { $0.move(by: by, extending: shift) }
                skip(by < 0 ? -1 : 1)
                if let lead = table.selection.lead { table.scrollToRow(lead) }
                return true
            }
            func jump(_ toEnd: Bool) -> Bool {
                table.change { $0.jump(toEnd: toEnd, extending: shift) }
                skip(toEnd ? -1 : 1)
                if let lead = table.selection.lead { table.scrollToRow(lead) }
                return true
            }
            switch (event.key, others) {
            case (.down, []): return move(1)
            case (.up, []): return move(-1)
            case (.down, .option), (.down, .command), (.end, []): return jump(true)
            case (.up, .option), (.up, .command), (.home, []): return jump(false)
            case (.pageDown, []): return move(page)
            case (.pageUp, []): return move(-page)
            case (.character("a"), .command): table.change { $0.selectAll() }; return table.allowsMultipleSelection
            case (.returnKey, []):
                guard !event.isRepeat, let lead = table.selection.lead else { return false }
                table.onOpen(lead)
                return true
            case (.left, []), (.right, []):
                guard let outline = table.outline, let lead = table.selection.lead else { return false }
                let opens = (event.key == .right) != Theme.isRightToLeft
                if let isExpanded = outline.isExpanded(lead), isExpanded != opens { outline.toggle(lead, opens) }
                // Once more goes to the one that it belongs to, or to the first in it.
                else if opens, outline.isExpanded(lead) == true { return move(1) }
                else if !opens, let parent = (0..<lead).last(where: { outline.level($0) < outline.level(lead) }) { return move(parent - lead) }
                return true
            case (.escape, _), (.tab, _): return false
            default:
                guard others.isEmpty, !event.characters.isEmpty, event.key != .space || !typed.text.isEmpty else { return false }
                return type(event.characters)
            }
        }
        override func canPerform(_ command: EditCommand) -> Bool {
            command == .selectAll && table.allowsMultipleSelection && table.rowCount > 0 || command == .copy && table.onCopy != nil && !table.selectedRows.isEmpty
        }
        override func perform(_ command: EditCommand) {
            guard canPerform(command) else { return }
            if command == .copy { table.onCopy?(table.selectedRows) } else { table.change { $0.selectAll() } }
        }

        /// Typing the start of a name goes to it.
        private func type(_ characters: String) -> Bool {
            let now = EventLoop.now
            typed = (now - typed.time < 1 ? typed.text + characters : characters, now)
            let column = table.columns.first { !$0.text(0).isEmpty } ?? table.columns[0]
            let match = (0..<min(table.rowCount, 100_000)).first {
                !table.heading($0) && column.text($0).range(of: typed.text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
            }
            if let match { table.change { $0.select(match) }; table.scrollToRow(match) }
            return true
        }

        // Accessibility
        override var accessibility: Accessibility? {
            var element = Accessibility(.list, label: table.accessibilityLabel)
            element.allowsMultipleSelection = table.allowsMultipleSelection
            if table.rowCount == 0, !table.emptyMessage.isEmpty { element.description = table.emptyMessage }
            return element
        }
        override var accessibilityFocus: UInt64 { table.selection.lead.flatMap { shown[$0] }?.accessibilityID ?? accessibilityID }
    }

    fileprivate final class Row: View {
        private unowned let table: TableView
        private let index: Int
        private var caches: [CachedText]
        private var views: [Int: View] = [:]

        init(_ table: TableView, _ index: Int) {
            self.table = table; self.index = index
            caches = table.columns.map { _ in CachedText() }
            super.init()
            for (i, column) in table.columns.enumerated() {
                if let view = column.view?(index) { views[i] = view; addSubview(view) }
            }
        }
        /// What is drawn now, to see whether it changes.
        private struct Look: Equatable { var texts: [String], isSelected: Bool, level: Int?, isExpanded: Bool?, pictures: [ObjectIdentifier?] }
        private var look: Look?
        private func pixels(_ size: Double) -> Int { Int((size * (base?.scale ?? 1)).rounded()) }
        private func now() -> Look {
            Look(texts: table.columns.map { $0.view == nil ? $0.text(index) : "" }, isSelected: table.selection.rows.contains(index), level: table.outline?.level(index), isExpanded: table.outline?.isExpanded(index),
                 pictures: table.columns.map { $0.picture?(index, pixels($0.pictureSize)).map(ObjectIdentifier.init) })
        }
        func refresh() { if now() != look { setNeedsDisplay() } }
        override func layout() {
            for (i, view) in views {
                let (x, width) = table.place(i), natural = view.naturalSize(forWidth: width - 16)
                let height = min(natural.height, bounds.height), across = min(natural.width, width - 16)
                view.frame = Rect(Theme.isRightToLeft ? x + width - 8 - across : x + 8, ((bounds.height - height) / 2).rounded(), across, height)
            }
        }
        override func draw(_ canvas: Canvas) {
            if table.heading(index) {
                look = now()
                let margin = table.style != .plain ? 16.0 : 10
                caches[0].draw(table.columns[0].text(index), in: Rect(margin, bounds.height - 22, bounds.width - 2 * margin, 18), font: Font(size: 12, weight: 700), color: theme.secondaryText, on: canvas)
                canvas.fill(snapped(Rect(margin, bounds.height - 2, bounds.width - 2 * margin, 1)), theme.separator)
                return
            }
            let isSelected = table.selection.rows.contains(index), hasKeyboard = table.rows.isFocused && base?.isKey == true
            let isRounded = table.style != .plain
            look = now()
            if isSelected {
                let fill = hasKeyboard ? theme.accent : theme.inactiveSelection
                if !isRounded { canvas.fill(snapped(bounds), fill) } else {
                    // Rows next to each other join into one shape.
                    let above = table.selection.rows.contains(index - 1), below = table.selection.rows.contains(index + 1)
                    let r = bounds.insetBy(8, 0)
                    canvas.clipped(to: snapped(r)) {
                        canvas.fill(Rect(r.x, above ? -10 : 0, r.width, r.height + (above ? 10 : 0) + (below ? 10 : 0)), radius: 6, fill)
                    }
                }
            }
            let color = isSelected && hasKeyboard ? theme.onAccent : theme.text
            let margin = isRounded ? 16.0 : 10, rtl = Theme.isRightToLeft
            for (i, column) in table.columns.enumerated() where column.view == nil {
                let (x, width) = table.place(i)
                let before = i == 0 ? margin : 10, after = i == table.columns.count - 1 ? margin : 6
                var r = Rect(x + (rtl ? after : before), 0, width - before - after, bounds.height)
                if i == 0, table.outline != nil {
                    let indent = table.indent(index)
                    r = Rect(rtl ? r.x : r.x + indent, 0, max(0, r.width - indent), r.height)
                    if let isExpanded = table.outline?.isExpanded(index) {
                        let t = table.triangle(index)
                        canvas.draw(isExpanded ? .chevronDown : rtl ? .chevronLeft : .chevronRight, in: Rect(t.lowerBound, 0, 20, r.height), size: 12, weight: 1.7, color.opacity(0.7))
                    }
                }
                if let picture = column.picture {
                    let size = column.pictureSize
                    if let image = picture(index, pixels(size)) { canvas.draw(image, in: Rect(rtl ? r.x + r.width - size : r.x, (r.height - size) / 2, size, size)) }
                    r = Rect(rtl ? r.x : r.x + size + 6, 0, max(0, r.width - size - 6), r.height)
                }
                if let mark = column.mark {
                    if let tint = mark(index, theme) { canvas.fill(Rect(rtl ? r.x + r.width - 8 : r.x, (r.height - 8) / 2, 8, 8), radius: 4, isSelected && hasKeyboard ? color : tint) }
                    r = Rect(rtl ? r.x : r.x + 14, 0, max(0, r.width - 14), r.height)
                }
                if let symbol = column.symbol {
                    if let symbol = symbol(index) {
                        let tint = isSelected && hasKeyboard ? color : table.style == .sidebar && base?.isActive == true ? theme.accent : theme.secondaryText
                        canvas.draw(symbol, in: Rect(rtl ? r.x + r.width - 18 : r.x, 0, 18, r.height), size: 18, tint)
                    }
                    r = Rect(rtl ? r.x : r.x + 24, 0, r.width - 24, r.height)
                }
                caches[i].draw(column.text(index), in: r, font: Font(size: 13), color: column.isMain || i == 0 && !table.columns.contains(where: \.isMain) ? color : color.opacity(isSelected && hasKeyboard ? 1 : 0.72),
                               alignment: column.alignment, on: canvas)
            }
        }
        override var accessibility: Accessibility? {
            if table.heading(index) { return Accessibility(.heading, label: table.columns[0].text(index)) }
            let cells = table.columns.map { column -> String in
                let text = column.text(index)
                return column.title.isEmpty || column === table.columns[0] || text.isEmpty ? text : "\(column.title): \(text)"
            }
            var element = Accessibility(.listItem, label: cells.filter { !$0.isEmpty }.joined(separator: ", "))
            element.isSelected = table.selection.rows.contains(index)
            element.position = .init(index, table.rowCount)
            element.actions = [.press]
            element.isExpanded = table.outline?.isExpanded(index)
            return element
        }
        override func accessibilityPress() { table.change { $0.select(index) }; table.scrollToRow(index) }
    }

    // MARK: Titles
}

/// Where rows are put that are dragged.
private final class InsertionLine: View {
    override var accessibility: Accessibility? { nil }
    override func draw(_ canvas: Canvas) {
        canvas.fill(Rect(6, 2, bounds.width - 6, 2), radius: 1, theme.accent)
        canvas.stroke(Rect(1, 1, 4, 4), radius: 2, width: 1.5, theme.accent)
    }
}
