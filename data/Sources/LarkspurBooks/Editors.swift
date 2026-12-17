import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Rows on a card that say how often something takes place. There are more of
/// them for a choice of one's own.
public final class RepeatEditor {
    public private(set) var rule: Repeat?
    public var start: Moment { didSet { if start != oldValue { startChanged(oldValue) } } }
    public var onChange: () -> Void = {}
    /// The rows are others now.
    public var onRows: () -> Void = {}
    public private(set) var rows: [View] = []
    private enum Choice: Equatable { case never, rule(Repeat), custom }
    private var choices: [Choice] = [], isCustom = false
    private let main = PopUpButton([]), unit = PopUpButton([tr("days", one: "day", count: 2), tr("weeks", one: "week", count: 2), tr("months", one: "month", count: 2), tr("years", one: "year", count: 2)]), every: NumberFields, on = PopUpButton([]), ends = PopUpButton([tr("Never"), tr("On a Day"), tr("After", context: "repeat")])
    private let times: NumberFields, timesWord = Label(tr("times", context: "repeat")), until: DateField
    private var mainRow: Row!, everyRow: Row!, onRow: Row!, endRow: Row!, countRow: Row!, untilRow: Row!, daysRow: Row?
    private static let units = Repeat.Often.allCases

    public init(_ rule: Repeat?, start: Moment) {
        (self.rule, self.start) = (rule, start)
        every = NumberFields([.init(tr("Every", context: "repeat"), 1...999, digits: 1)], values: [rule?.every ?? 1])
        times = NumberFields([.init(tr("Times", context: "repeat"), 1...999, digits: 1)], values: [rule?.count ?? 10])
        until = DateField(rule?.until?.date() ?? start.date().addingTimeInterval(30 * 86400))
        mainRow = Row(tr("Repeat"), main)
        everyRow = Row(tr("Every", context: "repeat"), every, unit)
        onRow = Row(tr("On", context: "repeat"), on)
        endRow = Row(tr("Ends"), ends)
        countRow = Row(tr("Ends after"), times, timesWord)
        untilRow = Row(tr("Last day"), until)
        main.onChange = { [unowned self] i in
            switch choices[i] {
            case .never: (self.rule, isCustom) = (nil, false)
            case .rule(var new): new.until = self.rule?.until; new.count = self.rule?.count; (self.rule, isCustom) = (new, false)
            case .custom: isCustom = true; if self.rule == nil { self.rule = Repeat(.weekly) }
            }
            changed(true)
        }
        every.onChange = { [unowned self] v in self.rule?.every = v[0]; changed(false) }
        unit.onChange = { [unowned self] i in var new = Repeat(Self.units[i], every: self.rule?.every ?? 1); (new.until, new.count) = (self.rule?.until, self.rule?.count); self.rule = new; changed(true) }
        on.onChange = { [unowned self] i in choosePlace(i); changed(false) }
        ends.onChange = { [unowned self] i in
            self.rule?.until = i == 1 ? Moment(day: until.date) : nil
            self.rule?.count = i == 2 ? times.values[0] : nil
            changed(true)
        }
        times.onChange = { [unowned self] v in self.rule?.count = v[0]; changed(false) }
        until.onChange = { [unowned self] day in self.rule?.until = Moment(day: day); changed(false) }
        if let rule { isCustom = !Self.simple.contains(Self.bare(rule)) && canShow(rule) }
        update()
    }
    private static let simple = [Repeat(.daily), Repeat(.weekly), Repeat(.weekly, every: 2), Repeat(.monthly), Repeat(.yearly)]
    private static func bare(_ rule: Repeat) -> Repeat { var out = rule; (out.until, out.count, out.firstWeekday) = (nil, nil, 2); return out }
    /// Other programs know more ways than can be chosen here. Those stay as they are.
    private func canShow(_ rule: Repeat) -> Bool {
        guard rule.months.isEmpty, rule.yearDays.isEmpty, rule.weeks.isEmpty, rule.positions.isEmpty else { return false }
        switch rule.often {
        case .weekly: return rule.weekdays.allSatisfy { $0.which == 0 } && rule.days.isEmpty
        case .monthly: return rule.days.isEmpty && rule.weekdays.isEmpty || rule.weekdays.isEmpty && rule.days == [start.day] || rule.days == [-1] && rule.weekdays.isEmpty || rule.weekdays == [place(false)] || rule.weekdays == [place(true)]
        default: return rule.weekdays.isEmpty && rule.days.isEmpty
        }
    }
    /// The weekday of the beginning in its month: the second Sunday, or the last one.
    private func place(_ fromEnd: Bool) -> Repeat.Weekday { .init(Repeat(.daily).weekday(of: start), which: fromEnd ? -1 : (start.day - 1) / 7 + 1) }
    private func choosePlace(_ i: Int) {
        rule?.days = []
        rule?.weekdays = []
        switch i { case 1: rule?.weekdays = [place(false)]; case 2: rule?.weekdays = [place(true)]; case 3: rule?.days = [-1]; default: break }
    }
    private func startChanged(_ old: Moment) {
        // What followed from the beginning follows from the new one.
        let before = Repeat(.daily).weekday(of: old), now = Repeat(.daily).weekday(of: start)
        if var new = rule {
            let was = (Repeat.Weekday(before, which: (old.day - 1) / 7 + 1), Repeat.Weekday(before, which: -1))
            if new.often == .monthly, new.weekdays == [was.0] { new.weekdays = [place(false)] }
            else if new.often == .monthly, new.weekdays == [was.1] { new.weekdays = [place(true)] }
            else if new.often == .weekly, new.weekdays == [.init(before)] { new.weekdays = [.init(now)] }
            else if new.often == .monthly, new.days == [old.day] { new.days = [start.day] }
            rule = new
        }
        daysRow = nil
        update()
        onRows()
    }
    private func changed(_ others: Bool) { update(); onChange(); if others { onRows() } }
    private func update() {
        choices = [.never] + Self.simple.map(Choice.rule)
        var titles = [tr("Never"), tr("Every Day"), tr("Every Week"), tr("Every 2 Weeks"), tr("Every Month"), tr("Every Year")], chosen = 0
        if let rule, !isCustom {
            if let i = Self.simple.firstIndex(of: Self.bare(rule)) { chosen = i + 1 } else { choices.append(.rule(rule)); titles.append(rule.words(from: start)); chosen = titles.count - 1 }
        }
        choices.append(.custom)
        titles.append(tr("Custom…"))
        if isCustom { chosen = titles.count - 1; titles[chosen] = tr("Custom") }
        (main.choices, main.selected) = (titles, chosen)
        mainRow.setNote(isCustom ? rule?.words(from: start) ?? "" : "")
        rows = [mainRow]
        guard let rule else { return }
        if isCustom {
            every.set([rule.every])
            unit.choices = [tr("days", one: "day", count: rule.every), tr("weeks", one: "week", count: rule.every), tr("months", one: "month", count: rule.every), tr("years", one: "year", count: rule.every)]
            unit.selected = Self.units.firstIndex(of: rule.often)!
            rows.append(everyRow)
            if rule.often == .weekly {
                if daysRow == nil {
                    let calendar = RegionSettings.store.settings.calendar, own = Repeat(.daily).weekday(of: start)
                    let days = DayPicker(rule.weekdays.isEmpty ? [own] : Set(rule.weekdays.map(\.day)), calendar) { [unowned self] new in
                        self.rule?.weekdays = new == [own] || new.isEmpty ? [] : new.sorted().map { .init($0) }
                        self.rule?.firstWeekday = calendar.firstWeekday
                        changed(false)
                    }
                    daysRow = Row(tr("On", context: "repeat"), days)
                }
                rows.append(daysRow!)
            } else { daysRow = nil }
            if rule.often == .monthly {
                let name = RegionSettings.store.settings.calendar.standaloneWeekdaySymbols[place(false).day - 1]
                let which = Repeat.place(place(false).which)
                on.choices = [tr("Day \(start.day)", context: "month"), tr("The \(which) \(name)", context: "month"), tr("The last \(name)", context: "month"), tr("The last day", context: "month")]
                on.selected = rule.days == [-1] ? 3 : rule.weekdays.isEmpty ? 0 : rule.weekdays == [place(false)] ? 1 : 2
                rows.append(onRow)
            }
        } else { daysRow = nil }
        ends.selected = rule.until != nil ? 1 : rule.count != nil ? 2 : 0
        rows.append(endRow)
        if let date = rule.until { until.set(date.date()); rows.append(untilRow) }
        if let count = rule.count { times.set([count]); timesWord.text = count == 1 ? "time" : "times"; rows.append(countRow) }
    }
}

