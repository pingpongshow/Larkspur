import Foundation

public final class TableColumn {
    public let title: String
    public var width: Double
    public var minimumWidth: Double
    public var alignment: TextAlignment
    /// Takes the room that the others leave.
    public var isFlexible: Bool
    public var canSort: Bool
    let text: (Int) -> String
    let symbol: ((Int) -> Symbol?)?
    let view: ((Int) -> View)?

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
    public var rowCount: Int { didSet { selection.resize(rowCount); reload() } }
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
    public var rowMenu: (IndexSet) -> Menu? = { _ in nil }
    public private(set) var sorting: (column: Int, ascending: Bool)?
    /// Shown while there are no rows.
    public var emptyMessage = "" { didSet { rows.setNeedsDisplay() } }

    fileprivate var selection = ListSelection()
    fileprivate let header: Header?
    fileprivate let rows = Rows()
    private let scroller: ScrollView
    /// Widths as shown, with the flexible column stretched.
    fileprivate private(set) var widths: [Double] = []

    public init(_ columns: [TableColumn], rowCount: Int = 0, style: Style = .plain, rowHeight: Double? = nil, showsHeader: Bool = true) {
        precondition(!columns.isEmpty)
        self.columns = columns; self.style = style; self.rowCount = rowCount
        self.rowHeight = rowHeight ?? (style == .sidebar ? 28 : 24)
        header = showsHeader ? Header() : nil
        scroller = ScrollView(rows)
        super.init()
        selection.resize(rowCount)
        rows.table = self
        scroller.background = { [weak self] in self?.style == .sidebar ? $0.sidebar : $0.fieldBackground }
        scroller.onScroll = { [unowned self] in header?.setNeedsLayout(); header?.setNeedsDisplay() }
        addSubview(scroller)
        if let header { header.table = self; addSubview(header) }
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
    public func scrollToRow(_ row: Int) { scroller.scrollToVisible(Rect(scroller.offset.x, rows.y(row) - padding, 1, rowHeight + 2 * padding)) }
    /// Gives the list the keyboard.
    public func focus() { window?.focus(rows) }

    fileprivate var padding: Double { style == .plain ? 0 : 6 }
    fileprivate var offsetX: Double { scroller.offset.x }

    public override func layout() {
        let top = header == nil ? 0 : 25.0
        header?.frame = Rect(0, 0, bounds.width, top)
        scroller.frame = Rect(0, top, bounds.width, max(0, bounds.height - top))
        let fixed = columns.reduce(0) { $0 + ($1.isFlexible ? $1.minimumWidth : $1.width) }
        let room = max(0, bounds.width - fixed) / Double(max(1, columns.filter(\.isFlexible).count))
        widths = columns.map { $0.isFlexible ? $0.minimumWidth + room : $0.width }
        scroller.fitsWidth = widths.reduce(0, +) <= bounds.width + 0.5
        rows.setNeedsDisplay()
    }
    fileprivate var contentWidth: Double { max(bounds.width, widths.reduce(0, +)) }
    /// Where a column lies in a row.
    fileprivate func place(_ column: Int) -> (x: Double, width: Double) {
        let before = widths.prefix(column).reduce(0, +), width = widths.indices.contains(column) ? widths[column] : 0
        return (Theme.isRightToLeft ? contentWidth - before - width : before, width)
    }

    fileprivate func change(_ body: (inout ListSelection) -> Void) {
        let old = selection
        body(&selection)
        guard selection != old else { return }
        rows.setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
        if selection.rows != old.rows { onSelect(selection.rows) }
    }
    fileprivate func sort(_ column: Int) {
        guard columns[column].canSort else { return }
        sorting = (column, sorting?.column == column ? !sorting!.ascending : true)
        header?.setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
        onSort(column, sorting!.ascending)
    }
    /// Shows the order the rows are in already.
    public func showSorting(_ column: Int, ascending: Bool) { sorting = (column, ascending); header?.setNeedsDisplay() }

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
            guard let hit else { if !event.modifiers.contains(.command) { table.change { $0.select(nil) } }; return }
            if event.clickCount == 2, event.modifiers.isEmpty { return table.onOpen(hit) }
            table.change {
                if event.modifiers.contains(.command) { $0.toggle(hit) } else if event.modifiers.contains(.shift) { $0.extend(to: hit) } else { $0.select(hit) }
            }
            table.scrollToRow(hit)
        }
        override func mouseDragged(_ event: MouseEvent) {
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
        override func mouseUp(_ event: MouseEvent) { dragPoint = nil; autoscroll?.cancel(); autoscroll = nil }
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
            func move(_ by: Int) -> Bool {
                table.change { $0.move(by: by, extending: shift) }
                if let lead = table.selection.lead { table.scrollToRow(lead) }
                return true
            }
            switch (event.key, others) {
            case (.down, []): return move(1)
            case (.up, []): return move(-1)
            case (.down, .option), (.down, .command), (.end, []): return move(table.rowCount)
            case (.up, .option), (.up, .command), (.home, []): return move(-table.rowCount)
            case (.pageDown, []): return move(page)
            case (.pageUp, []): return move(-page)
            case (.character("a"), .command): table.change { $0.selectAll() }; return table.allowsMultipleSelection
            case (.returnKey, []):
                guard !event.isRepeat, let lead = table.selection.lead else { return false }
                table.onOpen(lead)
                return true
            case (.escape, _), (.tab, _): return false
            default:
                guard others.isEmpty, !event.characters.isEmpty, event.key != .space || !typed.text.isEmpty else { return false }
                return type(event.characters)
            }
        }
        override func canPerform(_ command: EditCommand) -> Bool {
            command == .selectAll && table.allowsMultipleSelection && table.rowCount > 0
        }
        override func perform(_ command: EditCommand) { if canPerform(command) { table.change { $0.selectAll() } } }

