import Foundation
@_spi(Shell) import LarkspurKit

// Choosing days and times, as they are written in the user's region.

/// The days of the week as seven round switches.
public final class DayPicker: View {
    private let buttons: [DayButton]
    /// Which are chosen, as `Calendar` counts: 1 is Sunday.
    public private(set) var days: Set<Int>
    public init(_ days: Set<Int>, _ calendar: Calendar, _ onChange: @escaping (Set<Int>) -> Void) {
        self.days = days
        var tell: (Int, Bool) -> Void = { _, _ in }
        buttons = (0..<7).map { i in
            let day = (i + calendar.firstWeekday - 1) % 7 + 1
            return DayButton(calendar.veryShortStandaloneWeekdaySymbols[day - 1], calendar.standaloneWeekdaySymbols[day - 1], days.contains(day)) { on in
                tell(day, on)
            }
        }
        super.init()
        buttons.forEach(addSubview)
        tell = { [unowned self] day, on in if on { self.days.insert(day) } else { self.days.remove(day) }; onChange(self.days) }
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(7 * 26 + 6 * 6, 26) }
    public override func layout() { for (i, button) in buttons.enumerated() { button.frame = Rect(Double(Theme.isRightToLeft ? 6 - i : i) * 32, (bounds.height - 26) / 2, 26, 26) } }
    public override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }

    private final class DayButton: PressControl {
        private let letter: String, name: String, onChange: (Bool) -> Void
        private var isOn: Bool, text = CachedText()
        init(_ letter: String, _ name: String, _ isOn: Bool, _ onChange: @escaping (Bool) -> Void) { (self.letter, self.name, self.isOn, self.onChange) = (letter, name, isOn, onChange); super.init() }
        override func press() { isOn.toggle(); setNeedsDisplay(); accessibilityChanged(); onChange(isOn) }
        override var ringRadius: Double { 13 }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: 13, pressed(isOn ? theme.accent : theme.text.opacity(0.09)))
            text.draw(letter, in: bounds, font: Font(size: 12, weight: 600), color: isOn ? theme.onAccent : theme.text, alignment: .center, on: canvas)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? { var out = Accessibility(.checkBox, label: name); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
    }
}


