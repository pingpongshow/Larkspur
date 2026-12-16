import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class StopwatchPage: View, ClockPage {
    private let dial = StopwatchDial(), rows = Stack(.vertical, spacing: 0, alignment: .fill), scroller: ScrollView
    private var start: RoundButton!, lap: RoundButton!
    private var laps: [LapRow] = []

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(rows)
        super.init(frame: frame)
        start = RoundButton(tr("Start"), color: Colors.go) { Self.toggle() }
        lap = RoundButton(tr("Lap")) { Self.lapOrReset() }
        rows.accessibilityLabel = tr("Laps")
        [dial, lap, start, scroller].forEach(addSubview)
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
        let watch = ClockSettings.now.stopwatch, runs = watch.started != nil, isNew = watch == Stopwatch()
        (start.title, start.color) = (runs ? tr("Stop") : tr("Start"), runs ? Colors.stop : Colors.go)
        lap.title = runs || isNew ? tr("Lap") : tr("Reset")
        lap.isEnabled = !isNew
        dial.watch = watch
        // The one going on is at the top, and those before do not change.
        let count = isNew ? 0 : watch.laps.count + 1
        if count < laps.count { laps.forEach { $0.removeFromSuperview() }; laps = [] }
        while laps.count < count { laps.append(LapRow(laps.count + 1)); rows.addSubview(laps.last!) }
        rows.arrangeSubviews(laps.reversed())
        let lengths = watch.lengths(Date()), done = lengths.dropLast(), marks = done.count > 1
        for (i, row) in laps.enumerated() {
            let isLast = i == laps.count - 1
            row.length = isLast ? nil : lengths[i]
            row.watch = watch
            row.mark = !marks || isLast ? nil : lengths[i] == done.min() ? .fastest : lengths[i] == done.max() ? .slowest : nil
        }
        rows.setNeedsLayout()
        scroller.setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    override func layout() {
        let top = laps.isEmpty ? max(40, (bounds.height - 260) / 2) : 28.0, middle = bounds.width / 2
        dial.frame = Rect(0, top, bounds.width, 110)
        let y = top + 128
        lap.frame = Rect(middle - 110, y, 76, 76)
        start.frame = Rect(middle + 34, y, 76, 76)
        let width = min(bounds.width - 32, 520)
        scroller.frame = Rect(((bounds.width - width) / 2).rounded(), y + 98, width, max(0, bounds.height - y - 98))
    }
}

/// The running time. It draws as often as the screen does.
final class StopwatchDial: View {
    var watch = Stopwatch() { didSet { setNeedsDisplay(); accessibilityChanged() } }
    private var figures = Figures()
    override func animate(by dt: Double) -> Bool {
        guard watch.started != nil else { return false }
        setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) {
        figures.draw(Span.exact(watch.time(Date())), in: bounds, font: Font(size: 80, weight: 200), color: theme.text, on: canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.label, value: watch.started == nil ? Span.exact(watch.time(Date())) : tr("Running")); out.description = tr("Stopwatch"); return out }
}

final class LapRow: View {
    enum Mark { case fastest, slowest }
    private let number: Int
    /// Nil for the one going on.
    var length: Double? { didSet { setNeedsDisplay() } }
    var mark: Mark? { didSet { setNeedsDisplay() } }
    var watch = Stopwatch()
    private var title = CachedText(), figures = Figures()
    init(_ number: Int) { self.number = number; super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 300, 34) }
    override func animate(by dt: Double) -> Bool {
        guard length == nil, watch.started != nil else { return false }
        setNeedsDisplay()
        return true
    }
    private var text: String { Span.exact(length ?? watch.lengths(Date()).last!) }
    private var name: String { mark == .fastest ? tr("Lap \(number) — fastest") : mark == .slowest ? tr("Lap \(number) — slowest") : tr("Lap \(number)") }
    override func draw(_ canvas: Canvas) {
        let dark = Theme.appearance == .dark
        let color = switch mark { case .fastest: Colors.go.mixed(with: dark ? Color(1, 1, 1) : Color(0, 0, 0), 0.2); case .slowest: Colors.stop.mixed(with: dark ? Color(1, 1, 1) : Color(0, 0, 0), 0.15); case nil: theme.text }
        let room = 110.0, rtl = Theme.isRightToLeft
        title.draw(name, in: Rect(rtl ? room : 8, 0, bounds.width - room - 8, bounds.height), font: Font(size: 14), color: color, on: canvas)
        figures.draw(text, in: Rect(rtl ? 0 : bounds.width - room + 8, 0, room - 8, bounds.height), font: Font(size: 14), color: color, on: canvas)
        canvas.fill(Rect(0, bounds.height - 1, bounds.width, 1), theme.separator)
    }
    override var accessibility: Accessibility? { Accessibility(.listItem, label: length == nil && watch.started != nil ? tr("\(name), running") : "\(name), \(text)") }
}
