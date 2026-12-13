import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The day, the month and everything that apps had to say.
final class NoticeList: View {
    static let width = 372.0
    private let notifications = Notifications.shared
    private let day = Label("", font: Font(size: 20, weight: 700)), focus = RoundButton(.moon, "Do Not Disturb")
    private let calendar = MonthView(), list = List(), scroller: ScrollView
    private let scale: Double
    private var timer: EventLoop.Timer?
    /// Someone wants to type an answer.
    var onReply: (TextField) -> Void { get { list.onReply } set { list.onReply = newValue } }

    init(scale: Double) {
        self.scale = scale
        scroller = ScrollView(list)
        super.init()
        day.isHeading = true
        for view in [day, focus, calendar, scroller] as [View] { addSubview(view) }
        focus.action = { [unowned self] in notifications.focusMenu.open(below: focus) }
        list.scale = scale
        refresh()
        tick()
    }
    func close() { timer?.cancel() }

    private func tick() {
        let format = DateFormatter()
        format.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        day.text = format.string(from: Date())
        calendar.update()
        list.tick()
        timer = Application.shared.loop.schedule(after: 30) { [weak self] in self?.tick() }
    }
    func refresh() {
        focus.isOn = notifications.isFocused
        list.show(notifications.notices)
        setNeedsLayout()
    }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft
        func place(_ x: Double, _ y: Double, _ width: Double, _ h: Double) -> Rect { Rect(rtl ? w - x - width : x, y, width, h) }
        day.frame = place(18, 14, w - 76, 30)
        focus.frame = place(w - 48, 14, 30, 30)
        calendar.frame = Rect(14, 54, w - 28, calendar.height)
        let top = calendar.frame.y + calendar.frame.height + 8
        scroller.frame = Rect(0, top, w, max(0, bounds.height - top))
    }

    private final class List: View {
        var scale = 2.0, onReply: (TextField) -> Void = { _ in }
        private struct Group { var app: String, heading: Heading, cards: [NoticeCard], more: More? }
        private var groups: [Group] = [], open: Set<String> = []
        private let none = Label("No Notifications", font: Font(size: 14), isSecondary: true, alignment: .center), all = TextButton("Clear All")
        private static let few = 3

        override init(frame: Rect = Rect(0, 0, 0, 0)) {
            super.init(frame: frame)
            addSubview(none)
            addSubview(all)
            all.action = { Notifications.shared.dismissAll() }
        }

        func show(_ notices: [Notice]) {
            var old: [ObjectIdentifier: NoticeCard] = [:]
            for group in groups {
                for card in group.cards { old[ObjectIdentifier(card.notice)] = card }
                group.heading.removeFromSuperview()
                group.more?.removeFromSuperview()
            }
            var order: [String] = [], byApp: [String: [Notice]] = [:]
            for notice in notices {
                if byApp[notice.app] == nil { order.append(notice.app) }
                byApp[notice.app, default: []].append(notice)
            }
            var kept: Set<ObjectIdentifier> = []
            groups = order.map { app in
                let theirs = byApp[app]!, isOpen = open.contains(app) || theirs.count <= Self.few + 1
                let cards = theirs.prefix(isOpen ? .max : Self.few).map { notice -> NoticeCard in
                    let id = ObjectIdentifier(notice)
                    kept.insert(id)
                    if let card = old[id] { card.update(notice); return card }
                    let card = NoticeCard(notice, isBanner: false, scale: scale)
                    card.onDismiss = { Notifications.shared.dismiss(notice) }
                    card.onReply = { [unowned self] in onReply($0) }
                    card.onResize = { [weak self] in self?.setNeedsLayout() }
                    addSubview(card)
                    return card
                }
                let heading = Heading(theirs[0], scale)
                addSubview(heading)
                var more: More?
                if !isOpen {
                    more = More("\(theirs.count - Self.few) more") { [unowned self] in open.insert(app); show(Notifications.shared.notices) }
                    addSubview(more!)
                }
                return Group(app: app, heading: heading, cards: cards, more: more)
            }
            for (id, card) in old where !kept.contains(id) { card.removeFromSuperview() }
            open = open.filter { byApp[$0] != nil }
            // As they are read out and reached with the Tab key.
            arrangeSubviews([none] + groups.flatMap { [$0.heading] + $0.cards + ($0.more.map { [$0] } ?? []) } + [all])
            none.isHidden = !notices.isEmpty
            all.isHidden = notices.count < 2
            setNeedsLayout()
            setNeedsDisplay()
        }
        func tick() { for group in groups { group.cards.forEach { $0.tick() } } }

        private func place(_ width: Double, _ put: (View, Rect) -> Void) -> Double {
            if groups.isEmpty { put(none, Rect(0, 24, width, 24)); return 72 }
            var y = 4.0
            for group in groups {
                put(group.heading, Rect(14, y, width - 28, 30))
                y += 30
                for card in group.cards {
                    let h = card.naturalSize(forWidth: width - 28 + 2 * NoticeCard.margin).height
                    put(card, Rect(14 - NoticeCard.margin, y - NoticeCard.margin, width - 28 + 2 * NoticeCard.margin, h))
                    y += h - 2 * NoticeCard.margin + 8
                }
                if let more = group.more { put(more, Rect(14, y, width - 28, 28)); y += 34 }
                y += 6
            }
            if !all.isHidden { put(all, Rect((width - 120) / 2, y + 4, 120, 26)); y += 38 }
            return y + 8
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { let width = width ?? 360; return Size(width, place(width) { _, _ in }) }
        override func layout() { _ = place(bounds.width) { $0.frame = $1 } }
        override var accessibility: Accessibility? { Accessibility(.list, label: "Notifications") }
    }

    /// The name of an app, with a button for all it said.
    private final class Heading: View {
        private let name: Label, clear = TextButton("Clear"), menuOf: () -> Menu
        init(_ notice: Notice, _ scale: Double) {
            name = Label(notice.appName, font: Font(size: 13, weight: 600), isSecondary: true)
            menuOf = { Notifications.shared.menu(for: notice) }
            super.init()
            name.isHeading = true
            addSubview(name)
            addSubview(clear)
            clear.accessibilityLabel = "Clear \(notice.appName)"
            let app = notice.app
            clear.action = { Notifications.shared.dismissAll(of: app) }
        }
        override func menu(for event: MouseEvent) -> Menu? { menuOf() }
        override func layout() {
            let w = clear.naturalSize().width, rtl = Theme.isRightToLeft
            name.frame = Rect(rtl ? w + 8 : 6, 0, bounds.width - w - 14, bounds.height)
            clear.frame = Rect(rtl ? 0 : bounds.width - w, 3, w, bounds.height - 6)
        }
    }
    private final class More: PressControl {
        private let title: String, action: () -> Void
        private var cache = CachedText()
        init(_ title: String, _ action: @escaping () -> Void) { (self.title, self.action) = (title, action); super.init() }
        override func press() { action() }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: 10, theme.text.opacity(isPressed ? 0.12 : 0.045))
            cache.draw(title, in: bounds, font: Font(size: 12.5, weight: 500), color: theme.secondaryText, alignment: .center, on: canvas)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: title)
            out.actions = [.press]
            return out
        }
    }
}

