import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class AlarmPage: TilePage, ClockPage {
    private var tiles: [AlarmTile] = []
    init() { super.init("Alarms", least: 232, height: 112, none: "No Alarms") }
    var addTitle: String? { "New Alarm…" }

    func refresh() {
        tiles = ClockSettings.now.alarms.map { alarm in
            let tile = tiles.first { $0.alarm.id == alarm.id } ?? AlarmTile(alarm)
            tile.show(alarm)
            let id = alarm.id
            tile.onPress = { [unowned self] in edit(id) }
            tile.onRemove = { Self.remove(id) }
            tile.contextMenu = { [unowned self] in
                Menu([MenuItem("Edit…") { [unowned self] in edit(id) }, MenuItem("Delete") { Self.remove(id) }])
            }
            return tile
        }
        show(tiles)
    }
    private static func remove(_ id: String) { ClockSettings.store.change { $0.alarms.removeAll { $0.id == id } } }
    func add() {
        guard let window else { return }
        let now = RegionSettings.store.settings.calendar.dateComponents([.hour, .minute], from: Date())
        AlarmEditor(Alarm(hour: now.hour!, minute: now.minute!), isNew: true).show(on: window)
    }
    func edit(_ id: String) {
        guard let window, let alarm = ClockSettings.now.alarms.first(where: { $0.id == id }) else { return }
        AlarmEditor(alarm, isNew: false).show(on: window)
    }
}

final class AlarmTile: Tile {
    private(set) var alarm: Alarm
    private let toggle = Switch()
    private var time = CachedText(), label = CachedText(), summary = CachedText()
    init(_ alarm: Alarm) {
        self.alarm = alarm
        super.init()
        toggle.onChange = { [unowned self] on in
            let id = self.alarm.id
            ClockSettings.store.change { s in if let i = s.alarms.firstIndex(where: { $0.id == id }) { s.alarms[i].turn(on) } }
        }
        addSubview(toggle)
    }
    func show(_ new: Alarm) {
        alarm = new
        toggle.isOn = new.isWaiting
        removeLabel = "Delete Alarm \(timeText)"
        toggle.accessibilityLabel = "Alarm \(timeText)"
        setNeedsDisplay()
        accessibilityChanged()
    }
    private var timeText: String { alarm.time(RegionSettings.format("jmm")) }
    private var words: String {
        if let snoozed = alarm.snoozed { return "Snoozed until " + RegionSettings.format("jmm").string(from: snoozed) }
        return alarm.summary(RegionSettings.store.settings.calendar)
    }
    override func layout() {
        super.layout()
        let size = toggle.naturalSize()
        toggle.frame = Rect(Theme.isRightToLeft ? 14 : bounds.width - 14 - size.width, 26, size.width, size.height)
    }
    override func drawContent(_ canvas: Canvas) {
        let on = alarm.isWaiting, w = bounds.width - 36, end = Theme.isRightToLeft ? 60.0 : 0
        time.draw(timeText, in: Rect(18 + end, 18, w - 56, 42), font: Font(size: 33, weight: 300), color: on ? theme.text : theme.secondaryText, on: canvas)
        label.draw(alarm.label.isEmpty ? "Alarm" : alarm.label, in: Rect(18, 62, w, 18), font: Font(size: 13, weight: 500), color: on ? theme.text : theme.secondaryText, on: canvas)
        summary.draw(words, in: Rect(18, 80, w, 17), font: Font(size: 11.5), color: theme.secondaryText, on: canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: "\(timeText), \(alarm.label.isEmpty ? "Alarm" : alarm.label), \(words)")
        out.actions = [.press]
        return out
    }
}

/// A sheet for one alarm. It lives as long as what its views do with it.
final class AlarmEditor {
    private var alarm: Alarm
    private let isNew: Bool
    init(_ alarm: Alarm, isNew: Bool) { (self.alarm, self.isNew) = (alarm, isNew) }