/// A month as a small table. The days around it belong to it, too.
public final class MonthGrid: Control {
    /// The first day of the month that it shows.
    public private(set) var month: Date
    public var selected: Date? { didSet { if selected != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    /// Marks days on which there is something: 0 for nothing, to 1 for much.
    public var fullness: (Date) -> Double = { _ in 0 } { didSet { setNeedsDisplay() } }
    public var onPick: (Date) -> Void = { _ in }
    /// It went to another month.
    public var onMonth: (Date) -> Void = { _ in }
    /// Two clicks on a day, or Return.
    public var onOpen: ((Date) -> Void)?
    /// A click on the name of a month that stands alone.
    public var onTitle: () -> Void = {}
    /// In a year, which has its own way on, the name stands alone.
    private let isPlain: Bool
    private var calendar: Calendar { RegionSettings.store.settings.calendar }
    private var days: [Date] = [], numbers: [CachedText] = Array(repeating: CachedText(), count: 42), letters: [CachedText] = Array(repeating: CachedText(), count: 7), title = CachedText()
    private let back = ToolbarButton(.back, tr("Last Month")) {}, forward = ToolbarButton(.forward, tr("Next Month")) {}
    private var cells: [Cell] = []
    private static let cell = Size(26, 24)
    private var head: Double { isPlain ? 22 : 28 }

    public init(_ date: Date, selected: Date? = nil, isPlain: Bool = false) {
        (month, self.selected, self.isPlain) = (date, selected, isPlain)
        super.init()
        if !isPlain {
            back.action = { [unowned self] in step(-1) }
            forward.action = { [unowned self] in step(1) }
            addSubview(back)
            addSubview(forward)
        }
        cells = (0..<42).map { Cell(self, $0) }
        cells.forEach(addSubview)
        show(date)
    }
    /// Shows the month of a day, without telling `onMonth`.
    public func show(_ date: Date) {
        let calendar = calendar
        month = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let before = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        days = (0..<42).map { calendar.date(byAdding: .day, value: $0 - before, to: month) ?? month }
        setNeedsDisplay()
        accessibilityChanged()
    }
    public func step(_ by: Int) {
        show(calendar.date(byAdding: .month, value: by, to: month) ?? month)
        onMonth(month)
    }
    private func pick(_ day: Date) {
        selected = day
        if !calendar.isDate(day, equalTo: month, toGranularity: .month) { show(day); onMonth(month) }
        onPick(day)
    }

    public override var ringRect: Rect { bounds.insetBy(1) }
    public override var accessibility: Accessibility? { Accessibility(.group, label: Self.name(month)) }
    static func name(_ date: Date) -> String { DateWords.text(date, "MMMMy") }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(Self.cell.width * 7, head + 18 + Self.cell.height * 6) }
    private var column: Double { bounds.width / 7 }
    private func frame(_ i: Int) -> Rect {
        let rtl = Theme.isRightToLeft, c = i % 7, height = (bounds.height - head - 18) / 6
        return Rect(Double(rtl ? 6 - c : c) * column, head + 18 + Double(i / 7) * height, column, height)
    }
    public override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width
        (back.frame, forward.frame) = (Rect(rtl ? 24 : w - 48, 1, 24, 24), Rect(rtl ? 0 : w - 24, 1, 24, 24))
        for (i, cell) in cells.enumerated() { cell.frame = frame(i) }
    }
    public override func mouseDown(_ event: MouseEvent) {
        if isPlain, event.location.y < head { onTitle(); return }
        base?.focus(self)
    }
    public override func scroll(_ event: ScrollEvent) -> Bool {
        guard !isPlain, event.phase == .wheel || event.phase == .changed || event.phase == .began else { return false }
        wheel += event.phase == .wheel ? event.delta.y : event.delta.y / 40
        if abs(wheel) >= 1 { step(wheel > 0 ? 1 : -1); wheel = 0 }
        return true
    }
    private var wheel = 0.0
    public override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        let start = selected ?? month, forward = Theme.isRightToLeft ? -1 : 1
        let by: (Calendar.Component, Int)
        switch event.key {
        case .left: by = (.day, -forward)
        case .right: by = (.day, forward)
        case .up: by = (.day, -7)
        case .down: by = (.day, 7)
        case .pageUp: by = (.month, -1)
        case .pageDown: by = (.month, 1)
        case .home: pick(calendar.startOfDay(for: Date())); return true
        case .returnKey, .space:
            guard let onOpen, let selected else { return false }
            onOpen(selected)
            return true
        default: return false
        }
        if let day = calendar.date(byAdding: by.0, value: by.1, to: start) { pick(day) }
        return true
    }
    public override func draw(_ canvas: Canvas) {
        let calendar = calendar, rtl = Theme.isRightToLeft, w = bounds.width, plain = isPlain
        let name = isPlain ? DateWords.text(month, "LLLL") : Self.name(month), isNow = isPlain && calendar.isDate(month, equalTo: Date(), toGranularity: .month)
        title.draw(name, in: Rect(rtl && !plain ? 52 : 7, 0, w - (plain ? 14 : 59), head - 2), font: Font(size: plain ? 14 : 13, weight: 600), color: isNow ? theme.accent : theme.text, on: canvas)
        for c in 0..<7 {
            let day = (c + calendar.firstWeekday - 1) % 7
            letters[c].draw(calendar.veryShortStandaloneWeekdaySymbols[day], in: Rect(Double(rtl ? 6 - c : c) * column, head, column, 16), font: Font(size: 10, weight: 600), color: theme.secondaryText, alignment: .center, on: canvas)
        }
        let now = Date()
        for (i, day) in days.enumerated() {
            let isIn = calendar.isDate(day, equalTo: month, toGranularity: .month)
            if plain, !isIn { continue }
            let r = frame(i), size = min(r.width, r.height, 24) - 1, circle = Rect(r.x + ((r.width - size) / 2).rounded(), r.y + ((r.height - size) / 2).rounded(), size, size)
            let isToday = calendar.isDate(day, inSameDayAs: now), isChosen = selected.map { calendar.isDate(day, inSameDayAs: $0) } == true
            let much = isIn ? fullness(day) : 0
            if isToday { canvas.fill(circle, radius: size / 2, theme.accent) }
            else if isChosen { canvas.fill(circle, radius: size / 2, theme.text.opacity(0.16)) }
            else if much > 0, plain { canvas.fill(circle, radius: size / 2, theme.accent.opacity(0.1 + 0.3 * min(1, much))) }
            if isToday, isChosen { canvas.stroke(circle.insetBy(-1.5), radius: size / 2 + 1.5, width: 1, theme.accent.opacity(0.6)) }
            if much > 0, !plain { canvas.fill(Rect(circle.x + size / 2 - 1.5, circle.y + size - 4.5, 3, 3), radius: 1.5, isToday ? theme.onAccent : theme.secondaryText) }
            numbers[i].draw(DateWords.number(calendar.component(.day, from: day)), in: r, font: Font(size: plain ? 11 : 12, weight: isToday ? 600 : 400), color: isToday ? theme.onAccent : isIn ? theme.text : theme.placeholder, alignment: .center, on: canvas)
        }
        drawFocusRing(canvas)
    }

    /// A day, for the mouse and for screen readers.
    private final class Cell: View {
        private unowned let grid: MonthGrid
        private let index: Int
        init(_ grid: MonthGrid, _ index: Int) { (self.grid, self.index) = (grid, index); super.init() }
        private var day: Date { grid.days[index] }
        private var isIn: Bool { grid.calendar.isDate(day, equalTo: grid.month, toGranularity: .month) }
        override var acceptsMouse: Bool { !grid.isPlain || isIn }
        override func mouseDown(_ event: MouseEvent) {
            base?.focus(grid)
            if event.clickCount == 2, let open = grid.onOpen { open(day) } else { grid.pick(day) }
        }
        override func accessibilityPress() { grid.pick(day) }
        override var accessibility: Accessibility? {
            guard isIn else { return nil }
            var out = Accessibility(.button, label: DateWords.text(day, "EEEEdMMMMy"))
            (out.actions, out.isSelected) = ([.press], grid.selected.map { grid.calendar.isDate(day, inSameDayAs: $0) } == true)
            if grid.fullness(day) > 0 { out.description = tr("has entries") }
            return out
        }
    }
}

