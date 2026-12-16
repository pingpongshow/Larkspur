import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Days side by side with their hours below each other. It goes on to the
/// sides without an end.
final class TimeView: View, CalendarPage, ChipOwner {
    unowned let controller: CalendarWindow!
    /// How many days can be seen, and by how many it moves on.
    let count: Int
    private var pager: Pager
    private let heads = View(), bars = BarArea(), hours: Hours, scroller: ScrollView, columns = View()
    private var dayHeads: [Int: DayHead] = [:], dayColumns: [Int: DayColumn] = [:], barChips: [String: EventChip] = [:], more: [Int: BarMore] = [:]
    private var bars0 = 0, barLines = 0, showsAllBars = false
    private static let gutter = 58.0, head = 48.0, line = 20.0
    /// Where the hours were scrolled to stays so in other views.
    private static var offset: Double?

    init(_ controller: CalendarWindow, days: Int) {
        (self.controller, count) = (controller, days)
        pager = Pager(Double(days == 7 ? Days.weekStart(controller.day) : controller.day))
        hours = Hours()
        scroller = ScrollView(hours)
        super.init()
        for view in [heads, columns] { view.clipsToBounds = true }
        bars.clipsToBounds = true
        bars.owner = self
        hours.columns = columns
        hours.addSubview(columns)
        for view in [heads, bars, scroller] { addSubview(view) }
        scroller.onScroll = { [unowned self] in Self.offset = scroller.offset.y / CalendarSettings.now.hour }
    }
    private var width: Double { max(1, (bounds.width - Self.gutter) / Double(count)) }
    private var first: Int { Int(pager.target.rounded()) }
    private var origin: Double { count == 7 ? Double(Days.weekStart(0)) : 0 }
    var title: (String, String) {
        let a = Days.date(first), b = Days.date(first + count - 1)
        if count == 1 { return (DateWords.text(a, "dMMMM"), DateWords.text(a, "y")) }
        if Days.monthStart(first) == Days.monthStart(first + count - 1) { return (DateWords.text(a, "LLLL"), DateWords.text(a, "y")) }
        return (DateWords.text(a, "LLL") + " – " + DateWords.text(b, "LLL"), DateWords.text(b, "y"))
    }
    var down: Int { 7 }

    func show(_ day: Int, animated: Bool) { go(count == 7 ? Days.weekStart(day) : day, animated) }
    private func go(_ day: Int, _ animated: Bool) {
        guard Double(day) != pager.target else { return }
        if animated, abs(Double(day) - pager.value) <= Double(count) * 2 + 1 { pager.go(to: Double(day)) } else { pager.jump(to: Double(day)) }
        setNeedsLayout()
        setNeedsDisplay()
        controller.titleChanged()
    }
    func step(_ by: Int) {
        go(first + by * count, true)
        controller.dayMoved(to: controller.day + by * count)
    }
    func refresh() {
        fillBars()
        dayColumns.values.forEach { $0.fill() }
        dayHeads.values.forEach { $0.setNeedsDisplay() }
        hours.setNeedsDisplay()
        hours.placeLine(first: pager.value, count: count, width: width)
    }
    func chip(_ key: String) -> EventChip? {
        barChips[key] ?? dayColumns.sorted { $0.key < $1.key }.lazy.compactMap { $0.value.chips[key] }.first
    }

    // MARK: Places

