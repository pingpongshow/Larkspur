import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What the window shows: days, weeks, months or a year.
protocol CalendarPage: View {
    /// What it shows, in words, with the year apart.
    var title: (String, String) { get }
    func show(_ day: Int, animated: Bool)
    /// To the next one, or the one before.
    func step(_ by: Int)
    /// The events or how they look are others now.
    func refresh()
    func chip(_ key: String) -> EventChip?
    /// The arrow keys go this many days up and down.
    var down: Int { get }
}

/// Weeks below each other, without an end. The month that most of them belong
/// to is the one that it shows.
final class MonthView: View, CalendarPage, ChipOwner {
    unowned let controller: CalendarWindow!
    private var pager: Pager, rows: [Int: WeekRow] = [:]
    private let area = View()
    private static let head = 24.0, count = 6
    private var names = Array(repeating: CachedText(), count: 7)

    init(_ controller: CalendarWindow) {
        self.controller = controller
        pager = Pager(Double(Days.week(Days.monthStart(controller.day))))
        super.init()
        area.clipsToBounds = true
        addSubview(area)
    }
    private var rowHeight: Double { max(40, area.bounds.height / Double(Self.count)) }
    /// The first day of the month, once it has come to rest.
    private(set) lazy var month: Int = Days.monthStart(controller.day)
    private func month(at position: Double) -> Int { Days.monthStart(Days.first(ofWeek: Int(position.rounded())) + 17) }
    var title: (String, String) { (DateWords.text(Days.date(month), "LLLL"), DateWords.text(Days.date(month), "y")) }
    var down: Int { 7 }

    func show(_ day: Int, animated: Bool) {
        let new = Days.monthStart(day)
        // A day of the next month in the last row is there already.
        go(new, animated: animated)
    }
    private func go(_ new: Int, animated: Bool) {
        let target = Double(Days.week(new))
        if animated, abs(target - pager.value) < 60 { pager.go(to: target) } else { pager.jump(to: target) }
        setMonth(new)
        setNeedsLayout()
        setNeedsDisplay()
    }
    private func setMonth(_ new: Int) {
        guard new != month else { return }
        month = new
        rows.values.forEach { $0.setNeedsDisplay() }
        controller.titleChanged()
    }
    func step(_ by: Int) {
        let new = Days.monthStart(Days.add(by, .month, to: month))
        go(new, animated: true)
        controller.dayMoved(to: Days.today >= new && Days.monthStart(Days.today) == new ? Days.today : new)
    }
    func refresh() { for row in rows.values { row.fill() } ; setNeedsDisplay() }
    func chip(_ key: String) -> EventChip? { rows.sorted { $0.key < $1.key }.lazy.compactMap { $0.value.chips[key] }.first { !$0.isHidden } }

    override func animate(by dt: Double) -> Bool {
        guard pager.isMoving else { return false }
        pager.advance(by: dt)
        place()
        return pager.isMoving && !pager.isHeld
    }
    override func layout() {
        area.frame = Rect(0, Self.head, bounds.width, max(0, bounds.height - Self.head))
        place()
    }
    private func place() {
        let height = rowHeight, first = Int(pager.value.rounded(.down)), last = Int((pager.value + Double(Self.count) - 0.001).rounded(.down))
        for (week, row) in rows where week < first - 1 || week > last + 1 { row.removeFromSuperview(); rows[week] = nil }
        for week in first...last {
            let row = rows[week] ?? {
                let new = WeekRow(week, self)
                rows[week] = new
                area.addSubview(new)
                return new
            }()
            let frame = snappedRow(Double(week) - pager.value, height), isNew = row.frame.size != frame.size
            row.frame = frame
            if isNew { row.fill() }
        }
        area.arrangeSubviews(rows.sorted { $0.key < $1.key }.map(\.value))
        setMonth(month(at: pager.isHeld ? pager.value : pager.target))
    }
    private func snappedRow(_ at: Double, _ height: Double) -> Rect {
        let scale = pixelScale, top = (at * height * scale).rounded() / scale, bottom = ((at + 1) * height * scale).rounded() / scale
        return Rect(0, top, bounds.width, bottom - top)
    }
    override func scroll(_ event: ScrollEvent) -> Bool {
        switch event.phase {
        case .wheel:
            let steps = pager.turn(event.delta.y)
            if steps != 0 { pager.go(to: pager.target.rounded() + Double(steps)) }
        case .began, .changed: pager.drag(event.delta.y / rowHeight, at: event.time)
        case .ended: pager.release(at: event.time)
        case .rested: return true
        }
        setNeedsDisplay()
        setNeedsLayout()
        return true
    }
    override func draw(_ canvas: Canvas) {
        let symbols = bounds.width < 560 ? Days.calendar.shortStandaloneWeekdaySymbols : Days.calendar.standaloneWeekdaySymbols
        for c in 0..<7 {
            let day = (c + Days.calendar.firstWeekday - 1) % 7, r = Self.column(c...c, bounds.width)
            names[c].draw(symbols[day], in: Rect(r.x + 8, 0, r.width - 16, Self.head - 2), font: Font(size: 11.5, weight: 500), color: theme.secondaryText, alignment: .trailing, on: canvas)
        }
        canvas.fill(Rect(0, Self.head - 1, bounds.width, 1), theme.separator)
    }
    /// Where some days of a week are, from side to side.
    static func column(_ days: ClosedRange<Int>, _ width: Double) -> (x: Double, width: Double) {
        let one = width / 7, (a, b) = Theme.isRightToLeft ? (6 - days.upperBound, 7 - days.lowerBound) : (days.lowerBound, days.upperBound + 1)
        let x = (Double(a) * one).rounded()
        return (x, (Double(b) * one).rounded() - x)
    }