        /// Typing the start of a name goes to it.
        private func type(_ characters: String) -> Bool {
            let now = EventLoop.now
            typed = (now - typed.time < 1 ? typed.text + characters : characters, now)
            let column = table.columns.first { !$0.text(0).isEmpty } ?? table.columns[0]
            let match = (0..<min(table.rowCount, 100_000)).first {
                column.text($0).range(of: typed.text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
            }
            if let match { table.change { $0.select(match) }; table.scrollToRow(match) }
            return true
        }

        // Accessibility
        override var accessibility: Accessibility? {
            var element = Accessibility(.list, label: table.accessibilityLabel)
            element.allowsMultipleSelection = table.allowsMultipleSelection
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
        override func layout() {
            for (i, view) in views {
                let (x, width) = table.place(i), natural = view.naturalSize(forWidth: width - 16)
                let height = min(natural.height, bounds.height), across = min(natural.width, width - 16)
                view.frame = Rect(Theme.isRightToLeft ? x + width - 8 - across : x + 8, ((bounds.height - height) / 2).rounded(), across, height)
            }
        }
        override func draw(_ canvas: Canvas) {
            let isSelected = table.selection.rows.contains(index), hasKeyboard = table.rows.isFocused && window?.isKey == true
            let isRounded = table.style != .plain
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
                if let symbol = column.symbol {
                    if let symbol = symbol(index) {
                        let tint = isSelected && hasKeyboard ? color : table.style == .sidebar && window?.isActive == true ? theme.accent : theme.secondaryText
                        canvas.draw(symbol, in: Rect(rtl ? r.x + r.width - 18 : r.x, 0, 18, r.height), size: 18, tint)
                    }
                    r = Rect(rtl ? r.x : r.x + 24, 0, r.width - 24, r.height)
                }
                caches[i].draw(column.text(index), in: r, font: Font(size: 13), color: i == 0 ? color : color.opacity(isSelected && hasKeyboard ? 1 : 0.72),
                               alignment: column.alignment, on: canvas)
            }
        }
        override var accessibility: Accessibility? {
            let cells = table.columns.map { column -> String in
                let text = column.text(index)
                return column.title.isEmpty || column === table.columns[0] || text.isEmpty ? text : "\(column.title): \(text)"
            }
            var element = Accessibility(.listItem, label: cells.filter { !$0.isEmpty }.joined(separator: ", "))
            element.isSelected = table.selection.rows.contains(index)
            element.position = .init(index, table.rowCount)
            element.actions = [.press]
            return element
        }
        override func accessibilityPress() { table.change { $0.select(index) }; table.scrollToRow(index) }
    }