/// Rows for alerts: one more than there are, up to a few.
public final class AlertEditor {
    public private(set) var alerts: [Component.Alert]
    public var isDay: Bool { didSet { if isDay != oldValue { alerts = alerts.isEmpty || isEarly ? [] : [Component.Alert.choices(isDay: isDay)[0]]; update(); onRows() } } }
    public var onChange: () -> Void = {}, onRows: () -> Void = {}
    public private(set) var rows: [View] = []
    private let titles: [String], most: Int, isEarly: Bool
    private var buttons: [PopUpButton] = [], all: [Row] = []
    /// `isEarly`: what is at the time itself needs no alert, so only those before it are offered.
    public init(_ alerts: [Component.Alert], isDay: Bool, titles: [String] = [tr("Alert", context: "event"), tr("Second alert"), tr("Third alert")], isEarly: Bool = false) {
        (self.alerts, self.isDay, self.titles, most, self.isEarly) = (alerts, isDay, titles, titles.count, isEarly)
        for i in 0..<max(most, alerts.count) {
            let button = PopUpButton([])
            button.onChange = { [unowned self] n in choose(i, n) }
            buttons.append(button)
            all.append(Row(i < most ? titles[i] : tr("Alert"), button))
        }
        update()
    }
    private func choices(_ i: Int) -> [Component.Alert] {
        var out = Component.Alert.choices(isDay: isDay)
        if isEarly { out.removeFirst() }
        if i < alerts.count, !out.contains(alerts[i]) { out.append(alerts[i]) }
        return out
    }
    private func choose(_ i: Int, _ n: Int) {
        let all = choices(i), count = rows.count
        if n == 0 { if i < alerts.count { alerts.remove(at: i) } } else if i < alerts.count { alerts[i] = all[n - 1] } else { alerts.append(all[n - 1]) }
        update()
        onChange()
        if rows.count != count { onRows() }
    }
    private func update() {
        let count = min(all.count, max(1, alerts.count + (alerts.count < most ? 1 : 0)))
        rows = Array(all[..<count])
        for i in 0..<count {
            let some = choices(i)
            buttons[i].choices = [tr("None")] + some.map { $0.words(isDay: isDay) }
            buttons[i].selected = i < alerts.count ? some.firstIndex(of: alerts[i])! + 1 : 0
        }
    }
}