    override func animate(by dt: Double) -> Bool {
        guard pager.isMoving else { return false }
        pager.advance(by: dt)
        place()
        return pager.isMoving && !pager.isHeld
    }
    private var wasLaidOut = false
    override func layout() {
        let rtl = Theme.isRightToLeft, g = Self.gutter, w = bounds.width
        heads.frame = Rect(rtl ? 0 : g, 0, w - g, Self.head)
        fillBars()
        let barHeight = Double(max(1, min(barLines, barLimit))) * Self.line + 8
        bars.frame = Rect(0, Self.head, w, barHeight)
        scroller.frame = Rect(0, Self.head + barHeight, w, max(0, bounds.height - Self.head - barHeight))
        place()
        if !wasLaidOut, scroller.frame.height > 0 {
            wasLaidOut = true
            let now = Double(Days.minute(Date())) / 60, at = Self.offset ?? (first...(first + count - 1) ~= Days.today ? max(0, min(now - 2.5, 7.6)) : 7.6)
            scroller.layout()
            scroller.scroll(to: Point(0, at * CalendarSettings.now.hour), animated: false)
        }
    }
    private var barLimit: Int { showsAllBars ? 12 : 4 }
    private func x(_ day: Int) -> Double {
        let at = Double(day) - pager.value, scale = pixelScale
        return ((Theme.isRightToLeft ? (Double(count) - 1 - at) : at) * width * scale).rounded() / scale
    }
    private func place() {
        let from = Int(pager.value.rounded(.down)), to = Int((pager.value + Double(count) - 0.001).rounded(.down)), w = width
        for (day, view) in dayHeads where day < from || day > to { view.removeFromSuperview(); dayHeads[day] = nil }
        for (day, view) in dayColumns where day < from - 1 || day > to + 1 { view.removeFromSuperview(); dayColumns[day] = nil }
        columns.frame = Rect(Theme.isRightToLeft ? 0 : Self.gutter, 0, bounds.width - Self.gutter, hours.height)
        for day in from...to {
            let head = dayHeads[day] ?? { let new = DayHead(day, self); dayHeads[day] = new; heads.addSubview(new); return new }()
            head.frame = Rect(x(day), 0, w, Self.head)
            let column = dayColumns[day] ?? { let new = DayColumn(day, self); dayColumns[day] = new; columns.addSubview(new); return new }()
            let frame = Rect(x(day), 0, x(day + (Theme.isRightToLeft ? -1 : 1)) - x(day), hours.height), isNew = column.frame.size != frame.size
            column.frame = frame
            if isNew { column.fill() }
        }
        columns.arrangeSubviews(dayColumns.sorted { $0.key < $1.key }.map(\.value))
        placeBars()
        hours.placeLine(first: pager.value, count: count, width: w)
    }

    // MARK: Above the hours

    /// The bars of some weeks around, so that none jumps while it moves.
    private func fillBars() {
        let base = first - 7, days = 21
        bars0 = base
        let events = Agenda.shared.events(base...(base + days - 1)).filter(\.isBar)
        let spans = events.map { max(0, $0.days.lowerBound - base)...min(days - 1, $0.days.upperBound - base) }
        // As many lines as the days need that can be seen now.
        let all = Arranging.week(spans, days: days, lines: 99).line, seen = 7..<(7 + count)
        let needed = (zip(spans, all).filter { span, _ in span.overlaps(seen) }.compactMap { $1 }.max() ?? -1) + 1
        let (line, rest) = needed > barLimit ? Arranging.week(spans, days: days, lines: barLimit) : (all.map { $0.map { $0 < needed ? $0 : nil } ?? nil }, Array(repeating: 0, count: days))
        if needed != barLines { barLines = needed; setNeedsLayout() }
        var old = barChips
        barChips = [:]
        barPlace = [:]
        for (i, event) in events.enumerated() {
            guard let n = line[i] else { continue }
            let chip = old.removeValue(forKey: event.key) ?? { let new = EventChip(event, .bar, self); bars.area.addSubview(new); return new }()
            chip.event = event
            barChips[event.key] = chip
            barPlace[event.key] = (event.days, n)
        }
        old.values.forEach(controller.retire)
        for (day, view) in more where rest.indices.contains(day - base) == false || rest[day - base] == 0 { view.removeFromSuperview(); more[day] = nil }
        for i in 0..<days where rest[i] > 0 {
            let view = more[base + i] ?? { let new = BarMore { [unowned self] in showsAllBars = true; setNeedsLayout() }; more[base + i] = new; bars.area.addSubview(new); return new }()
            view.count = rest[i]
        }
        placeBars()
    }
    private var barPlace: [String: (days: ClosedRange<Int>, line: Int)] = [:]
    private func placeBars() {
        let area = Rect(Theme.isRightToLeft ? 0 : Self.gutter, 0, bounds.width - Self.gutter, bars.bounds.height), w = width
        bars.area.frame = area
        for (key, chip) in barChips {
            guard let (days, line) = barPlace[key] else { continue }
            // Its name stays in sight while it goes on.
            let from = max(Double(days.lowerBound), pager.value), to = min(Double(days.upperBound + 1), pager.value + Double(count))
            chip.isHidden = to <= from
            guard to > from else { continue }
            chip.goesOn = (Double(days.lowerBound) < from, Double(days.upperBound + 1) > to)
            let a = (from - pager.value) * w, b = (to - pager.value) * w
            chip.frame = Rect((Theme.isRightToLeft ? area.width - b : a) + 2, 4 + Double(line) * Self.line, b - a - 4, Self.line - 2)
        }
        for (day, view) in more { view.frame = Rect(x(day) + 2, 4 + Double(barLimit - 1) * Self.line, w - 4, Self.line - 2) }
    }
    func day(atX x: Double) -> Int {
        let p = heads.convertFromWindow(Point(x, 0)).x, at = max(0, min(heads.bounds.width - 1, Theme.isRightToLeft ? heads.bounds.width - p : p))
        return Int((pager.value + at / width).rounded(.down))
    }

