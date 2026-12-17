import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The sections of a list side by side, each a column of its own that scrolls, as boards are.
final class ColumnsView: View {
    unowned let controller: RemindersWindow
    private let strip = Strip(), scroller: ScrollView
    private var columns: [String: Column] = [:]
    private let adder = AddColumn()
    /// The column last written or clicked in.
    private(set) weak var active: TaskTable?
    static let width = 272.0

    init(_ controller: RemindersWindow) {
        self.controller = controller
        scroller = ScrollView(strip)
        super.init()
        scroller.fitsWidth = false
        scroller.background = { $0.fieldBackground }
        addSubview(scroller)
        adder.action = { [unowned controller] in controller.newSection() }
    }
    var isWriting: Bool { columns.values.contains { $0.table.isWriting } }
    func leave() { columns.values.forEach { $0.table.leave() } }

    func show(_ groups: [Group], animated: Bool) {
        var old = columns, out: [Column] = []
        columns = [:]
        for g in groups {
            let column = old.removeValue(forKey: g.id) ?? Column(controller, self)
            column.show(g, title: g.title ?? tr("Others", context: "section"), canRename: g.isSection, animated: animated)
            columns[g.id] = column
            out.append(column)
        }
        if let active, !columns.values.contains(where: { $0.table === active }) { self.active = nil }
        strip.show(out + [adder])
        setNeedsLayout()
    }
    func became(_ table: TaskTable) { active = table }
    /// The table of the column below a point of the window.
    func table(at p: Point) -> TaskTable? {
        guard !isHidden else { return nil }
        return columns.values.first { $0.bounds.contains($0.convertFromWindow(p)) }?.table
    }
    func table(ofSection id: String) -> TaskTable? { columns["section:" + id]?.table }
    /// Shows where something dragged would go.
    func mark(at p: Point?, from table: TaskTable) {
        for column in columns.values { column.isMarked = p.map { column.table !== table && column.bounds.contains(column.convertFromWindow($0)) } ?? false }
    }
    override func layout() {
        scroller.frame = bounds
        strip.height = bounds.height
        let size = strip.naturalSize()
        strip.frame = Rect(0, 0, size.width, size.height)
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Columns")) }
}

private final class Strip: View {
    var height = 300.0
    private var items: [View] = []
    func show(_ new: [View]) {
        for view in items where !new.contains(where: { $0 === view }) { view.removeFromSuperview() }
        for view in new where view.superview !== self { addSubview(view) }
        items = new
        setNeedsLayout()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(16 + Double(items.count) * (ColumnsView.width + 12) + 4, height) }
    override func layout() {
        for (i, view) in items.enumerated() {
            let x = 16 + Double(i) * (ColumnsView.width + 12)
            view.frame = Rect(Theme.isRightToLeft ? bounds.width - x - ColumnsView.width : x, 10, ColumnsView.width, max(80, bounds.height - 22))
        }
    }
}

/// One section: its name and how many, and its reminders below.
private final class Column: View {
    let table: TaskTable
    private let head = ColumnHead(), scroller: ScrollView
    private unowned let columns: ColumnsView
    var isMarked = false { didSet { if isMarked != oldValue { setNeedsDisplay() } } }
    init(_ controller: RemindersWindow, _ columns: ColumnsView) {
        table = TaskTable(controller)
        self.columns = columns
        scroller = ScrollView(table)
        super.init()
        table.onFocus = { [unowned self] in self.columns.became(table) }
        addSubview(head)
        addSubview(scroller)
    }
    func show(_ g: Group, title: String, canRename: Bool, animated: Bool) {
        head.show(title, count: g.tasks.filter { !$0.isDone }.count)
        head.menu = canRename ? { [unowned self] in table.controller.menu(ofSection: g.section!) } : nil
        let id = g.id
        head.onAdd = { [unowned self] in columns.became(table); table.begin(in: id) }
        table.emptyWords = ""
        table.show([Group(id: g.id, title: nil, tasks: g.tasks, book: g.book, day: g.day, depth: g.depth, hour: g.hour, section: g.section, isSection: g.isSection)], animated: animated)
    }
    override func layout() {
        head.frame = Rect(0, 0, bounds.width, 40)
        scroller.frame = Rect(0, 40, bounds.width, max(0, bounds.height - 40))
        table.least = max(60, scroller.frame.height)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 12, theme.text.opacity(Theme.appearance == .dark ? 0.06 : 0.035))
        if isMarked { canvas.stroke(bounds.insetBy(1), radius: 11, width: 2, theme.accent) }
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: head.title) }
}
private final class ColumnHead: View {
    private(set) var title = ""
    private var count = 0, text = CachedText(), number = CachedText()
    var menu: (() -> Menu?)?
    var onAdd: () -> Void = {}
    private let add: ToolbarButton
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        add = ToolbarButton(.plus, tr("New Reminder")) {}
        super.init(frame: frame)
        add.action = { [unowned self] in onAdd() }
        addSubview(add)
    }
    func show(_ title: String, count: Int) {
        if (title, count) != (self.title, self.count) { (self.title, self.count) = (title, count); setNeedsDisplay(); accessibilityChanged() }
        add.accessibilityLabel = tr("New Reminder in \(title)")
    }
    override func layout() { add.frame = Rect(Theme.isRightToLeft ? 6 : bounds.width - 36, 6, 30, 28) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width
        let n = DateWords.number(count), nw = TextLayout(n, font: Font(size: 13), color: theme.secondaryText).width.rounded(.up) + 2
        text.draw(title, in: Rect(rtl ? 44 + nw : 14, 10, w - 62 - nw, 20), font: Font(size: 14, weight: 700), color: theme.text, on: canvas)
        let tw = min(w - 62 - nw, TextLayout(title, font: Font(size: 14, weight: 700), color: theme.text).width.rounded(.up))
        number.draw(n, in: Rect(rtl ? w - 14 - tw - 8 - nw : 14 + tw + 8, 11, nw, 18), font: Font(size: 13), color: theme.secondaryText, on: canvas)
    }
    override var acceptsMouse: Bool { true }
    override func menu(for event: MouseEvent) -> Menu? { menu?() }
    override var accessibility: Accessibility? { var out = Accessibility(.heading, label: title); out.description = tr("\(count) reminders", one: "\(count) reminder", count: count); return out }
}
/// Makes another section, as the last column.
private final class AddColumn: View {
    var action: () -> Void = {}
    private let button: Button
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        button = Button(tr("Add Section"), symbol: .plus) {}
        super.init(frame: frame)
        button.action = { [unowned self] in action() }
        addSubview(button)
    }
    override func layout() {
        let size = button.naturalSize()
        button.frame = Rect(((bounds.width - size.width) / 2).rounded(), 8, size.width, size.height)
    }
}