/// Dots to choose a colour from.
public final class ColorPicker: View {
    /// Set from outside, it chooses the dot of that colour, if there is one.
    public var color: String { didSet { color = color.uppercased(); let c = Color(color); for (dot, one) in zip(dots, shades) { dot.isOn = Color(one) == c } } }
    private var dots: [Dot] = [], shades: [String] = []
    public init(_ color: String, _ onChange: @escaping (String) -> Void = { _ in }) {
        self.color = color.uppercased()
        super.init()
        var all = BookInfo.colors
        let own = Color(color)
        if let own, !all.contains(where: { Color($0.color) == own }) { all.append((tr("Own Color"), color)) }
        shades = all.map(\.color)
        dots = all.map { one in Dot(one.name, Color(one.color)!, Color(one.color) == own) { [unowned self] dot in
            self.color = one.color
            for other in dots { other.isOn = other === dot }
            onChange(one.color)
        } }
        dots.forEach(addSubview)
    }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(Double(dots.count) * 24 - 2, 24) }
    public override func layout() { for (i, dot) in dots.enumerated() { dot.frame = Rect(Double(Theme.isRightToLeft ? dots.count - 1 - i : i) * 24, (bounds.height - 22) / 2, 22, 22) } }
    public override var accessibility: Accessibility? { Accessibility(.radioGroup, label: tr("Color")) }
    private final class Dot: PressControl {
        private let name: String, color: Color, action: (Dot) -> Void
        var isOn: Bool { didSet { if isOn != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
        init(_ name: String, _ color: Color, _ isOn: Bool, _ action: @escaping (Dot) -> Void) { (self.name, self.color, self.isOn, self.action) = (name, color, isOn, action); super.init() }
        override func press() { action(self) }
        override var ringRadius: Double { 11 }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds.insetBy(2), radius: 9, pressed(color))
            if isOn { canvas.fill(bounds.insetBy(7.5), radius: 3.5, Color(1, 1, 1)) }
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? { var out = Accessibility(.radioButton, label: name); (out.toggle, out.actions) = (isOn ? .on : .off, [.press]); return out }
    }
}