    // MARK: Moving events

    func day(at p: Point) -> Int? {
        let q = area.convertFromWindow(p)
        guard area.bounds.width > 0 else { return nil }
        let c = min(6, max(0, Int(q.x / area.bounds.width * 7)))
        let week = Int((pager.value + max(0, min(area.bounds.height - 1, q.y)) / rowHeight).rounded(.down))
        return Days.first(ofWeek: week) + (Theme.isRightToLeft ? 6 - c : c)
    }
    private var moved: (event: Shown, from: Int)?
    func chipMoved(_ chip: EventChip, to p: Point) {
        if moved == nil {
            let start = chip.convertToWindow(chip.grabbed)
            guard let from = day(at: start) else { return }
            moved = (chip.event, from)
        }
        guard let moved, let to = day(at: p) else { return }
        controller.drag(moved.event, days: to - moved.from, minutes: 0)
    }
    func chipDropped(_ chip: EventChip) { if let moved { self.moved = nil; controller.drop(moved.event) } }
}

/// One week, with the numbers of its days and what is on them.
final class WeekRow: View {
    private unowned let month: MonthView
    let week: Int
    private(set) var chips: [String: EventChip] = [:]
    private var more: [MoreButton] = []
    private var numbers = Array(repeating: CachedText(), count: 8)
    private static let top = 26.0, line = 19.0
    private var first: Int { Days.first(ofWeek: week) }