/// Words that can be pressed.
final class TextButton: PressControl {
    private let title: String
    var action: () -> Void = {}
    private var cache = CachedText(), isLit = false
    private static let font = Font(size: 12.5, weight: 500)
    init(_ title: String) { self.title = title; super.init() }
    override func press() { action() }
    override func mouseInside(_ isInside: Bool) { isLit = isInside; setNeedsDisplay() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(title, font: Self.font, color: theme.text).width.rounded(.up) + 20, 24) }
    override func draw(_ canvas: Canvas) {
        if isLit || isPressed { canvas.fill(bounds, radius: 7, theme.text.opacity(isPressed ? 0.16 : 0.08)) }
        cache.draw(title, in: bounds, font: Self.font, color: theme.secondaryText, alignment: .center, on: canvas)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: accessibilityLabel ?? title)
        out.actions = [.press]
        return out
    }
}

/// A round button with a drawing, which can be on.
final class RoundButton: PressControl {
    var symbol: Symbol { didSet { if symbol != oldValue { setNeedsDisplay() } } }
    private let title: String
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
    var action: () -> Void = {}
    /// Without a circle behind it until the mouse is there.
    private let isPlain: Bool
    private var isLit = false
    init(_ symbol: Symbol, _ title: String, isPlain: Bool = false) { (self.symbol, self.title, self.isPlain) = (symbol, title, isPlain); super.init() }
    override var ringRadius: Double { bounds.height / 2 }
    override func press() { action() }
    override func mouseInside(_ isInside: Bool) { isLit = isInside; setNeedsDisplay() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(30, 30) }
    override func draw(_ canvas: Canvas) {
        let quiet = isPlain && !isLit ? 0.0 : 0.11
        canvas.fill(bounds, radius: bounds.height / 2, pressed(isOn ? theme.accent : theme.text.opacity(isPressed ? 0.2 : quiet)))
        let color = isOn ? theme.onAccent : theme.text
        canvas.draw(symbol, in: bounds, size: bounds.height * 0.6, weight: 1.5, isEnabled ? color : color.opacity(0.35))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: accessibilityLabel ?? title)
        out.isEnabled = isEnabled
        out.actions = [.press]
        if !isPlain { out.toggle = isOn ? .on : .off }
        return out
    }
}