    // MARK: Mouse

    override func scroll(_ event: ScrollEvent) -> Bool {
        let across = abs(event.delta.x) > abs(event.delta.y), sign = Theme.isRightToLeft ? -1.0 : 1
        switch event.phase {
        case .wheel:
            guard across else { return false }
            let steps = pager.turn(event.delta.x * sign)
            if steps != 0 { step(steps) }
            return true
        case .began, .changed:
            guard pager.isHeld || across else { return false }
            pager.drag(event.delta.x * sign / width, at: event.time)
        case .ended:
            guard pager.isHeld else { return true }
            let old = controller.day - first
            pager.release(step: Double(count), origin: origin, at: event.time)
            controller.titleChanged()
            controller.dayMoved(to: first + min(count - 1, max(0, old)))
        case .rested: return true
        }
        setNeedsDisplay()
        return true
    }
    private var zoomStart: Double?
    /// Two fingers apart make the hours longer.
    override func magnify(_ event: MagnifyEvent) -> Bool {
        if event.phase == .began { zoomStart = CalendarSettings.now.hour }
        guard let zoomStart else { return true }
        zoom(to: zoomStart * event.scale)
        if event.phase == .ended || event.phase == .cancelled { self.zoomStart = nil }
        return true
    }
    func zoom(to hour: Double) {
        let hour = min(max(hour.rounded(), 28), 140), middle = (scroller.offset.y + scroller.bounds.height / 2) / CalendarSettings.now.hour
        guard hour != CalendarSettings.now.hour else { return }
        CalendarSettings.store.change { $0.hour = hour }
        layout()
        scroller.layout()
        scroller.scroll(to: Point(0, middle * hour - scroller.bounds.height / 2), animated: false)
        refresh()
    }

    // MARK: Moving events

    private var moved: (event: Shown, from: Int, y: Double)?
    func chipMoved(_ chip: EventChip, to p: Point) {
        let y = hours.convertFromWindow(p).y
        if moved == nil {
            let start = chip.convertToWindow(chip.grabbed)
            moved = (chip.event, day(atX: start.x), hours.convertFromWindow(start).y)
        }
        guard let moved else { return }
        let days = day(atX: p.x) - moved.from
        if moved.event.isBar { return controller.drag(moved.event, days: days, minutes: 0) }
        controller.drag(moved.event, days: days, minutes: Int((y - moved.y) / hours.hour * 60), grip: chip.grip)
        scroller.scrollToVisible(Rect(0, max(0, y - 20), 10, 40))
    }
    func chipDropped(_ chip: EventChip) { if let moved { self.moved = nil; controller.drop(moved.event) } }
    func reveal(_ chip: EventChip) { if chip.style == .block { scroller.scrollToVisible(chip.frame.insetBy(-12), animated: false) } }
    /// The time below a point of the window, to the quarter of an hour.
    func minute(at p: Point) -> Int { max(0, min(1440, Int(hours.convertFromWindow(p).y / hours.hour * 4) * 15)) }
}

/// The name of a day above its hours. A press leads to the day.
private final class DayHead: PressControl {
    private let day: Int
    private unowned let owner: TimeView
    private var name = CachedText(), number = CachedText()
    init(_ day: Int, _ owner: TimeView) { (self.day, self.owner) = (day, owner); super.init() }
    override func press() { owner.controller.dayMoved(to: day); if owner.count > 1 { owner.controller.showDay(day) } }
    override var ringRect: Rect { bounds.insetBy(4) }
    override func draw(_ canvas: Canvas) {
        let isToday = day == Days.today, date = Days.date(day), isChosen = day == owner.controller.day
        let circle = Rect(((bounds.width - 28) / 2).rounded(), 18, 28, 26)
        name.draw(DateWords.text(date, owner.count == 1 ? "EEEE" : "EEE"), in: Rect(2, 2, bounds.width - 4, 15), font: Font(size: 11, weight: 500), color: isToday ? theme.accent : theme.secondaryText, alignment: .center, on: canvas)
        if isToday { canvas.fill(Rect(circle.x + 1, circle.y, 26, 26), radius: 13, theme.accent) } else if isChosen, owner.count > 1 { canvas.fill(Rect(circle.x + 1, circle.y, 26, 26), radius: 13, theme.text.opacity(0.1)) }
        number.draw(DateWords.number(Days.calendar.component(.day, from: date)), in: circle, font: Font(size: 16, weight: isToday ? 600 : 400), color: isToday ? theme.onAccent : Days.isWeekend(day) ? theme.secondaryText : theme.text, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: DateWords.text(Days.date(day), "EEEEdMMMMy")); (out.actions, out.isSelected) = ([.press], day == owner.controller.day); return out }
}

