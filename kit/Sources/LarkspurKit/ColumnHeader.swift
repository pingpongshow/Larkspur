import Foundation

/// How wide columns are, and where each of them lies.
public final class ColumnLayout {
    public let columns: [TableColumn]
    /// As shown, with the flexible columns stretched.
    public private(set) var widths: [Double] = []
    private var room = 0.0

    public init(_ columns: [TableColumn]) { self.columns = columns }

    /// Of all columns together, which can be more than fits.
    public var width: Double { widths.reduce(0, +) }
    public func fit(to room: Double) {
        self.room = room
        let fixed = columns.reduce(0) { $0 + ($1.isFlexible ? $1.minimumWidth : $1.width) }
        let free = max(0, room - fixed) / Double(max(1, columns.filter(\.isFlexible).count))
        widths = columns.map { $0.isFlexible ? $0.minimumWidth + free : $0.width }
    }
    public func place(_ column: Int) -> (x: Double, width: Double) {
        let before = widths.prefix(column).reduce(0, +), width = widths.indices.contains(column) ? widths[column] : 0
        return (Theme.isRightToLeft ? max(room, self.width) - before - width : before, width)
    }
}

/// The titles of columns. A click sorts by one; its edge makes it wider.
public final class ColumnHeader: View {
    /// Columns are made wider or moved by a finger.
    public override func takesTouchDrag(at point: Point) -> Bool { true }

    public static let height = 25.0
    public let places: ColumnLayout
    public var sorting: (column: Int, ascending: Bool)? { didSet { setNeedsDisplay(); window?.accessibilityNeedsUpdate() } }
    /// How far the rows are scrolled to the side.
    public var offset = 0.0 { didSet { if offset != oldValue { setNeedsLayout(); setNeedsDisplay() } } }
    public var onSort: (Int) -> Void = { _ in }
    /// The edge was double-clicked.
    public var onFit: (Int) -> Void = { _ in }
    /// A column has a new width.
    public var onResize: () -> Void = {}
    public var menu: () -> Menu? = { nil }
    private let margin: Double
    private var cells: [Cell] = []
    private var resizing: (column: Int, start: Double, width: Double)?
    private var columns: [TableColumn] { places.columns }

    /// `margin` is where the first title begins.
    public init(_ places: ColumnLayout, margin: Double = 10) {
        (self.places, self.margin) = (places, margin)
        super.init()
        clipsToBounds = true
        cells = places.columns.indices.map { Cell(self, $0) }
        for cell in cells { addSubview(cell) }
    }

    public override func layout() {
        for (i, cell) in cells.enumerated() {
            let (x, width) = places.place(i)
            cell.frame = Rect(x - offset, 0, width, bounds.height - 1)
        }
    }
    /// The column whose end is at a point.
    private func edge(at p: Point) -> Int? {
        cells.indices.first { i in
            let f = cells[i].frame
            return !columns[i].isFlexible && abs(p.x - (Theme.isRightToLeft ? f.x : f.x + f.width)) < 5
        }
    }
    override func hitTest(_ p: Point) -> View? { frame.contains(p) ? self : nil }
    public override var acceptsMouse: Bool { true }
    private var isOverEdge = false
    public override var cursor: CursorShape { isOverEdge ? .resizeHorizontal : .arrow }
    public override func mouseMoved(_ event: MouseEvent) { isOverEdge = edge(at: event.location) != nil }
    public override func menu(for event: MouseEvent) -> Menu? { menu() }
    private var pressed: Int? { didSet { for (i, cell) in cells.enumerated() { cell.isPressed = i == pressed } } }
    public override func mouseDown(_ event: MouseEvent) {
        if let column = edge(at: event.location) {
            if event.clickCount == 2 { return onFit(column) }
            resizing = (column, event.location.x, columns[column].width)
        } else {
            pressed = cells.firstIndex { $0.frame.contains(event.location) }.flatMap { columns[$0].canSort ? $0 : nil }
        }
    }
    public override func mouseDragged(_ event: MouseEvent) {
        guard let (column, start, width) = resizing else { return }
        let moved = (event.location.x - start) * (Theme.isRightToLeft ? -1 : 1)
        columns[column].width = max(columns[column].minimumWidth, (width + moved).rounded())
        onResize()
        setNeedsDisplay()
    }
    public override func mouseUp(_ event: MouseEvent) {
        if let pressed, cells[pressed].frame.contains(event.location) { onSort(pressed) }
        (resizing, pressed) = (nil, nil)
    }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }

    private final class Cell: View {
        private unowned let header: ColumnHeader
        private let index: Int
        private var cache = CachedText()
        var isPressed = false { didSet { if isPressed != oldValue { setNeedsDisplay() } } }
        init(_ header: ColumnHeader, _ index: Int) { self.header = header; self.index = index; super.init() }
        private var column: TableColumn { header.columns[index] }
        private var order: Bool? { header.sorting.flatMap { $0.column == index ? $0.ascending : nil } }
        override func draw(_ canvas: Canvas) {
            if isPressed { canvas.fill(bounds, theme.text.opacity(0.07)) }
            let rtl = Theme.isRightToLeft, before = index == 0 ? header.margin : 10, arrow = order == nil ? 0 : 14.0
            let width = bounds.width - before - 6 - arrow
            cache.draw(column.title, in: Rect(rtl ? 6 + arrow : before, 0, width, bounds.height), font: Font(size: 11, weight: order == nil ? 500 : 700),
                       color: theme.text.opacity(0.8), alignment: column.alignment, on: canvas)
            if let order {
                canvas.draw(order ? .chevronUp : .chevronDown, in: Rect(rtl ? 4 : bounds.width - 18, 0, 12, bounds.height), size: 11, weight: 1.5, theme.secondaryText)
            }
            if index < header.columns.count - 1 || !column.isFlexible {
                canvas.fill(Rect(rtl ? 0 : bounds.width - 1, 5, 1, bounds.height - 10), theme.separator)
            }
        }
        override var accessibility: Accessibility? {
            var element = Accessibility(.columnHeader, label: column.title)
            if column.canSort { element.actions = [.press] }
            element.sort = order.map { $0 ? .ascending : .descending }
            return element
        }
        override func accessibilityPress() { header.onSort(index) }
    }
}
