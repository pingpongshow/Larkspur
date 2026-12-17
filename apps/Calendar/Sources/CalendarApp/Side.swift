import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The calendars, to show or to hide, and a small month below them.
final class CalendarSide: View {
    weak var controller: CalendarWindow? { didSet { refresh() } }
    let grid: MonthGrid
    private let stack = Stack(.vertical, spacing: 1, insets: Insets(top: 4, left: 10, bottom: 12, right: 10), alignment: .fill), scroller: ScrollView
    private var rows: [String: CalendarRow] = [:]
    init(_ day: Int) {
        grid = MonthGrid(Days.date(day), selected: Days.date(day))
        scroller = ScrollView(stack)
        super.init()
        addSubview(scroller)
        addSubview(grid)
        grid.onPick = { [unowned self] in controller?.go(to: Days.index($0)) }
        grid.onOpen = { [unowned self] in controller?.showDay(Days.index($0)) }
        accessibilityLabel = tr("Calendars")
    }
    func refresh() {
        let settings = CalendarSettings.now, accounts = AccountSettings.store.settings
        stack.subviews.forEach { $0.removeFromSuperview() }
        var old = rows
        rows = [:]
        func group(_ title: String, _ books: [(id: String, name: String)], problem: String? = nil) {
            guard !books.isEmpty else { return }
            stack.addSubview(GroupTitle(title, problem: problem))
            for (id, name) in books {
                let row = old.removeValue(forKey: id) ?? CalendarRow(id, self)
                row.show(name, isOn: !settings.hidden.contains(id))
                rows[id] = row
                stack.addSubview(row)
            }
        }
        let all = Books.shared.books(.events).map(\.info).sorted { ($0.order, $0.name) < ($1.order, $1.name) }
        func names(_ books: [BookInfo]) -> [(id: String, name: String)] { books.map { ($0.id, $0.name) } }
        group(tr("On This Computer"), names(all.filter { $0.account == nil && $0.subscription == nil }))
        for account in accounts.accounts { group(account.name, names(all.filter { $0.account == account.id }), problem: accounts.problems[account.id]) }
        group(tr("Other"), names(all.filter { $0.subscription != nil }) + (settings.showsBirthdays && Books.shared.books(.people).contains { $0.items.values.contains { $0.person?.birthday != nil } } ? [(Agenda.birthdays, tr("Birthdays"))] : [])
              + (Books.shared.books(.tasks).isEmpty ? [] : [(Agenda.reminders, tr("Scheduled Reminders"))]))
        let month = Days.index(grid.month)
        var busy = Set<Int>()
        for event in Agenda.shared.events((month - 7)...(month + 42)) { for day in event.days where event.days.count < 100 { busy.insert(day) } }
        grid.fullness = { busy.contains(Days.index($0)) ? 1 : 0 }
        grid.onMonth = { [unowned self] _ in Application.shared.loop.schedule(after: 0) { [weak self] in self?.refresh() } }
        setNeedsLayout()
        accessibilityChanged()
    }
    func toggle(_ id: String) { CalendarSettings.store.change { if $0.hidden.contains(id) { $0.hidden.remove(id) } else { $0.hidden.insert(id) } } }
    override func menu(for event: MouseEvent) -> Menu? { controller.map { c in Menu([MenuItem(tr("New Calendar…")) { Sheets.newCalendar(c) }, MenuItem(tr("New Subscription…")) { Sheets.subscribe(c) }]) } }
    func menu(of id: String) -> Menu? {
        guard let controller else { return nil }
        let only = MenuItem(tr("Show Only This")) { [unowned self] in let all = Set(rows.keys); CalendarSettings.store.change { $0.hidden = all.subtracting([id]) } }
        let every = MenuItem(tr("Show All"), isEnabled: !CalendarSettings.now.hidden.isEmpty) { CalendarSettings.store.change { $0.hidden = [] } }
        if id == Agenda.reminders {
            let done = CalendarSettings.now.showsDoneReminders
            return Menu([MenuItem(tr("Show Completed Reminders"), state: done ? .on : .off) { CalendarSettings.store.change { $0.showsDoneReminders.toggle() } },
                         MenuItem(tr("Open Reminders")) { if let app = DesktopEntry.find("org.larkspur.Reminders") { Launcher.open(app) } }, .separator, only, every])
        }
        guard let info = Books.shared[id]?.info else { return Menu([only, every]) }
        return Menu([MenuItem(tr("Change Name or Color…")) { BookSheet.show(.events, info, on: controller.window) }, .separator, only, every, .separator, MenuItem(tr("Export…")) { Sheets.export(info, controller) }, .separator,
                     MenuItem(info.subscription == nil ? tr("Delete…") : tr("Unsubscribe…"), isEnabled: info.subscription != nil || !info.isReadOnly) { BookSheet.delete(info, .events, on: controller.window) }])
    }
    override func layout() {
        let size = grid.naturalSize(), w = bounds.width - 20, height = size.height + 8
        scroller.frame = Rect(0, 0, bounds.width, max(0, bounds.height - height - 8))
        grid.frame = Rect(10, bounds.height - height, w, size.height)
    }
    override func draw(_ canvas: Canvas) { canvas.fill(Rect(14, grid.frame.y - 8, bounds.width - 28, 1), theme.separator) }
    override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }
}
private final class GroupTitle: View {
    private let title: String, problem: String?
    private var text = CachedText()
    init(_ title: String, problem: String?) { (self.title, self.problem) = (title, problem); super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 30) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft
        text.draw(title, in: Rect(rtl ? 24 : 8, 10, bounds.width - 32, 16), font: Font(size: 11, weight: 600), color: theme.secondaryText, on: canvas)
        if problem != nil { canvas.draw(.warning, in: Rect(rtl ? 4 : bounds.width - 22, 9, 18, 18), size: 14, weight: 1.6, Color(hex: 0xF59E0B)) }
    }
    override var accessibility: Accessibility? { var out = Accessibility(.heading, label: title); out.description = problem; return out }
}
/// A calendar with its box in its colour.
private final class CalendarRow: PressControl {
    private let id: String
    private unowned let side: CalendarSide
    private var name = "", isOn = true, text = CachedText()
    init(_ id: String, _ side: CalendarSide) { (self.id, self.side) = (id, side); super.init() }
    func show(_ name: String, isOn: Bool) { (self.name, self.isOn) = (name, isOn); setNeedsDisplay(); accessibilityChanged() }
    override func press() { side.toggle(id) }
    override func menu(for event: MouseEvent) -> Menu? { side.menu(of: id) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 180, 26) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, tint = Agenda.shared.tint(id), box = Rect(rtl ? bounds.width - 23 : 8, 5.5, 15, 15)
        if isPressed { canvas.fill(bounds, radius: 6, theme.text.opacity(0.06)) }
        if isOn { canvas.fill(box, radius: 4, tint); canvas.draw(.check, in: box, size: 13, weight: 2, Color(1, 1, 1)) } else { canvas.stroke(box.insetBy(0.5), radius: 3.5, width: 1.4, tint) }
        text.draw(name, in: Rect(rtl ? 8 : 31, 0, bounds.width - 39, bounds.height), font: Font(size: 13), color: theme.text, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.checkBox, label: name); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
}

