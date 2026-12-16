import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class TimerPage: View, ClockPage {
    private static let usual = [60.0, 180, 300, 600, 900, 1800, 3600]
    private let length = NumberFields([.init(tr("Hours"), 0...23, digits: 1, after: "hr "), .init(tr("Minutes"), 0...59, digits: 1, after: "min "), .init(tr("Seconds"), 0...59, digits: 1, after: "sec")], values: [0, 5, 0], font: Font(size: 26))
    private let label = TextField("", placeholder: tr("Label")), quick = Stack(.horizontal, spacing: 8)
    private var start: RoundButton!, sound: SoundChoice!
    private let grid = TileGrid(least: 190, height: 228), scroller: ScrollView
    private var tiles: [TimerTile] = [], shownQuick: [Double] = []

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        scroller = ScrollView(grid)
        super.init(frame: frame)
        grid.accessibilityLabel = tr("Timers")
        label.accessibilityLabel = tr("Label")
        quick.accessibilityLabel = tr("Lengths")
        sound = SoundChoice(ClockSettings.now.timerSound) { new in ClockSettings.store.change { $0.timerSound = new } }
        sound.popUp.accessibilityLabel = tr("Sound When It Ends")
        start = RoundButton(tr("Start"), color: Colors.go) { [unowned self] in startTyped() }
        length.onChange = { [unowned self] _ in start.isEnabled = seconds > 0 }
        length.onEnter = { [unowned self] in startTyped() }
        label.onSubmit = { [unowned self] _ in startTyped(); return true }
        [length, label, sound.popUp, start, quick, scroller].forEach(addSubview)
    }
    private var seconds: Double { Double(length.values[0] * 3600 + length.values[1] * 60 + length.values[2]) }
    var addTitle: String? { tr("Start Timer") }
    func add() { startTyped() }
    func edit() { length.edit() }
    private func startTyped() {
        guard seconds > 0 else { return }
        Self.start(seconds, label.text.trimmingCharacters(in: .whitespacesAndNewlines))
        label.text = ""
    }
    static func start(_ seconds: Double, _ label: String) {
        ClockSettings.store.change { s in
            guard s.timers.count < 50 else { return }
            s.timers.append(Countdown(seconds: seconds, label: String(label.prefix(100)), ends: Date().addingTimeInterval(seconds), left: seconds))
            s.recent = Array(([seconds] + s.recent.filter { $0 != seconds }).prefix(6))
        }
    }
    func refresh() {
        let s = ClockSettings.now, lengths = Array((s.recent + Self.usual.filter { !s.recent.contains($0) }).prefix(7)).sorted()
        if lengths != shownQuick {
            shownQuick = lengths
            quick.subviews.forEach { $0.removeFromSuperview() }
            for one in lengths {
                let button = Button(Span.words(one)) { [unowned self] in Self.start(one, label.text); label.text = "" }
                button.accessibilityLabel = tr("Start \(Span.words(one))")
                quick.addSubview(button)
            }
            setNeedsLayout()
        }
        tiles = s.timers.map { timer in
            let tile = tiles.first { $0.timer.id == timer.id } ?? TimerTile(timer)
            tile.show(timer)
            return tile
        }
        grid.show(tiles)
        scroller.setNeedsLayout()
    }
    func tick() { tiles.forEach { $0.tick() } }
    override func layout() {
        let size = length.naturalSize(), width = size.width + 24 + 76, x = ((bounds.width - width) / 2).rounded(), pop = sound.popUp.naturalSize().width
        length.frame = Rect(x, 24, size.width, size.height)
        label.frame = Rect(x, 24 + size.height + 10, size.width - pop - 8, 28)
        sound.popUp.frame = Rect(x + size.width - pop, label.frame.y, pop, 28)
        start.frame = Rect(x + size.width + 24, 24 + ((size.height + 38 - 76) / 2).rounded(), 76, 76)
        // Only as many as fit in one row.
        var used = -quick.spacing
        for button in quick.subviews { used += button.naturalSize().width + quick.spacing; button.isHidden = used > bounds.width - 32 }
        let w = min(quick.naturalSize().width, bounds.width - 32)
        let y = label.frame.y + 28 + 16
        quick.frame = Rect(((bounds.width - w) / 2).rounded(), y, w, 28)
        scroller.frame = Rect(0, y + 44, bounds.width, max(0, bounds.height - y - 44))
    }
    override func draw(_ canvas: Canvas) { canvas.fill(Rect(0, scroller.frame.y - 1, bounds.width, 1), theme.separator) }
}

