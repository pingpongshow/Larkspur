import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A new timer, its length large, with the timers started before below; or the timers that run.
final class TimerPage: View, ClockPage {
    static let presets = [60.0, 180, 300, 600, 900, 1800, 3600]
    private let length = NumberFields([.init(tr("Hours"), 0...23, after: ":"), .init(tr("Minutes"), 0...59, after: ":"), .init(tr("Seconds"), 0...59)], values: [0, 5, 0], font: Font(size: 60, weight: 200))
    private let units = UnitLabels(), label = TextField("", placeholder: tr("Timer"))
    private var sound: SoundChoice!, cancel: PillButton!, start: PillButton!, back: Button!
    private var form: [FormRow] = []
    private let recentsTitle = Label(tr("Recents"), font: Font(size: 13, weight: 650)), recentRows = Stack(.vertical, spacing: 0, alignment: .fill), recentScroller: ScrollView
    private let grid = TileGrid(least: 200, height: 236), gridScroller: ScrollView
    private var tiles: [TimerTile] = [], shownRecents: [ClockSettings.Recent] = []
    private var chosenSound = ""
    /// The form for a new one, even while others run.
    private var isNew = false

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        gridScroller = ScrollView(grid)
        recentScroller = ScrollView(recentRows)
        super.init(frame: frame)
        grid.accessibilityLabel = tr("Timers")
        recentRows.accessibilityLabel = tr("Recents")
        length.accessibilityLabel = tr("Length", context: "time")
        chosenSound = ClockSettings.now.timerSound
        sound = SoundChoice(chosenSound, stops: true) { [unowned self] new in chosenSound = new; ClockSettings.store.change { $0.timerSound = new } }
        sound.popUp.accessibilityLabel = tr("When timer ends")
        start = PillButton(tr("Start"), color: Colors.go) { [unowned self] in startTyped() }
        cancel = PillButton(tr("Cancel")) { [unowned self] in reset() }
        back = Button(tr("Timers"), symbol: Theme.isRightToLeft ? .chevronRight : .chevronLeft) { [unowned self] in isNew = false; refresh() }
        back.accessibilityLabel = tr("Back to Timers")
        length.onChange = { [unowned self] _ in start.isEnabled = seconds > 0 }
        length.onEnter = { [unowned self] in startTyped() }
        label.onSubmit = { [unowned self] _ in startTyped(); return true }
        form = [FormRow(tr("Label"), Sized(label, Size(240, 24))), FormRow(tr("When timer ends"), sound.popUp)]
        ([length, units, cancel, start, back, recentsTitle, recentScroller, gridScroller] + form).forEach(addSubview)
    }
    private var seconds: Double { Double(length.values[0] * 3600 + length.values[1] * 60 + length.values[2]) }
    private var editing: Bool { isNew || ClockSettings.now.timers.isEmpty }
    var addTitle: String? { tr("New Timer") }
    /// The plus button offers a timer of one's own and the usual lengths.
    func addMenu() -> Menu {
        Menu([MenuItem(tr("Custom Timer…"), shortcut: Shortcut("n")) { [unowned self] in add() }, .separator]
             + Self.presets.map { one in MenuItem(Span.words(one)) { Self.start(one, "", sound: ClockSettings.now.timerSound) } })
    }
    func add() {
        length.set([0, 5, 0])
        label.text = ""
        start.isEnabled = true
        isNew = true
        refresh()
        length.edit()
    }
    func edit() { if editing { length.edit() } }
    /// Cancel goes back to the timers that run; with none, it starts the form afresh.
    private func reset() {
        length.set([0, 5, 0])
        label.text = ""
        start.isEnabled = true
        isNew = false
        refresh()
    }
    private func startTyped() {
        guard seconds > 0 else { return }
        Self.start(seconds, label.text.trimmingCharacters(in: .whitespacesAndNewlines), sound: chosenSound)
        label.text = ""
        isNew = false
    }
    static func start(_ seconds: Double, _ label: String, sound: String) {
        ClockSettings.store.change { s in
            guard s.timers.count < 50 else { return }
            let label = String(label.prefix(100)), recent = ClockSettings.Recent(seconds: seconds, label: label, sound: sound)
            s.timers.append(Countdown(seconds: seconds, label: label, sound: sound, ends: Date().addingTimeInterval(seconds), left: seconds))
            s.recents = Array(([recent] + s.recents.filter { $0 != recent }).prefix(8))
        }
    }
    func refresh() {
        let s = ClockSettings.now
        let showForm = editing
        ([length, units, cancel, start, recentsTitle, recentScroller] + form).forEach { $0.isHidden = !showForm }
        recentsTitle.isHidden = !showForm || s.recents.isEmpty
        back.isHidden = !showForm || s.timers.isEmpty
        cancel.title = s.timers.isEmpty ? tr("Reset") : tr("Cancel")
        gridScroller.isHidden = showForm
        if s.recents != shownRecents {
            shownRecents = s.recents
            recentRows.subviews.forEach { $0.removeFromSuperview() }
            for (i, one) in s.recents.enumerated() {
                let row = RecentRow(one)
                row.onStart = { Self.start(one.seconds, one.label, sound: one.sound) }
                row.onRemove = { ClockSettings.store.change { if $0.recents.indices.contains(i) { $0.recents.remove(at: i) } } }
                recentRows.addSubview(row)
            }
            recentScroller.setNeedsLayout()
        }
        tiles = s.timers.map { timer in
            let tile = tiles.first { $0.timer.id == timer.id } ?? TimerTile(timer)
            tile.show(timer)
            return tile
        }
        grid.show(tiles)
        gridScroller.setNeedsLayout()
        setNeedsLayout()
        window?.accessibilityNeedsUpdate()
    }
    func tick() { tiles.forEach { $0.tick() } }
    override func layout() {
        gridScroller.frame = bounds
        let backSize = back.naturalSize()
        back.frame = Rect(Theme.isRightToLeft ? bounds.width - 14 - backSize.width : 14, 12, backSize.width, backSize.height)
        let size = length.naturalSize(), x = ((bounds.width - size.width) / 2).rounded()
        length.frame = Rect(x, 28, size.width, size.height)
        units.frame = Rect(x, 28 + size.height - 4, size.width, 16)
        var y = units.frame.y + 28
        let formWidth = FormRow.labelWidth + 10 + 240, fx = ((bounds.width - formWidth) / 2).rounded()
        for row in form { row.frame = Rect(fx, y, formWidth, 26); y += 34 }
        y += 8
        start.frame = Rect((bounds.width / 2 + 6).rounded(), y, 120, 30)
        cancel.frame = Rect((bounds.width / 2 - 6 - 120).rounded(), y, 120, 30)
        y += 30 + 22
        let listWidth = min(bounds.width - 48, 460), lx = ((bounds.width - listWidth) / 2).rounded()
        recentsTitle.frame = Rect(lx + 4, y, listWidth - 8, 18)
        recentScroller.frame = Rect(lx, y + 22, listWidth, max(0, bounds.height - y - 22 - 12))
    }
}