/// Where events are that take whole days.
private final class BarArea: View {
    let area = View()
    weak var owner: TimeView?
    private var text = CachedText()
    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); area.clipsToBounds = true; addSubview(area) }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft
        text.draw(tr("all day"), in: Rect(rtl ? bounds.width - 54 : 4, 4, 50, 18), font: Font(size: 10), color: theme.secondaryText, alignment: rtl ? .leading : .trailing, on: canvas)
        canvas.fill(Rect(0, 0, bounds.width, 1), theme.separator)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override var acceptsMouse: Bool { true }
    private var start: Int?
    override func mouseDown(_ event: MouseEvent) {
        guard let owner else { return }
        let day = owner.day(atX: convertToWindow(event.location).x)
        owner.controller.select(nil)
        owner.controller.dayMoved(to: day)
        owner.controller.takeFocus()
        start = day
        if event.clickCount == 2 { start = nil; owner.controller.create(day...day) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start, let owner else { return }
        let to = owner.day(atX: convertToWindow(event.location).x)
        if to != start || Agenda.shared.draft != nil { owner.controller.sketch(min(start, to)...max(start, to)) }
    }
    override func mouseUp(_ event: MouseEvent) { if start != nil, Agenda.shared.draft != nil { owner?.controller.openSketch() }; start = nil }
    override func menu(for event: MouseEvent) -> Menu? { owner.flatMap { $0.controller.menu(ofDay: $0.day(atX: convertToWindow(event.location).x)) } }
}
private final class BarMore: PressControl {
    var count = 0 { didSet { if count != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action; super.init() }
    override func press() { action() }
    override func draw(_ canvas: Canvas) { TextRow.draw(tr("\(DateWords.number(count)) more", one: "\(DateWords.number(count)) more", count: count, context: "events"), in: bounds.insetBy(5, 0), theme.secondaryText, size: 11, weight: 500, canvas); drawFocusRing(canvas) }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("\(count) more events", one: "\(count) more event", count: count)); out.actions = [.press]; return out }
}

/// The hours with their lines, and the line for now.
private final class Hours: View {
    weak var columns: View?
    private var labels = Array(repeating: CachedText(), count: 24)
    private let line = NowLine()
    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame) }
    var hour: Double { CalendarSettings.now.hour }
    var height: Double { hour * 24 + 8 }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, height) }
    func placeLine(first: Double, count: Int, width: Double) {
        if line.superview == nil { addSubview(line) }
        let at = Double(Days.today) - first, rtl = Theme.isRightToLeft
        line.isHidden = at <= -1 || at >= Double(count) || width <= 1
        let y = (Double(Days.minute(Date())) / 60 * hour).rounded()
        line.frame = Rect(0, y - 8, bounds.width, 16)
        let x = (rtl ? Double(count) - 1 - at : at) * width + (columns?.frame.x ?? 0)
        line.today = (max(columns?.frame.x ?? 0, x), width)
        line.setNeedsDisplay()
    }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, left = rtl ? 0 : 54.0, w = bounds.width - 54
        let now = line.isHidden ? -100 : line.frame.y + 8
        for h in 0..<24 {
            let y = (Double(h) * hour).rounded()
            if h > 0 { canvas.fill(Rect(left, y, w, 1), theme.separator.opacity(0.8)) }
            if hour >= 60 { canvas.fill(Rect(left + 4, (y + hour / 2).rounded(), w - 4, 1), theme.separator.opacity(0.3)) }
            // The time that it is now needs the room.
            if h > 0, abs(y - now) > 12 { labels[h].draw(DateWords.time(Days.date(Days.today, minute: h * 60)), in: Rect(rtl ? bounds.width - 50 : 0, y - 8, 50, 16), font: Font(size: 10), color: theme.secondaryText, alignment: rtl ? .leading : .trailing, on: canvas) }
        }
    }
}
private final class NowLine: View {
    var today = (x: 0.0, width: 0.0)
    private var text = CachedText()
    private static let red = Color(hex: 0xF03E3E)
    override var acceptsMouse: Bool { false }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft
        text.draw(DateWords.text(Date(), "jmm").replacingOccurrences(of: "\u{202f}AM", with: "").replacingOccurrences(of: "\u{202f}PM", with: ""), in: Rect(rtl ? bounds.width - 50 : 0, 0, 50, 16), font: Font(size: 10.5, weight: 600), color: Self.red, alignment: rtl ? .leading : .trailing, on: canvas)
        canvas.fill(Rect(rtl ? 0 : 54, 7.5, bounds.width - 54, 1), Self.red.opacity(0.35))
        canvas.fill(Rect(today.x, 7, today.width, 2), Self.red)
        canvas.fill(Rect(rtl ? today.x + today.width - 4 : today.x - 4, 4, 8, 8), radius: 4, Self.red)
    }
}

