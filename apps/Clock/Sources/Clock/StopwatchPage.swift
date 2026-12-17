import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The time large, in figures or on a dial, the laps below it, and the buttons at the bottom.
final class StopwatchPage: View, ClockPage {
    private let digits = StopwatchDigits(), dial = StopwatchDial(), heading = LapHeading(), rows = Stack(.vertical, spacing: 0, alignment: .fill), scroller: ScrollView
    private var start: PillButton!, lap: PillButton!
    private var laps: [LapRow] = []

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(rows)
        super.init(frame: frame)
        start = PillButton(tr("Start"), color: Colors.go) { Self.toggle() }
        lap = PillButton(tr("Lap")) { Self.lapOrReset() }
        rows.accessibilityLabel = tr("Laps")
        [digits, dial, heading, scroller, lap, start].forEach(addSubview)
    }
    static func toggle() {
        ClockSettings.store.change { s in
            let now = Date()
            if s.stopwatch.started != nil { (s.stopwatch.before, s.stopwatch.started) = (s.stopwatch.time(now), nil) } else { s.stopwatch.started = now }
        }
    }
    static func lapOrReset() {
        ClockSettings.store.change { s in
            if s.stopwatch.started == nil { s.stopwatch = Stopwatch() } else if s.stopwatch.laps.count < 999 { s.stopwatch.laps.append(s.stopwatch.time(Date())) }
        }
    }
    func focusStart() { window?.focus(start) }
    func refresh() {
        let settings = ClockSettings.now, watch = settings.stopwatch, runs = watch.started != nil, isNew = watch == Stopwatch()
        (start.title, start.color) = (runs ? tr("Stop") : tr("Start"), runs ? Colors.stop : Colors.go)
        lap.title = runs || isNew ? tr("Lap") : tr("Reset")
        lap.isEnabled = !isNew
        (digits.watch, dial.watch) = (watch, watch)
        (digits.isHidden, dial.isHidden) = (settings.analogStopwatch, !settings.analogStopwatch)
        // The one going on is at the top, and those before do not change.
        let count = isNew ? 0 : watch.laps.count + 1
        if count < laps.count { laps.forEach { $0.removeFromSuperview() }; laps = [] }
        while laps.count < count { laps.append(LapRow(laps.count + 1)); rows.addSubview(laps.last!) }
        rows.arrangeSubviews(laps.reversed())
        heading.isHidden = laps.isEmpty
        let lengths = watch.lengths(Date()), done = lengths.dropLast(), marks = done.count > 1
        var total = 0.0
        for (i, row) in laps.enumerated() {
            let isLast = i == laps.count - 1
            total += lengths[i]
            row.length = isLast ? nil : lengths[i]
            row.total = isLast ? nil : total
            row.watch = watch
            row.mark = !marks || isLast ? nil : lengths[i] == done.min() ? .fastest : lengths[i] == done.max() ? .slowest : nil
        }
        rows.setNeedsLayout()
        scroller.setNeedsLayout()
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        let analog = ClockSettings.now.analogStopwatch, w = bounds.width, buttons = 30.0, bottom = bounds.height - 24 - buttons
        var y = 22.0
        if analog {
            let size = max(160, min(w - 40, bottom - y - (laps.isEmpty ? 20 : 150)))
            dial.frame = Rect(((w - size) / 2).rounded(), y, size, size)
            y += size + 14
        } else {
            digits.frame = Rect(0, y, w, 96)
            y += 108
        }
        let width = min(w - 48, 440), x = ((w - width) / 2).rounded()
        heading.frame = Rect(x, y, width, 22)
        scroller.frame = Rect(x, y + 22, width, max(0, bottom - y - 22 - 18))
        lap.frame = Rect((w / 2 - 8 - 120).rounded(), bottom, 120, buttons)
        start.frame = Rect((w / 2 + 8).rounded(), bottom, 120, buttons)
    }
}

/// The running time in figures. It draws as often as the screen does.
final class StopwatchDigits: View {
    var watch = Stopwatch() { didSet { setNeedsDisplay(); accessibilityChanged() } }
    private var figures = Figures()
    override func animate(by dt: Double) -> Bool {
        guard watch.started != nil, !isHidden else { return false }
        setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) {
        figures.draw(Span.exact(watch.time(Date())), in: bounds, font: Font(size: 84, weight: 150), color: theme.text, on: canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.label, value: watch.started == nil ? Span.exact(watch.time(Date())) : tr("Running")); out.description = tr("Stopwatch"); return out }
}