/// The days of a month.
final class MonthView: View {
    private var shown = DateComponents(), today = DateComponents()
    private let title = Label("", font: Font(size: 13, weight: 600)), back = RoundButton(.back, "Previous Month", isPlain: true), forward = RoundButton(.forward, "Next Month", isPlain: true)
    private var cells: [[String]] = [], marked: (Int, Int)?, names: [String] = []
    private var cache: [CachedText] = Array(repeating: CachedText(), count: 49)
    private static let row = 24.0

    init() {
        super.init()
        for view in [title, back, forward] as [View] { addSubview(view) }
        back.action = { [unowned self] in step(-1) }
        forward.action = { [unowned self] in step(1) }
        update()
    }
    var height: Double { 34 + 22 + Double(cells.count) * Self.row + 8 }

    /// The day may have changed.
    func update() {
        let calendar = Calendar.current, now = calendar.dateComponents([.year, .month, .day], from: Date())
        guard now != today else { return }
        // Whoever looks at another month goes on doing so.
        if shown.year == nil || (shown.year, shown.month) == (today.year, today.month) { shown = DateComponents(year: now.year, month: now.month) }
        today = now
        fill()
    }
    private func step(_ by: Int) {
        guard let start = Calendar.current.date(from: shown), let next = Calendar.current.date(byAdding: .month, value: by, to: start) else { return }
        shown = Calendar.current.dateComponents([.year, .month], from: next)
        fill()
    }
    private func fill() {
        let calendar = Calendar.current
        guard let start = calendar.date(from: shown), let days = calendar.range(of: .day, in: .month, for: start) else { return }
        let format = DateFormatter()
        format.setLocalizedDateFormatFromTemplate("LLLLyyyy")
        title.text = format.string(from: start)
        // Weeks begin on another day in other countries.
        let first = calendar.firstWeekday - 1, lead = (calendar.component(.weekday, from: start) - 1 - first + 7) % 7
        let letters = format.veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        names = (0..<7).map { letters[($0 + first) % 7] }
        cells = []
        marked = nil
        let isNow = (shown.year, shown.month) == (today.year, today.month)
        for day in days {
            let place = lead + day - days.lowerBound
            if place / 7 >= cells.count { cells.append(Array(repeating: "", count: 7)) }
            cells[place / 7][place % 7] = String(day)
            if isNow, day == today.day { marked = (place / 7, place % 7) }
        }
        setNeedsLayout()
        setNeedsDisplay()
    }
    override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width
        title.frame = Rect(rtl ? 70 : 14, 5, w - 84, 26)
        back.frame = Rect(rtl ? 36 : w - 62, 5, 26, 26)
        forward.frame = Rect(rtl ? 8 : w - 34, 5, 26, 26)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 14, theme.text.opacity(0.055))
        let cell = (bounds.width - 16) / 7
        func place(_ row: Double, _ column: Int, _ h: Double) -> Rect { Rect(8 + Double(Theme.isRightToLeft ? 6 - column : column) * cell, row, cell, h) }
        for (i, name) in names.enumerated() { cache[i].draw(name, in: place(34, i, 20), font: Font(size: 11, weight: 600), color: theme.secondaryText, alignment: .center, on: canvas) }
        for (i, week) in cells.enumerated() {
            for (j, day) in week.enumerated() where !day.isEmpty {
                let r = place(56 + Double(i) * Self.row, j, Self.row), isToday = marked.map { $0 == (i, j) } ?? false
                if isToday { canvas.fill(Rect(r.x + (cell - 22) / 2, r.y + 1, 22, 22), radius: 11, theme.accent) }
                cache[7 + i * 7 + j].draw(day, in: r, font: Font(size: 12.5, weight: isToday ? 600 : 400), color: isToday ? theme.onAccent : theme.text, alignment: .center, on: canvas)
            }
        }
    }
}