final class TimerTile: Tile {
    private(set) var timer: Countdown
    private var cancel: RoundButton!, pause: RoundButton!
    private var figures = Figures(), name = CachedText(), ends = CachedText()
    init(_ timer: Countdown) {
        self.timer = timer
        super.init()
        let id = timer.id
        let drop = { ClockSettings.store.change { $0.timers.removeAll { $0.id == id } } }
        cancel = RoundButton(tr("Cancel"), size: 56, drop)
        pause = RoundButton(tr("Pause"), size: 56, color: Colors.hand) {
            ClockSettings.store.change { s in
                guard let i = s.timers.firstIndex(where: { $0.id == id }) else { return }
                let now = Date(), rest = s.timers[i].rest(now)
                (s.timers[i].left, s.timers[i].ends) = (rest, s.timers[i].isRunning ? nil : now.addingTimeInterval(rest))
            }
        }
        onRemove = drop
        removeLabel = tr("Cancel \(title)")
        addSubview(cancel)
        addSubview(pause)
    }
    private var title: String { timer.label.isEmpty ? Span.words(timer.seconds) : timer.label }
    func show(_ new: Countdown) {
        timer = new
        (pause.title, pause.color) = (new.isRunning ? tr("Pause") : tr("Resume"), new.isRunning ? Colors.hand : Colors.go)
        setNeedsDisplay()
        accessibilityChanged()
    }
    func tick() { if timer.isRunning { setNeedsDisplay() } }
    private var ring: Rect { Rect(((bounds.width - 128) / 2).rounded(), 16, 128, 128) }
    override func layout() {
        super.layout()
        cancel.frame = Rect(16, bounds.height - 68, 56, 56)
        pause.frame = Rect(bounds.width - 72, bounds.height - 68, 56, 56)
    }
    override func drawContent(_ canvas: Canvas) {
        let now = Date(), rest = timer.rest(now), r = ring, c = Point(r.x + 64, r.y + 64), share = min(1, rest / timer.seconds)
        canvas.stroke(r, radius: 64, width: 5, theme.text.opacity(0.1))
        let color = timer.isRunning ? Colors.hand : theme.secondaryText
        if share > 0.999 { canvas.stroke(r, radius: 64, width: 5, color) } else if share > 0 {
            // It runs out clockwise from the top.
            let from = (1 - share) * 2 * .pi, radius = 61.5
            canvas.stroke(Shape(String(format: "M%.3f %.3f A%.1f %.1f 0 %d 1 %.3f %.3f", locale: Locale(identifier: "en_US_POSIX"),
                                       c.x + sin(from) * radius, c.y - cos(from) * radius, radius, radius, share > 0.5 ? 1 : 0, c.x, c.y - radius)), width: 5, color)
        }
        let text = Span.text(rest)
        figures.draw(text, in: Rect(r.x, r.y - 4, r.width, r.height), font: Font(size: text.count > 5 ? 24 : 32, weight: 300), color: theme.text, on: canvas)
        name.draw(title, in: Rect(r.x + 18, r.y + 80, r.width - 36, 16), font: Font(size: 11, weight: 500), color: theme.secondaryText, alignment: .center, on: canvas)
        if let end = timer.ends {
            ends.draw(RegionSettings.format("jmm").string(from: end), in: Rect(74, bounds.height - 50, bounds.width - 148, 20), font: Font(size: 11.5), color: theme.secondaryText, alignment: .center, on: canvas)
        }
    }
    override var accessibility: Accessibility? { Accessibility(.listItem, label: timer.isRunning ? tr("\(title), ends at \(RegionSettings.format("jmm").string(from: timer.ends!))") : tr("\(title), paused, \(Span.text(timer.left)) left")) }
}