/// "hr", "min" and "sec" under the figures of the length.
private final class UnitLabels: View {
    private var texts = [CachedText(), CachedText(), CachedText()]
    override func draw(_ canvas: Canvas) {
        let third = bounds.width / 3
        for (i, word) in [tr("hr"), tr("min"), tr("sec")].enumerated() {
            let n = Theme.isRightToLeft ? 2 - i : i
            texts[i].draw(word, in: Rect(Double(n) * third, 0, third - 14, bounds.height), font: Font(size: 11), color: theme.secondaryText, alignment: .center, on: canvas)
        }
    }
}

/// A timer started before: its length, its name, and a button that starts it again.
final class RecentRow: PressControl {
    private let recent: ClockSettings.Recent
    var onStart: () -> Void = {}, onRemove: () -> Void = {}
    private var time = CachedText(), name = CachedText(), play = false
    init(_ recent: ClockSettings.Recent) { self.recent = recent; super.init() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 400, 52) }
    override func press() { onStart() }
    private var title: String { recent.label.isEmpty ? Span.words(recent.seconds) : recent.label }
    override func menu(for event: MouseEvent) -> Menu? { Menu([MenuItem(tr("Start")) { [unowned self] in onStart() }, MenuItem(tr("Remove from Recents")) { [unowned self] in onRemove() }]) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.modifiers.isEmpty, event.key == .deleteBackward || event.key == .deleteForward { onRemove(); return true }
        return super.keyDown(event)
    }
    override func draw(_ canvas: Canvas) {
        let rtl = Theme.isRightToLeft, w = bounds.width
        time.draw(Span.text(recent.seconds), in: Rect(10, 4, w - 64, 28), font: Font(size: 22, weight: 300), color: theme.text, alignment: .leading, on: canvas)
        name.draw(title, in: Rect(10, 31, w - 64, 15), font: Font(size: 11), color: theme.secondaryText, alignment: .leading, on: canvas)
        // The green button that starts it.
        let b = Rect(rtl ? 10 : w - 42, (bounds.height - 32) / 2, 32, 32)
        canvas.fill(b, radius: 16, pressed(Colors.go.opacity(0.2), 0.2))
        canvas.fill(Shape(String(format: "M%.1f %.1f L%.1f %.1f L%.1f %.1f Z", locale: Locale(identifier: "en_US_POSIX"), b.x + 12.5, b.y + 9.5, b.x + 23, b.y + 16, b.x + 12.5, b.y + 22.5)), Colors.go)
        canvas.fill(Rect(0, bounds.height - 1, w, 1), theme.separator)
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var out = Accessibility(.button, label: tr("Start \(title)"), value: Span.text(recent.seconds)); out.actions = [.press]; return out }
}