/// Dates in words, many of them: making a formatter takes long.
public enum DateWords {
    private static var kept: [String: DateFormatter] = [:], region: RegionSettings?
    private static var numbers: NumberFormatter?
    /// A date as the user writes it, with what `template` names ("EEEdMMM").
    public static func text(_ date: Date, _ template: String) -> String {
        check()
        if let known = kept[template] { return known.string(from: date) }
        let new = RegionSettings.format(template)
        kept[template] = new
        return new.string(from: date)
    }
    /// With the digits of the region.
    public static func number(_ n: Int) -> String {
        check()
        if numbers == nil { numbers = NumberFormatter(); numbers!.locale = region!.locale; numbers!.usesGroupingSeparator = false }
        return numbers!.string(from: n as NSNumber) ?? String(n)
    }
    private static func check() {
        let now = RegionSettings.store.settings
        if now != region { (region, kept, numbers) = (now, [:], nil) }
    }
    /// A time as short as it can be: "9 AM", "9:30 AM", "09:00".
    public static func time(_ date: Date) -> String {
        let calendar = RegionSettings.store.settings.calendar
        return uses24 || calendar.component(.minute, from: date) != 0 ? text(date, "jmm") : text(date, "j")
    }
    public static var uses24: Bool { let region = RegionSettings.store.settings; return region.uses24Hours ?? region.regionUses24Hours }
    /// "Today", "Tomorrow", "Yesterday", or the day, with its year if that is another one.
    public static func day(_ date: Date, now: Date = Date(), long: Bool = true) -> String {
        let calendar = RegionSettings.store.settings.calendar
        if calendar.isDate(date, inSameDayAs: now) { return tr("Today") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days == 1 { return tr("Tomorrow") }
        if days == -1 { return tr("Yesterday") }
        return text(date, (long ? "EEEEdMMMM" : "EEEdMMM") + (calendar.isDate(date, equalTo: now, toGranularity: .year) ? "" : "y"))
    }
}

/// A day that is typed, or chosen from a month.
public final class DateField: View {
    public private(set) var date: Date
    public var onChange: (Date) -> Void = { _ in }
    public var onEnter: (() -> Void)? { get { fields.onEnter } set { fields.onEnter = newValue } }
    private let fields: NumberFields, button: OpenButton, order: [Character]
    private weak var popover: Popover?

