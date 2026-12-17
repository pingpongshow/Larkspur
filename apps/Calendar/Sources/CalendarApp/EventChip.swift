import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What the chips ask of the view that they are in.
protocol ChipOwner: View {
    func chipMoved(_ chip: EventChip, to p: Point)
    func chipDropped(_ chip: EventChip)
    /// A part of an event that goes on elsewhere is found under this day.
    var controller: CalendarWindow! { get }
}

/// An event, as a bar, a line of text, or a block that is as high as it is long.
final class EventChip: Control {
    enum Style { case bar, line, block }
    enum Grip { case all, top, bottom }
    var event: Shown { didSet { if event != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    var style: Style { didSet { if style != oldValue { setNeedsDisplay() } } }
    /// It goes on in the week before or after this one.
    var goesOn = (before: false, after: false) { didSet { if goesOn != oldValue { setNeedsDisplay() } } }
    weak var owner: ChipOwner?
    fileprivate var texts = [CachedText(), CachedText()], layout: TextLayout?, layoutKey = ""
    private var start: Point?, isMoving = false
    private(set) var grip = Grip.all
    /// Where on it the mouse took it.
    private(set) var grabbed = Point(0, 0)

    init(_ event: Shown, _ style: Style, _ owner: ChipOwner) { (self.event, self.style, self.owner) = (event, style, owner); super.init() }
    private var isSelected: Bool { owner?.controller.selection == event.key }
    private var canMove: Bool { !Agenda.shared.isFixed(event.book) }
    func selectionChanged() { setNeedsDisplay(); accessibilityChanged() }

    // MARK: Mouse and keys

    override var ringRadius: Double { 4 }
    override var cursor: CursorShape { near(hover) == .all ? .arrow : .resizeVertical }
    private var hover = Point(0, 100)
    private func near(_ p: Point) -> Grip {
        guard style == .block, canMove, bounds.height >= 18 else { return .all }
        return p.y < 4 && !goesOn.before ? .top : p.y > bounds.height - 6 && !goesOn.after ? .bottom : .all
    }
    override func mouseMoved(_ event: MouseEvent) { let old = near(hover); hover = event.location; if near(hover) != old { cursorChanged() } }
    /// The round box of a reminder, which ticks it off.
    var reminderBox: Rect? {
        guard event.isReminder else { return nil }
        let rtl = Theme.isRightToLeft, size = 11.0, w = bounds.width
        switch style {
        case .bar, .line: return Rect(rtl ? w - 4 - size : 4, ((bounds.height - size) / 2).rounded(), size, size)
        case .block: return Rect(rtl ? w - 6 - size : 6, min(4, ((bounds.height - size) / 2).rounded()), size, size)
        }
    }
    override func mouseDown(_ event: MouseEvent) {
        if let circle = reminderBox, circle.insetBy(-4).contains(event.location), event.clickCount == 1, !Agenda.shared.isFixed(self.event.book) {
            start = nil
            return ReminderEdits.toggle(self.event)
        }
        (start, isMoving, grip, grabbed) = (event.location, false, near(event.location), event.location)
        owner?.controller.select(self.event.key)
        base?.focus(self)
        if event.clickCount == 2 { start = nil; owner?.controller.open(self.event) }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let start, canMove else { return }
        if !isMoving, abs(event.location.x - start.x) + abs(event.location.y - start.y) < 5 { return }
        isMoving = true
        owner?.chipMoved(self, to: convertToWindow(event.location))
    }
    override func mouseUp(_ event: MouseEvent) {
        start = nil
        if isMoving { isMoving = false; owner?.chipDropped(self) }
    }
    override func menu(for event: MouseEvent) -> Menu? {
        owner?.controller.select(self.event.key)
        return owner?.controller.menu(of: self.event)
    }
    override func focusChanged() { super.focusChanged(); if isFocused { owner?.controller.select(event.key) } }
    override func focusedByKeyboard() { scrollToVisible() }
    override func accessibilityPress() { owner?.controller.select(event.key); owner?.controller.open(event) }
    override var accessibility: Accessibility? {
        let book = event.book == Agenda.birthdays ? tr("Birthdays") : Books.shared[event.book]?.info.name ?? ""
        var out = Accessibility(.button, label: ([event.name, event.isDone ? tr("Completed", context: "state") : "", event.when, event.place.components(separatedBy: "\n")[0], book].filter { !$0.isEmpty }).joined(separator: ", "))
        (out.actions, out.isSelected) = ([.press], isSelected)
        return out
    }

    // MARK: Drawing

    override func draw(_ canvas: Canvas) {
        let tint = Agenda.shared.tint(event.book), isOn = isSelected, isDark = Theme.appearance == .dark, rtl = Theme.isRightToLeft
        let isDraft = Agenda.shared.draft?.key == event.key
        let color = isOn ? Color(1, 1, 1) : tint.strong, w = bounds.width, h = bounds.height
        let back = isOn ? tint.mixed(with: Color(0, 0, 0), isDark ? 0.2 : 0.06) : theme.fieldBackground.mixed(with: tint, isDark ? 0.34 : 0.2)
        let faint = event.isCancelled || event.isDone ? 0.5 : 1.0
        if event.isReminder { return drawReminder(canvas, tint: tint, isOn: isOn, faint: faint) }
        switch style {
        case .bar:
            // The end that goes on is cut off straight, at the edge of the row.
            let (left, right) = rtl ? (goesOn.after, goesOn.before) : (goesOn.before, goesOn.after)
            canvas.clipped(to: Rect(0, 0, w, h)) { canvas.fill(Rect(left ? -8 : 0, 0, w + (left ? 8 : 0) + (right ? 8 : 0), h), radius: 4, back.opacity(faint)) }
            texts[0].draw(event.name, in: Rect(6, 0, w - 10, h), font: Font(size: 11.5, weight: 500), color: color.opacity(faint), on: canvas)
        case .line:
            if isOn { canvas.fill(bounds, radius: 4, back) }
            let x = rtl ? w - 6 : 3.0
            canvas.fill(Rect(x, 3, 3, h - 6), radius: 1.5, isOn ? color : tint.opacity(faint))
            let time = DateWords.time(event.occurrence.start), room = TextLayout(time, font: Font(size: 10.5), color: color).width.rounded(.up) + 4
            let shows = w > room + 56
            texts[0].draw(event.name, in: Rect(rtl ? (shows ? room + 2 : 2) : 10, 0, w - 12 - (shows ? room : 0), h), font: Font(size: 11.5), color: (isOn ? color : theme.text).opacity(faint), on: canvas)
            if shows { texts[1].draw(time, in: Rect(rtl ? 2 : w - room, 0, room - 2, h), font: Font(size: 10.5), color: isOn ? color : theme.secondaryText, alignment: .trailing, on: canvas) }
        case .block:
            canvas.fill(bounds, radius: 5, back.opacity(faint))
            canvas.stroke(bounds, radius: 5, width: 1, theme.fieldBackground.opacity(isOn ? 0 : 0.9))
            canvas.fill(Rect(rtl ? w - 5.5 : 2.5, 3, 3, h - 6), radius: 1.5, isOn ? color.opacity(0.7) : tint.opacity(faint))
            let x = rtl ? 5.0 : 9.0, room = w - 13
            guard room > 8 else { return }
            if h < 28 {
                let text = event.name + (room > 90 ? ", " + DateWords.time(event.occurrence.start) : "")
                texts[0].draw(text, in: Rect(x, 0, room, h), font: Font(size: min(11.5, h - 3), weight: 600), color: color.opacity(faint), on: canvas)
                return
            }
            // The time comes first to go if there is too little room, then the place.
            let lines = max(1, Int((h - (h >= 44 ? 22 : 6)) / 15)), key = "\(event.name)|\(room)|\(lines)|\(isOn)|\(isDark)|\(event.book)|\(faint)"
            if key != layoutKey { (layoutKey, layout) = (key, TextLayout(event.name, font: Font(size: 11.5, weight: 600), color: color.opacity(faint), maxLines: lines, maxWidth: room)) }
            canvas.draw(layout!, at: Point(x, 4))
            var y = 4 + layout!.height
            for text in [DateWords.time(event.occurrence.start) + (isDraft ? " – " + DateWords.time(event.occurrence.end) : ""), event.place.components(separatedBy: "\n")[0]] where !text.isEmpty && y + 15 <= h {
                TextRow.draw(text, in: Rect(x, y, room, 15), color.opacity(0.85 * faint), canvas)
                y += 15
            }
        }
        drawFocusRing(canvas)
    }
}

extension EventChip {
    /// A reminder: its round box and its title, and its time where there is room.
    fileprivate func drawReminder(_ canvas: Canvas, tint: Color, isOn: Bool, faint: Double) {
        let rtl = Theme.isRightToLeft, w = bounds.width, h = bounds.height, isDark = Theme.appearance == .dark
        let color = isOn ? Color(1, 1, 1) : theme.text
        if isOn { canvas.fill(bounds, radius: 4, tint.mixed(with: Color(0, 0, 0), isDark ? 0.2 : 0.06)) } else if style != .line { canvas.fill(bounds, radius: 4, theme.fieldBackground.mixed(with: tint, isDark ? 0.2 : 0.1)) }
        guard let circle = reminderBox else { return }
        canvas.reminderCircle(in: circle, isOn ? Color(1, 1, 1) : tint, isDone: event.isDone, on: isOn ? tint : theme.fieldBackground)
        let x = rtl ? 4.0 : circle.x + circle.width + 5, room = w - circle.width - 13
        guard room > 6 else { return drawFocusRing(canvas) }
        let time = event.isDay ? "" : DateWords.time(event.occurrence.start), size = style == .block ? min(11.5, max(9, h - 4)) : 11.5
        let timeRoom = time.isEmpty || style == .bar ? 0 : TextLayout(time, font: Font(size: 10.5), color: color).width.rounded(.up) + 4
        let shows = timeRoom > 0 && room > timeRoom + 50
        let line = Rect(x + (rtl && shows ? timeRoom : 0), style == .block ? max(0, circle.y + circle.height / 2 - 8) : 0, room - (shows ? timeRoom : 0), style == .block ? 16 : h)
        texts[0].draw(event.name, in: line, font: Font(size: size, weight: style == .line ? 400 : 500), color: color.opacity(faint), on: canvas)
        if shows { texts[1].draw(time, in: Rect(rtl ? 2 : w - timeRoom, line.y, timeRoom - 2, line.height), font: Font(size: 10.5), color: isOn ? color : theme.secondaryText, alignment: .trailing, on: canvas) }
        drawFocusRing(canvas)
    }
}

/// Small words that change too seldom to keep their layout for each view.
enum TextRow {
    private static var kept: [String: TextLayout] = [:]
    static func draw(_ text: String, in r: Rect, _ color: Color, size: Double = 10.5, weight: Int = 400, alignment: TextAlignment = .leading, _ canvas: Canvas) {
        let key = "\(text)|\(r.width)|\(color)|\(size)|\(weight)|\(alignment)"
        let layout = kept[key] ?? TextLayout(control: text, font: Font(size: size, weight: weight), color: color, alignment: alignment, maxWidth: r.width)
        if kept.count > 2000 { kept = [:] }
        kept[key] = layout
        canvas.draw(layout, at: Point(r.x, r.y + (r.height - layout.height) / 2))
    }
}

/// A place between weeks or days that goes on without an end.
struct Pager {
    private(set) var spring: Spring
    private var last = 0.0, speed = 0.0, wheel = 0.0
    private(set) var isHeld = false
    init(_ value: Double) { spring = Spring(value, response: 0.36, damping: 1) }
    var value: Double { spring.value }
    var target: Double { spring.target }
    mutating func jump(to value: Double) { spring = Spring(value, response: 0.36, damping: 1) }
    mutating func go(to value: Double) { isHeld = false; if Theme.reducesMotion { jump(to: value) } else { spring.target = value } }
    /// Fingers move it. Lifted, it goes on to a multiple of `step`, counted from `origin`.
    mutating func drag(_ by: Double, at time: Double) {
        let dt = max(0.001, min(0.1, time - last))
        speed = isHeld ? speed * 0.6 + by / dt * 0.4 : 0
        (isHeld, last) = (true, time)
        spring = Spring(spring.value + by, response: 0.36, damping: 1)
    }
    mutating func release(step: Double = 1, origin: Double = 0, at time: Double) {
        guard isHeld else { return }
        isHeld = false
        let reach = time - last > 0.1 ? 0 : max(-step, min(step, speed * 0.18))
        go(to: ((spring.value + reach - origin) / step).rounded() * step + origin)
    }
    /// Returns how many whole steps the wheel has made.
    mutating func turn(_ clicks: Double) -> Int { wheel += clicks; let whole = Int(wheel.rounded(.towardZero)); wheel -= Double(whole); return whole }
    mutating func advance(by dt: Double) { if !isHeld { spring.advance(by: dt) } }
    var isMoving: Bool { isHeld || !spring.isSettled }
}