    func show(on window: Window) {
        let region = RegionSettings.store.settings, names = DateFormatter()
        names.locale = region.locale
        let uses24 = region.uses24Hours ?? region.regionUses24Hours
        let parts: [NumberFields.Part] = uses24 ? [.init("Hour", 0...23, after: ":"), .init("Minute", 0...59)]
            : [.init("Hour", 1...12, digits: 1, after: ":"), .init("Minute", 0...59), .init("Half of the day", [names.amSymbol, names.pmSymbol])]
        let time = NumberFields(parts, values: uses24 ? [alarm.hour, alarm.minute] : [(alarm.hour + 11) % 12 + 1, alarm.minute, alarm.hour / 12], font: Font(size: 30, weight: 400))
        time.onChange = { v in (self.alarm.hour, self.alarm.minute) = (uses24 ? v[0] : v[0] % 12 + 12 * v[2], v[1]) }

        let days = DayPicker(alarm.days, region.calendar) { self.alarm.days = $0 }
        let label = TextField(alarm.label, placeholder: "Alarm")
        let sounds = SoundChoice(alarm.sound) { self.alarm.sound = $0 }
        let snooze = Switch(isOn: alarm.canSnooze) { self.alarm.canSnooze = $0 }
        let card = Card([Row("Repeat", days), Row("Label", share: 0.6, label), Row("Sound", sounds.popUp), Row("Snooze", note: "Rings again after 9 minutes.", snooze)])

        let size = Size(400, 388), sheet = Window(title: isNew ? "New Alarm" : "Alarm", size: size, minimumSize: size, kind: .sheet(on: window))
        let save = { [unowned sheet, unowned label] in
            self.alarm.label = String(label.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            self.alarm.turn(true)
            let alarm = self.alarm
            ClockSettings.store.change { s in
                s.alarms.removeAll { $0.id == alarm.id }
                s.alarms.append(alarm)
                s.sortAlarms()
            }
            sheet.close()
        }
        let done = Button(isNew ? "Add" : "Save", style: .prominent) { save() }, cancel = Button("Cancel") { [unowned sheet] in sheet.close() }
        (done.isDefault, cancel.isCancel) = (true, true)
        time.onEnter = save
        var buttons: [View] = [Spacer(), cancel, done]
        if !isNew {
            let id = alarm.id
            buttons.insert(Button("Delete") { [unowned sheet] in ClockSettings.store.change { $0.alarms.removeAll { $0.id == id } }; sheet.close() }, at: 0)
        }
        let title = Label(isNew ? "New Alarm" : "Edit Alarm", font: Font(size: 13, weight: 600), alignment: .center)
        title.isHeading = true
        let stack = Stack(.vertical, spacing: 16, insets: Insets(top: 18, left: 20, bottom: 20, right: 20), alignment: .fill,
                          [title, Stack(.horizontal, [Spacer(), time, Spacer()]), card, Spacer(), Stack(.horizontal, buttons)])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        sheet.onClose = { sounds.stop() }
        time.edit()
    }
}

/// The days of the week as seven round switches.
final class DayPicker: View {
    private let buttons: [DayButton]
    init(_ days: Set<Int>, _ calendar: Calendar, _ onChange: @escaping (Set<Int>) -> Void) {
        var days = days
        buttons = (0..<7).map { i in
            let day = (i + calendar.firstWeekday - 1) % 7 + 1
            return DayButton(calendar.veryShortStandaloneWeekdaySymbols[day - 1], calendar.standaloneWeekdaySymbols[day - 1], days.contains(day)) { on in
                if on { days.insert(day) } else { days.remove(day) }
                onChange(days)
            }
        }
        super.init()
        buttons.forEach(addSubview)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(7 * 26 + 6 * 6, 26) }
    override func layout() { for (i, button) in buttons.enumerated() { button.frame = Rect(Double(Theme.isRightToLeft ? 6 - i : i) * 32, (bounds.height - 26) / 2, 26, 26) } }
    override var accessibility: Accessibility? { Accessibility(.group, label: accessibilityLabel) }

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

/// A sound for ringing, which is heard when it is chosen.
final class SoundChoice {
    let popUp: PopUpButton
    private var ends: EventLoop.Timer?
    init(_ sound: String, _ onChange: @escaping (String) -> Void) {
        let names = SoundSettings.alerts.map(\.name), all = [""] + names
        popUp = PopUpButton(["Morning"] + names, selected: all.firstIndex(of: sound) ?? 0)
        popUp.onChange = { [unowned self] i in
            onChange(all[i])
            Sound.ring(all[i])
            ends?.cancel()
            ends = Application.shared.loop.schedule(after: 5) { [weak self] in self?.stop() }
        }
    }
    func stop() { if ends != nil { Sound.stopRinging() }; ends?.cancel(); ends = nil }
}