    public init(_ date: Date) {
        let calendar = RegionSettings.store.settings.calendar
        let format = DateFormatter.dateFormat(fromTemplate: "dMMMy", options: 0, locale: calendar.locale) ?? "d MMM y"
        var order: [Character] = []
        for c in format.lowercased().map({ $0 == "l" ? "m" : $0 }) where "dmy".contains(c) && !order.contains(c) { order.append(c) }
        if order.count < 3 { order = ["d", "m", "y"] }
        self.date = calendar.startOfDay(for: date)
        self.order = order
        let names = calendar.shortStandaloneMonthSymbols
        fields = NumberFields(order.map { c in
            switch c { case "d": .init(tr("Day"), 1...31, digits: 1); case "m": .init(tr("Month"), names); default: .init(tr("Year"), 1...9999, digits: 4) }
        }, values: Self.values(date, order, calendar))
        button = OpenButton()
        super.init()
        addSubview(fields)
        addSubview(button)
        fields.onChange = { [unowned self] _ in read() }
        button.action = { [unowned self] in open() }
    }
    private static func values(_ date: Date, _ order: [Character], _ calendar: Calendar) -> [Int] {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return order.map { $0 == "d" ? parts.day! : $0 == "m" ? parts.month! - 1 : parts.year! }
    }
    private func read() {
        let calendar = RegionSettings.store.settings.calendar
        func value(_ c: Character) -> Int { fields.values[order.firstIndex(of: c)!] }
        var parts = DateComponents()
        (parts.era, parts.year, parts.month, parts.day) = (calendar.component(.era, from: date), value("y"), value("m") + 1, 1)
        // A year is typed digit by digit: "2" and "20" are no years that anybody means.
        guard value("y") >= 100, let first = calendar.date(from: parts) else { return }
        // The 31st of a shorter month is its last day.
        let last = calendar.range(of: .day, in: .month, for: first)?.count ?? 28
        let new = calendar.startOfDay(for: calendar.date(byAdding: .day, value: min(value("d"), last) - 1, to: first) ?? first)
        guard new != date else { return }
        date = new
        onChange(new)
    }
    /// Sets it without telling `onChange`.
    public func set(_ new: Date) {
        let calendar = RegionSettings.store.settings.calendar
        date = calendar.startOfDay(for: new)
        fields.set(Self.values(date, order, calendar))
    }
    public func edit() { fields.edit() }
    private func open() {
        if let popover { return popover.close() }
        guard EventLoop.now - closed > 0.15 else { return }
        let grid = MonthGrid(date, selected: date)
        let panel = Popover(Inset(grid, Insets(10)), width: 26 * 7 + 20, beside: bounds, of: self, .below)
        grid.onPick = { [unowned self, weak panel] day in
            set(day)
            onChange(date)
            // The arrows try one day after the other.
            if Application.shared.lastEventWasMouse { panel?.close() }
        }
        grid.onOpen = { [weak panel] _ in panel?.close() }
        panel.onClose = { [weak self] in self?.closed = EventLoop.now }
        popover = panel
        panel.start(in: grid)
    }
    private var closed = 0.0
    public override func naturalSize(forWidth width: Double? = nil) -> Size { let size = fields.naturalSize(); return Size(size.width + 28, size.height) }
    public override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width
        fields.frame = Rect(rtl ? 28 : 0, 0, w - 28, bounds.height)
        button.frame = Rect(rtl ? 0 : w - 24, (bounds.height - 24) / 2, 24, 24)
    }
    public override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }

    private final class OpenButton: PressControl {
        var action: () -> Void = {}
        override func press() { action() }
        override func draw(_ canvas: Canvas) {
            canvas.draw(.calendar, in: bounds, size: 17, weight: 1.4, isPressed ? theme.text : theme.accent)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("Choose a Day")); out.actions = [.press]; return out }
    }
}

/// A time of the day that is typed.
public final class TimeField: View {
    /// Since midnight on the clock.
    public private(set) var minutes: Int
    public var onChange: (Int) -> Void = { _ in }
    public var onEnter: (() -> Void)? { get { fields.onEnter } set { fields.onEnter = newValue } }
    private let fields: NumberFields, uses24 = DateWords.uses24

    public init(_ minutes: Int) {
        self.minutes = minutes
        let names = DateFormatter()
        names.locale = RegionSettings.store.settings.locale
        fields = NumberFields(uses24 ? [.init(tr("Hour"), 0...23, after: ":"), .init(tr("Minute"), 0...59)]
            : [.init(tr("Hour"), 1...12, digits: 1, after: ":"), .init(tr("Minute"), 0...59), .init(tr("Half of the day"), [names.amSymbol, names.pmSymbol])], values: Self.values(minutes, uses24))
        super.init()
        addSubview(fields)
        fields.onChange = { [unowned self] v in
            self.minutes = (uses24 ? v[0] : v[0] % 12 + 12 * v[2]) * 60 + v[1]
            onChange(self.minutes)
        }
    }
    private static func values(_ m: Int, _ uses24: Bool) -> [Int] { uses24 ? [m / 60, m % 60] : [(m / 60 + 11) % 12 + 1, m % 60, m / 720] }
    public func set(_ new: Int) { minutes = new; fields.set(Self.values(new, uses24)) }
    public func edit() { fields.edit() }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { fields.naturalSize(forWidth: width) }
    public override func layout() { fields.frame = bounds }
    public override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }
}