/// Text in a field with several lines.
public final class Boxed: View {
    private let inner: ScrollView, height: Double
    public init(_ inner: ScrollView, height: Double = 64) { (self.inner, self.height) = (inner, height); super.init(); addSubview(inner); inner.background = { _ in Color(0, 0, 0, 0) } }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, height) }
    public override func layout() { inner.frame = bounds.insetBy(1) }
    public override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 7, theme.fieldBackground)
        canvas.stroke(bounds, radius: 7, width: 1, theme.fieldBorder)
    }
}
public final class ColorDot: View {
    private let color: () -> Color
    public init(_ color: @escaping () -> Color) { self.color = color; super.init(); isAccessibilityHidden = true }
    public override func naturalSize(forWidth width: Double? = nil) -> Size { Size(11, 24) }
    public override func draw(_ canvas: Canvas) { canvas.fill(Rect(0, (bounds.height - 11) / 2, 11, 11), radius: 5.5, color()) }
}

/// Makes a calendar, a list or an address book, or changes its name and colour.
public enum BookSheet {
    public static func show(_ kind: BookInfo.Kind, _ old: BookInfo? = nil, on window: Window, _ done: @escaping (BookInfo) -> Void = { _ in }) {
        let title = kind == .events ? tr("New Calendar") : kind == .tasks ? tr("New List") : tr("New Address Book")
        let name = TextField(old?.name ?? "", placeholder: tr("Name")), colors = ColorPicker(old?.color ?? BookInfo.colors[Books.shared.books(kind).count % BookInfo.colors.count].color)
        let accounts = AccountSettings.store.settings.accounts.filter { kind == .people ? $0.contacts != nil : $0.calendars != nil }
        let place = PopUpButton([tr("This Computer")] + accounts.map(\.name))
        name.accessibilityLabel = tr("Name")
        place.accessibilityLabel = tr("Keep it on")
        var rows: [View] = [name]
        if kind != .people { rows.append(Stack(.horizontal, [Spacer(), colors, Spacer()])) }
        if old == nil, !accounts.isEmpty { rows.append(place) }
        let alert = Alert(old == nil ? title : tr("Change “\(old!.name)”"))
        alert.extra = Stack(.vertical, spacing: 12, alignment: .fill, rows)
        let save = {
            let text = name.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            var info = old ?? BookInfo(text, [kind])
            (info.name, info.color) = (String(text.prefix(200)), colors.color)
            if old == nil {
                info.order = (Books.shared.books(kind).map(\.info.order).max() ?? 0) + 1
                if place.selected > 0 { info.account = accounts[place.selected - 1].id }
            }
            Books.shared.save(info)
            done(info)
        }
        alert.button(old == nil ? tr("Create") : tr("Save")) { save() }.button(tr("Cancel"), role: .cancel)
        name.onChange = { [weak alert] text in alert?.setReady(!text.allSatisfy(\.isWhitespace)) }
        alert.show(on: window)
        alert.setReady(old != nil)
    }
    public static func delete(_ info: BookInfo, _ kind: BookInfo.Kind, on window: Window) {
        let count = Books.shared[info.id]?.items.count ?? 0
        let what = count == 0 ? tr("There is nothing in it.")
            : kind == .events ? tr("The \(count) events in it are deleted, too.", one: "The event in it is deleted, too.", count: count)
            : kind == .tasks ? tr("The \(count) reminders in it are deleted, too.", one: "The reminder in it is deleted, too.", count: count)
            : tr("The \(count) contacts in it are deleted, too.", one: "The contact in it is deleted, too.", count: count)
        let place = info.subscription != nil ? tr("It stays where it comes from, and you can subscribe again.")
            : what + (info.account != nil ? " " + tr("It goes away on the server and on your other devices.") : "") + " " + tr("This can’t be undone.")
        Alert(info.subscription != nil ? tr("Unsubscribe from “\(info.name)”?") : tr("Delete “\(info.name)”?"), message: place, style: .warning)
            .button(info.subscription != nil ? tr("Unsubscribe") : tr("Delete"), role: .destructive) { Books.shared.delete(info) }
            .button(tr("Cancel"), role: .cancel).show(on: window)
    }
}