/// What was found, with the days above.
final class ResultList: View {
    private unowned let controller: CalendarWindow
    private var events: [Shown] = []
    private let table: TableView
    init(_ controller: CalendarWindow) {
        self.controller = controller
        var event: (Int) -> Shown? = { _ in nil }
        let name = TableColumn(tr("Event"), width: 260, isFlexible: true) { event($0)?.name ?? "" }
        name.mark = { row, _ in event(row).map { Agenda.shared.tint($0.book) } }
        table = TableView([name, TableColumn(tr("When"), width: 290) { event($0)?.when ?? "" }, TableColumn(tr("Place"), width: 160) { event($0)?.place.components(separatedBy: "\n")[0] ?? "" }])
        super.init()
        event = { [unowned self] in events.indices.contains($0) ? events[$0] : nil }
        table.accessibilityLabel = tr("Found Events")
        table.onOpen = { [unowned self] row in if let one = event(row) { self.controller.reveal(one) } }
        addSubview(table)
    }
    func show(_ new: [Shown], _ words: String) {
        events = new
        table.emptyMessage = tr("No event has “\(words)” in it.")
        // Begin with what is still to come.
        let now = Date(), next = new.firstIndex { $0.occurrence.end >= now } ?? new.count - 1
        table.refresh(count: new.count, selected: next >= 0 && !new.isEmpty ? [next] : [])
        table.reload()
        if next >= 0, !new.isEmpty { Application.shared.loop.schedule(after: 0.05) { [weak self] in self?.table.scrollToRow(next) } }
    }
    func focus() { table.focus() }
    override func layout() { table.frame = bounds }
}