/// The running time as a stopwatch with hands: seconds around the edge, minutes on a small dial,
/// the time in figures below the middle.
final class StopwatchDial: View {
    var watch = Stopwatch() { didSet { setNeedsDisplay(); accessibilityChanged() } }
    private var numbers: [CachedText] = Array(repeating: CachedText(), count: 12), small: [CachedText] = Array(repeating: CachedText(), count: 6), figures = Figures()
    override func animate(by dt: Double) -> Bool {
        guard watch.started != nil, !isHidden else { return false }
        setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) {
        let r = min(bounds.width, bounds.height) / 2, c = Point(bounds.width / 2, bounds.height / 2), time = watch.time(Date())
        func at(_ center: Point, _ turn: Double, _ length: Double) -> Point { Point(center.x + sin(turn * 2 * .pi) * length, center.y - cos(turn * 2 * .pi) * length) }
        let ink = theme.text, faint = theme.text.opacity(0.45)
        // A tick each fifth of a second, longer at each second and longest at each fifth.
        for i in 0..<240 {
            let long = i % 20 == 0, mid = i % 4 == 0
            canvas.line(from: at(c, Double(i) / 240, r - (long ? 14 : mid ? 9 : 5)), to: at(c, Double(i) / 240, r - 1), width: long ? 1.6 : 1, long || mid ? ink : faint)
        }
        for i in 0..<12 {
            let p = at(c, Double(i) / 12, r - 30), n = i == 0 ? 60 : i * 5
            numbers[i].draw("\(n)", in: Rect(p.x - 16, p.y - 10, 32, 20), font: Font(size: max(12, r / 9), weight: 400), color: ink, alignment: .center, on: canvas)
        }
        // Minutes, up to thirty.
        let sc = Point(c.x, c.y - r * 0.33), sr = r * 0.22
        for i in 0..<30 { canvas.line(from: at(sc, Double(i) / 30, sr - (i % 5 == 0 ? 5 : 2.5)), to: at(sc, Double(i) / 30, sr), width: 1, i % 5 == 0 ? ink : faint) }
        // Its figures only where they can be read.
        for i in 0..<6 where sr >= 36 {
            let p = at(sc, Double(i) / 6, sr - max(11, r / 11)), n = i == 0 ? 30 : i * 5
            small[i].draw("\(n)", in: Rect(p.x - 10, p.y - 7, 20, 14), font: Font(size: max(9, r / 14), weight: 500), color: ink, alignment: .center, on: canvas)
        }
        let minutes = (time / 60).truncatingRemainder(dividingBy: 30) / 30
        canvas.line(from: sc, to: at(sc, minutes, sr - 3), width: 2, Colors.hand)
        canvas.fill(Rect(sc.x - 2.5, sc.y - 2.5, 5, 5), radius: 2.5, Colors.hand)
        figures.draw(Span.exact(time), in: Rect(c.x - r * 0.5, c.y + r * 0.28, r, r * 0.2), font: Font(size: max(14, r / 7), weight: 300), color: ink, on: canvas)
        // The lap going on, in blue, and the seconds.
        let lap = watch.lengths(Date()).last ?? 0
        if !watch.laps.isEmpty { canvas.line(from: at(c, lap / 60, -16), to: at(c, lap / 60, r - 6), width: 1.6, Color(hex: 0x0A84FF)) }
        let seconds = time.truncatingRemainder(dividingBy: 60) / 60
        canvas.line(from: at(c, seconds, -18), to: at(c, seconds, r - 4), width: 1.8, Colors.hand)
        canvas.fill(Rect(c.x - 4.5, c.y - 4.5, 9, 9), radius: 4.5, Colors.hand)
        canvas.fill(Rect(c.x - 2, c.y - 2, 4, 4), radius: 2, theme.windowBackground)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.label, value: watch.started == nil ? Span.exact(watch.time(Date())) : tr("Running")); out.description = tr("Stopwatch"); return out }
}

/// The names of the columns above the laps.
final class LapHeading: View {
    private var texts = [CachedText(), CachedText(), CachedText()]
    override func draw(_ canvas: Canvas) {
        LapRow.columns(bounds.width).enumerated().forEach { i, column in
            texts[i].draw([tr("Lap No."), tr("Split"), tr("Total")][i], in: Rect(column.x, 0, column.width, bounds.height - 4), font: Font(size: 11), color: theme.secondaryText, alignment: column.alignment, on: canvas)
        }
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
}

final class LapRow: View {
    enum Mark { case fastest, slowest }
    private let number: Int
    /// Nil for the one going on.
    var length: Double? { didSet { setNeedsDisplay() } }
    var total: Double? { didSet { setNeedsDisplay() } }
    var mark: Mark? { didSet { setNeedsDisplay() } }
    var watch = Stopwatch()
    private var title = CachedText(), split = Figures(), whole = Figures()
    init(_ number: Int) { self.number = number; super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 300, 30) }
    override func animate(by dt: Double) -> Bool {
        guard length == nil, watch.started != nil else { return false }
        setNeedsDisplay()
        return true
    }
    /// Where the three columns lie: the name at the start, the split in the middle, the total at the end.
    static func columns(_ width: Double) -> [(x: Double, width: Double, alignment: TextAlignment)] {
        let rtl = Theme.isRightToLeft, third = width / 3
        return [(rtl ? width - third - 8 : 8, third, .leading), (third, third, .center), (rtl ? 8 : width - third - 8, third, .trailing)]
    }
    private var splitText: String { Span.exact(length ?? watch.lengths(Date()).last!) }
    private var totalText: String { Span.exact(total ?? watch.time(Date())) }
    private var name: String { mark == .fastest ? tr("Lap \(number) — fastest") : mark == .slowest ? tr("Lap \(number) — slowest") : tr("Lap \(number)") }
    override func draw(_ canvas: Canvas) {
        let dark = Theme.appearance == .dark
        let color = switch mark { case .fastest: Colors.go.mixed(with: dark ? Color(1, 1, 1) : Color(0, 0, 0), dark ? 0.1 : 0.2); case .slowest: Colors.stop.mixed(with: dark ? Color(1, 1, 1) : Color(0, 0, 0), dark ? 0.1 : 0.15); case nil: theme.text }
        let columns = Self.columns(bounds.width), font = Font(size: 13)
        title.draw(tr("Lap \(number)"), in: Rect(columns[0].x, 0, columns[0].width, bounds.height), font: font, color: color, alignment: columns[0].alignment, on: canvas)
        split.draw(splitText, in: Rect(columns[1].x, 0, columns[1].width, bounds.height), font: font, color: color, on: canvas)
        let w = TextLayout(totalText, font: font, color: color).width + 6
        whole.draw(totalText, in: Rect(Theme.isRightToLeft ? columns[2].x : columns[2].x + columns[2].width - w, 0, w, bounds.height), font: font, color: color, on: canvas)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.listItem, label: length == nil && watch.started != nil ? tr("\(name), running") : "\(name), \(splitText), \(tr("Total")) \(totalText)") }
}