    // MARK: Titles

    fileprivate final class Header: View {
        unowned var table: TableView!
        private var cells: [HeaderCell] = []
        private var resizing: (column: Int, start: Double, width: Double)?
        override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); clipsToBounds = true }

        override func layout() {
            if cells.isEmpty {
                cells = table.columns.indices.map { HeaderCell(table, $0) }
                for cell in cells { addSubview(cell) }
            }
            for (i, cell) in cells.enumerated() {
                let (x, width) = table.place(i)
                cell.frame = Rect(x - table.offsetX, 0, width, bounds.height - 1)
            }
        }
        /// The column whose end is at a point.
        private func edge(at p: Point) -> Int? {
            cells.indices.first { i in
                let f = cells[i].frame
                return !table.columns[i].isFlexible && abs(p.x - (Theme.isRightToLeft ? f.x : f.x + f.width)) < 5
            }
        }
        override func hitTest(_ p: Point) -> View? { frame.contains(p) ? self : nil }
        override var acceptsMouse: Bool { true }
        private var isOverEdge = false
        override var cursor: CursorShape { isOverEdge ? .resizeHorizontal : .arrow }
        override func mouseMoved(_ event: MouseEvent) { isOverEdge = edge(at: event.location) != nil }
        private var pressed: Int? { didSet { for (i, cell) in cells.enumerated() { cell.isPressed = i == pressed } } }
        override func mouseDown(_ event: MouseEvent) {
            if let column = edge(at: event.location) {
                if event.clickCount == 2 { return table.fitColumn(column) }
                resizing = (column, event.location.x, table.columns[column].width)
            } else {
                pressed = cells.firstIndex { $0.frame.contains(event.location) }.flatMap { table.columns[$0].canSort ? $0 : nil }
            }
        }
        override func mouseDragged(_ event: MouseEvent) {
            guard let (column, start, width) = resizing else { return }
            let moved = (event.location.x - start) * (Theme.isRightToLeft ? -1 : 1)
            table.columns[column].width = max(table.columns[column].minimumWidth, (width + moved).rounded())
            table.setNeedsLayout()
            setNeedsDisplay()
        }
        override func mouseUp(_ event: MouseEvent) {
            if let pressed, cells[pressed].frame.contains(event.location) { table.sort(pressed) }
            (resizing, pressed) = (nil, nil)
        }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, theme.windowBackground)
            canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
        }
    }

    fileprivate final class HeaderCell: View {
        private unowned let table: TableView
        private let index: Int
        private var cache = CachedText()
        var isPressed = false { didSet { if isPressed != oldValue { setNeedsDisplay() } } }
        init(_ table: TableView, _ index: Int) { self.table = table; self.index = index; super.init() }
        private var order: Bool? { table.sorting.flatMap { $0.column == index ? $0.ascending : nil } }
        override func draw(_ canvas: Canvas) {
            if isPressed { canvas.fill(bounds, theme.text.opacity(0.07)) }
            let rtl = Theme.isRightToLeft, column = table.columns[index]
            let before = index == 0 && table.style != .plain ? 16.0 : 10, arrow = order == nil ? 0 : 14.0
            let width = bounds.width - before - 6 - arrow
            cache.draw(column.title, in: Rect(rtl ? 6 + arrow : before, 0, width, bounds.height), font: Font(size: 11, weight: order == nil ? 500 : 700),
                       color: theme.text.opacity(0.8), alignment: column.alignment, on: canvas)
            if let order {
                canvas.draw(order ? .chevronUp : .chevronDown, in: Rect(rtl ? 4 : bounds.width - 18, 0, 12, bounds.height), size: 11, weight: 1.5, theme.secondaryText)
            }
            if index < table.columns.count - 1 || !column.isFlexible {
                canvas.fill(Rect(rtl ? 0 : bounds.width - 1, 5, 1, bounds.height - 10), theme.separator)
            }
        }
        override var accessibility: Accessibility? {
            var element = Accessibility(.columnHeader, label: table.columns[index].title)
            if table.columns[index].canSort { element.actions = [.press] }
            element.sort = order.map { $0 ? .ascending : .descending }
            return element
        }
        override func accessibilityPress() { table.sort(index) }
    }
}
