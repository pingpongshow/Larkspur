import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Twelve months, with more colour on the days that have more events.
final class YearView: View, CalendarPage {
    private unowned let controller: CalendarWindow
    private var first: Int, months: [MonthGrid] = [], counts: [Int: Int] = [:]
    private let table: YearTable, scroller: ScrollView
    private var pager = Pager(0)

    init(_ controller: CalendarWindow) {
        self.controller = controller
        first = Self.start(controller.day)
        table = YearTable()
        scroller = ScrollView(table)
        super.init()
        addSubview(scroller)
        build()
    }
    private static func start(_ day: Int) -> Int { Days.calendar.dateInterval(of: .year, for: Days.date(day)).map { Days.index($0.start) } ?? day }
    var title: (String, String) { ("", DateWords.text(Days.date(first), "y")) }
    var down: Int { 7 }
    private func build() {
        months.forEach { $0.removeFromSuperview() }
        // Some calendars have thirteen months in some years.
        let count = Days.calendar.range(of: .month, in: .year, for: Days.date(first))?.count ?? 12
        months = (0..<count).map { i in
            let start = Days.add(i, .month, to: first), grid = MonthGrid(Days.date(start), isPlain: true)
            grid.onPick = { [unowned self] date in controller.dayMoved(to: Days.index(date)) }
            grid.onOpen = { [unowned self] date in controller.showDay(Days.index(date)) }
            grid.onTitle = { [unowned self] in controller.dayMoved(to: start); controller.show(.month) }
            table.addSubview(grid)
            return grid
        }
        table.months = months
        refresh()
        setNeedsLayout()
    }
    func show(_ day: Int, animated: Bool) {
        let new = Self.start(day)
        if new != first { first = new; build(); controller.titleChanged() }
        mark()
    }
    func step(_ by: Int) { controller.dayMoved(to: Days.add(by, .year, to: controller.day)) }
    func refresh() {
        let last = Days.add(1, .year, to: first) - 1
        counts = [:]
        for event in Agenda.shared.events(first...last) { for day in max(first, event.days.lowerBound)...min(last, event.days.upperBound) { counts[day, default: 0] += 1 } }
        for month in months { month.fullness = { [unowned self] date in min(1, Double(counts[Days.index(date)] ?? 0) / 4) } }
        mark()
    }
    private func mark() {
        let day = controller.day, date = Days.date(day), month = Days.monthStart(day)
        for grid in months { grid.selected = Days.index(grid.month) == month ? date : nil }
    }
    func chip(_ key: String) -> EventChip? { nil }
    override func layout() { scroller.frame = bounds }
    override func scroll(_ event: ScrollEvent) -> Bool {
        guard event.phase == .wheel || event.phase == .began else { return true }
        let steps = pager.turn(event.phase == .began ? (event.delta.y > 0 ? 1 : -1) : event.delta.y)
        if steps != 0 { step(steps) }
        return true
    }
}

private final class YearTable: View {
    var months: [MonthGrid] = []
    private func shape(_ width: Double) -> (columns: Int, rows: Int, height: Double) {
        let columns = width >= 840 ? 4 : width >= 600 ? 3 : 2, rows = (months.count + columns - 1) / columns
        return (columns, rows, 188)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let s = shape(width ?? 800); return Size(width ?? 800, Double(s.rows) * s.height + 20) }
    override func layout() {
        let s = shape(bounds.width), gap = 26.0, w = min(250, (bounds.width - 40 - gap * Double(s.columns - 1)) / Double(s.columns)), height = max(s.height, (bounds.height - 20) / Double(s.rows))
        let across = w * Double(s.columns) + gap * Double(s.columns - 1), left = ((bounds.width - across) / 2).rounded()
        for (i, month) in months.enumerated() {
            let c = i % s.columns, column = Theme.isRightToLeft ? s.columns - 1 - c : c
            month.frame = Rect((left + Double(column) * (w + gap)).rounded(), (6 + Double(i / s.columns) * height).rounded(), w.rounded(), min(height - 16, 206))
        }
    }
}