/// A timer that runs or waits: a ring that empties, the time left, and its buttons.
final class TimerTile: Tile {
    private(set) var timer: Countdown
    private var cancel: PillButton!, pause: PillButton!
    private var figures = Figures(), name = CachedText(), ends = CachedText()
    init(_ timer: Countdown) {
        self.timer = timer
        super.init()
        let id = timer.id
        let drop = { ClockSettings.store.change { $0.timers.removeAll { $0.id == id } } }
        cancel = PillButton(tr("Cancel"), drop)
        pause = PillButton(tr("Pause"), color: Colors.hand) {
            ClockSettings.store.change { s in
                guard let i = s.timers.firstIndex(where: { $0.id == id }) else { return }
                let now = Date(), rest = s.timers[i].rest(now)
                (s.timers[i].left, s.timers[i].ends) = (rest, s.timers[i].isRunning ? nil : now.addingTimeInterval(rest))
            }
        }
        onRemove = drop
        // As on the Mac, a click on a timer changes its name and sound.
        onPress = { [unowned self] in if let window { TimerEditor(self.timer).show(on: window) } }
        contextMenu = { [unowned self] in Menu([MenuItem(tr("Edit…")) { [unowned self] in onPress?() }, MenuItem(tr("Cancel Timer")) { drop() }]) }
        addSubview(cancel)
        addSubview(pause)
    }
    private var title: String { timer.label.isEmpty ? Span.words(timer.seconds) : timer.label }
    func show(_ new: Countdown) {
        timer = new
        removeLabel = tr("Cancel \(title)")
        (pause.title, pause.color) = (new.isRunning ? tr("Pause") : tr("Resume"), new.isRunning ? Colors.hand : Colors.go)
        setNeedsDisplay()
        accessibilityChanged()
    }
    func tick() { if timer.isRunning { setNeedsDisplay() } }
    private var ring: Rect { Rect(((bounds.width - 140) / 2).rounded(), 16, 140, 140) }
    override func layout() {
        super.layout()
        let w = ((bounds.width - 16 * 2 - 10) / 2).rounded()
        cancel.frame = Rect(16, bounds.height - 44, w, 28)
        pause.frame = Rect(bounds.width - 16 - w, bounds.height - 44, w, 28)
    }
    override func drawContent(_ canvas: Canvas) {
        let now = Date(), rest = timer.rest(now), r = ring, c = Point(r.x + r.width / 2, r.y + r.height / 2), share = min(1, rest / timer.seconds)
        canvas.stroke(r.insetBy(2.5), radius: r.width / 2 - 2.5, width: 5, theme.text.opacity(0.1))
        let color = timer.isRunning ? Colors.hand : theme.secondaryText, radius = r.width / 2 - 2.5
        if share > 0.999 { canvas.stroke(r.insetBy(2.5), radius: radius, width: 5, color) } else if share > 0 {
            // It runs out clockwise from the top.
            let from = (1 - share) * 2 * .pi
            canvas.stroke(Shape(String(format: "M%.3f %.3f A%.1f %.1f 0 %d 1 %.3f %.3f", locale: Locale(identifier: "en_US_POSIX"),
                                       c.x + sin(from) * radius, c.y - cos(from) * radius, radius, radius, share > 0.5 ? 1 : 0, c.x, c.y - radius)), width: 5, color)
        }
        let text = Span.text(rest)
        figures.draw(text, in: Rect(r.x, r.y - 6, r.width, r.height), font: Font(size: text.count > 5 ? 26 : 34, weight: 300), color: theme.text, on: canvas)
        name.draw(title, in: Rect(r.x + 20, r.y + 88, r.width - 40, 16), font: Font(size: 11, weight: 500), color: theme.secondaryText, alignment: .center, on: canvas)
        if let end = timer.ends {
            ends.draw(tr("Ends \(RegionSettings.format("jmm").string(from: end))"), in: Rect(16, r.y + r.height + 6, bounds.width - 32, 16), font: Font(size: 11.5), color: theme.secondaryText, alignment: .center, on: canvas)
        }
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.listItem, label: timer.isRunning ? tr("\(title), ends at \(RegionSettings.format("jmm").string(from: timer.ends!))") : tr("\(title), paused, \(Span.text(timer.left)) left"))
        out.actions = [.press]
        return out
    }
}