/// The hours of one day with its events.
private final class DayColumn: View {
    let day: Int
    private unowned let owner: TimeView
    private(set) var chips: [String: EventChip] = [:]
    init(_ day: Int, _ owner: TimeView) { (self.day, self.owner) = (day, owner); super.init() }

    func fill() {
        guard bounds.width > 0 else { return }
        let events = Agenda.shared.events(day...day).filter { !$0.isBar }, hour = CalendarSettings.now.hour
        let times = events.map { one -> Range<Double> in
            // By the clock, also on the days when that changes.
            let from = one.days.lowerBound < day ? 0 : Double(Days.minute(one.occurrence.start)) / 60
            let to = one.days.upperBound > day ? 24 : one.occurrence.end <= one.occurrence.start ? from : { let m = Days.minute(one.occurrence.end); return m == 0 ? 24 : Double(m) / 60 }()
            return from..<max(to, from + 18 / hour)
        }
        let places = Arranging.columns(times), w = bounds.width - 8, rtl = Theme.isRightToLeft
        var old = chips
        chips = [:]
        for (i, event) in events.enumerated() {
            let chip = old.removeValue(forKey: event.key) ?? { let new = EventChip(event, .block, owner); addSubview(new); return new }()
            chips[event.key] = chip
            chip.event = event
            chip.goesOn = (event.days.lowerBound < day, event.days.upperBound > day)
            let one = w / Double(places[i].columns), x = Double(places[i].column) * one, width = Double(places[i].width) * one
            chip.frame = Rect(((rtl ? w - x - width : x) + (rtl ? 6 : 1)).rounded(), (times[i].lowerBound * hour).rounded() + 1, (width - 1).rounded(), ((times[i].upperBound - times[i].lowerBound) * hour).rounded() - 1)
        }
        old.values.forEach(owner.controller.retire)
        arrangeSubviews(events.compactMap { chips[$0.key] })
        setNeedsDisplay()
        window?.accessibilityNeedsUpdate()
    }
    override func draw(_ canvas: Canvas) {
        if Days.isWeekend(day) { canvas.fill(bounds, theme.text.opacity(0.022)) }
        canvas.fill(Rect(Theme.isRightToLeft ? bounds.width - 1 : 0, 0, 1, bounds.height), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: DateWords.text(Days.date(day), "EEEEdMMMM")) }

    override var acceptsMouse: Bool { true }
    private var start: Int?
    override func mouseDown(_ event: MouseEvent) {
        let minute = owner.minute(at: convertToWindow(event.location))
        owner.controller.select(nil)
        owner.controller.dayMoved(to: day)
        owner.controller.takeFocus()
        start = minute
        if event.clickCount == 2 { start = nil; owner.controller.create(day, from: minute / 30 * 30, to: minute / 30 * 30 + 60) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start else { return }
        let to = owner.minute(at: convertToWindow(event.location))
        if to != start || Agenda.shared.draft != nil { owner.controller.sketch(day, from: min(start, to), to: max(max(start, to) + (to < start ? 0 : 15), min(start, to) + 15)) }
    }
    override func mouseUp(_ event: MouseEvent) { if start != nil, Agenda.shared.draft != nil { owner.controller.openSketch() }; start = nil }
    override func menu(for event: MouseEvent) -> Menu? {
        owner.controller.dayMoved(to: day)
        return owner.controller.menu(ofDay: day, minute: owner.minute(at: convertToWindow(event.location)) / 30 * 30)
    }
}