    init(_ week: Int, _ month: MonthView) {
        (self.week, self.month) = (week, month)
        super.init()
        clipsToBounds = true
        more = (0..<7).map { i in MoreButton { [unowned self] in self.month.controller.showDay(first + i) } }
        more.forEach(addSubview)
    }
    func fill() {
        guard bounds.width > 0 else { return }
        let events = Agenda.shared.events(first...(first + 6)).map { one -> (Shown, ClosedRange<Int>) in
            // One that ends in the night belongs to the day on which it began.
            let days = one.isBar ? one.days : one.days.lowerBound...one.days.lowerBound
            return (one, max(0, days.lowerBound - first)...max(0, min(6, days.upperBound - first)))
        }.filter { one, _ in one.isBar || one.days.lowerBound >= first }
        let lines = max(0, Int((bounds.height - Self.top - 1) / Self.line)), (line, rest) = Arranging.week(events.map(\.1), lines: lines)
        var old = chips
        chips = [:]
        for (i, (event, span)) in events.enumerated() {
            let chip = old.removeValue(forKey: event.key) ?? { let new = EventChip(event, .line, month); addSubview(new); return new }()
            chips[event.key] = chip
            (chip.event, chip.style, chip.isHidden) = (event, event.isBar ? .bar : .line, line[i] == nil)
            chip.goesOn = (event.isBar && event.days.lowerBound < first, event.isBar && event.days.upperBound > first + 6)
            guard let n = line[i] else { continue }
            let c = MonthView.column(span, bounds.width), (a, b) = Theme.isRightToLeft ? (chip.goesOn.after, chip.goesOn.before) : chip.goesOn
            chip.frame = Rect(c.x + (a ? 0 : 4), Self.top + Double(n) * Self.line, c.width - (a ? 0 : 4) - (b ? 0 : 4), Self.line - 2)
        }
        old.values.forEach(month.controller.retire)
        for (i, button) in more.enumerated() {
            (button.count, button.isHidden) = (rest[i], rest[i] == 0)
            let c = MonthView.column(i...i, bounds.width)
            button.frame = Rect(c.x + 4, Self.top + Double(max(0, lines - 1)) * Self.line, c.width - 8, Self.line - 2)
        }
        // As they are read: day by day.
        arrangeSubviews((chips.values.sorted { ($0.event.days.lowerBound, $0.frame.y) < ($1.event.days.lowerBound, $1.frame.y) } as [View]) + more)
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Week of \(DateWords.text(Days.date(first), "dMMMMy"))")) }

    override func draw(_ canvas: Canvas) {
        let today = Days.today, chosen = month.controller.day, rtl = Theme.isRightToLeft, calendar = Days.calendar
        for i in 0..<7 {
            let day = first + i, (x, w) = MonthView.column(i...i, bounds.width), isIn = Days.monthStart(day) == month.month
            let cell = Rect(x, 0, w, bounds.height)
            if Days.isWeekend(day) { canvas.fill(cell, theme.text.opacity(0.022)) }
            if day == chosen { canvas.fill(cell, theme.accent.opacity(Theme.appearance == .dark ? 0.13 : 0.07)) }
            if i > 0 { canvas.fill(Rect(rtl ? x + w : x, 0, 1, bounds.height), theme.separator.opacity(0.7)) }
            let number = calendar.component(.day, from: Days.date(day)), isFirst = number == 1 && day != today
            let text = isFirst ? DateWords.text(Days.date(day), "dMMM") : DateWords.number(number)
            let circle = Rect(rtl ? x + 5 : x + w - 27, 3, 22, 22)
            if day == today { canvas.fill(circle, radius: 11, theme.accent) }
            let r = day == today ? circle : isFirst ? Rect(rtl ? x + 9 : x + 4, 3, w - 13, 22) : Rect(circle.x, 3, 22, 22)
            numbers[i].draw(text, in: r, font: Font(size: 12.5, weight: day == today || isFirst ? 600 : 400), color: day == today ? theme.onAccent : isIn ? theme.text : theme.placeholder,
                            alignment: isFirst ? (rtl ? .leading : .trailing) : .center, on: canvas)
        }
        if CalendarSettings.now.showsWeekNumbers {
            numbers[7].draw("W" + DateWords.number(calendar.component(.weekOfYear, from: Days.date(first + 3))), in: Rect(rtl ? bounds.width - 37 : 7, 4, 30, 20), font: Font(size: 10), color: theme.secondaryText, on: canvas)
        }
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }

    // MARK: Mouse

    override var acceptsMouse: Bool { true }
    private var start: Int?
    private func day(_ p: Point) -> Int { let c = min(6, max(0, Int(p.x / max(1, bounds.width) * 7))); return first + (Theme.isRightToLeft ? 6 - c : c) }
    override func mouseDown(_ event: MouseEvent) {
        let day = day(event.location)
        month.controller.select(nil)
        month.controller.dayMoved(to: day)
        month.controller.takeFocus()
        start = day
        if event.clickCount == 2 { start = nil; month.controller.create(day...day) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start, let to = month.day(at: convertToWindow(event.location)), to != start || Agenda.shared.draft != nil else { return }
        month.controller.sketch(min(start, to)...max(start, to))
    }
    override func mouseUp(_ event: MouseEvent) { if start != nil, Agenda.shared.draft != nil { month.controller.openSketch() }; start = nil }
    override func menu(for event: MouseEvent) -> Menu? {
        let day = day(event.location)
        month.controller.dayMoved(to: day)
        return month.controller.menu(ofDay: day)
    }
}

/// "3 more": leads to the day.
private final class MoreButton: PressControl {
    var count = 0 { didSet { if count != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action; super.init() }
    override func press() { action() }
    override func draw(_ canvas: Canvas) {
        if isPressed { canvas.fill(bounds, radius: 4, theme.text.opacity(0.08)) }
        TextRow.draw(tr("\(DateWords.number(count)) more", one: "\(DateWords.number(count)) more", count: count, context: "events"), in: Rect(10, 0, bounds.width - 12, bounds.height), theme.secondaryText, size: 11, weight: 500, canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("\(count) more events", one: "\(count) more event", count: count)); out.actions = [.press]; return out }
}