/// Changes the name and the sound of a timer that runs.
final class TimerEditor {
    private var timer: Countdown
    init(_ timer: Countdown) { self.timer = timer }
    func show(on window: Window) {
        let label = TextField(timer.label, placeholder: tr("Timer"))
        let sounds = SoundChoice(timer.sound.isEmpty ? ClockSettings.now.timerSound : timer.sound, stops: true) { self.timer.sound = $0 }
        let size = Size(420, 170), sheet = Window(title: tr("Timer"), size: size, minimumSize: size, kind: .sheet(on: window))
        let save = { [unowned sheet, unowned label] in
            self.timer.label = String(label.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            let new = self.timer
            ClockSettings.store.change { s in if let i = s.timers.firstIndex(where: { $0.id == new.id }) { (s.timers[i].label, s.timers[i].sound) = (new.label, new.sound) } }
            sheet.close()
        }
        let done = Button(tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (done.isDefault, cancel.isCancel) = (true, true)
        label.onSubmit = { _ in save(); return true }
        let stack = Stack(.vertical, spacing: 12, insets: Insets(20), alignment: .fill,
                          [FormRow(tr("Label"), Sized(label, Size(240, 24))), FormRow(tr("When timer ends"), sounds.popUp), Spacer(), Stack(.horizontal, spacing: 8, [Spacer(), cancel, done])])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        sheet.onClose = { sounds.stop() }
        window.focus(label)
    }
}
