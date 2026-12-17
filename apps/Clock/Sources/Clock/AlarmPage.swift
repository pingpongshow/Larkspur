import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class AlarmPage: TilePage, ClockPage {
    private var tiles: [AlarmTile] = []
    init() { super.init(tr("Alarms"), least: 150, height: 150, none: tr("No Alarms")) }
    var addTitle: String? { tr("New Alarm…") }

    func refresh() {
        tiles = ClockSettings.now.alarms.map { alarm in
            let tile = tiles.first { $0.alarm.id == alarm.id } ?? AlarmTile(alarm)
            tile.show(alarm)
            let id = alarm.id
            tile.onPress = { [unowned self] in edit(id) }
            tile.onRemove = { Self.remove(id) }
            tile.contextMenu = { [unowned self] in
                Menu([MenuItem(tr("Edit…")) { [unowned self] in edit(id) }, MenuItem(tr("Delete")) { Self.remove(id) }])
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

/// The name of an alarm's sound, as in the list it is chosen from.
func soundName(_ sound: String) -> String {
    if sound.isEmpty { return tr("Morning") }
    if sound == SoundChoice.stopPlaying { return tr("Stop Playing") }
    return sound
}

/// The time large, what the alarm is for, when it repeats and how it sounds, and a switch.
final class AlarmTile: Tile {
    private(set) var alarm: Alarm
    private let toggle = Switch()
    private var time = CachedText(), half = CachedText(), label = CachedText(), repeats = CachedText(), sound = CachedText()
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
        removeLabel = tr("Delete Alarm \(timeText)")
        toggle.accessibilityLabel = tr("Alarm \(timeText)")
        setNeedsDisplay()
        accessibilityChanged()
    }
    private var timeText: String { alarm.time(RegionSettings.format("jmm")) }
    /// The figures, and the half of the day apart, written smaller as on the Mac.
    private var parts: (figures: String, half: String) {
        let format = RegionSettings.format("jmm"), text = alarm.time(format)
        for symbol in [format.amSymbol ?? "AM", format.pmSymbol ?? "PM"] where !symbol.isEmpty {
            if let r = text.range(of: symbol) {
                var figures = text
                figures.removeSubrange(r)
                return (figures.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{202F}"))), symbol)
            }
        }
        return (text, "")
    }
    private var words: String {
        if let snoozed = alarm.snoozed { return tr("Snoozed until \(RegionSettings.format("jmm").string(from: snoozed))") }
        return tr("Repeat: \(alarm.summary(RegionSettings.store.settings.calendar))")
    }
    override func layout() {
        super.layout()
        let size = toggle.naturalSize()
        toggle.frame = Rect(Theme.isRightToLeft ? bounds.width - 14 - size.width : 14, bounds.height - 14 - size.height, size.width, size.height)
    }
    override func drawContent(_ canvas: Canvas) {
        let on = alarm.isWaiting, w = bounds.width - 28, ink = on ? theme.text : theme.secondaryText
        let (figures, half) = parts, big = Font(size: 32, weight: 300), small = Font(size: 17, weight: 400)
        let figureWidth = TextLayout(figures, font: big, color: ink).width
        time.draw(figures, in: Rect(14, 22, w, 40), font: big, color: ink, on: canvas)
        if !half.isEmpty { self.half.draw(half, in: Rect(14 + figureWidth + 1, 33, w - figureWidth, 24), font: small, color: ink, on: canvas) }
        label.draw(alarm.label.isEmpty ? tr("Alarm") : alarm.label, in: Rect(14, 64, w, 16), font: Font(size: 12, weight: 600), color: ink, on: canvas)
        repeats.draw(words, in: Rect(14, 80, w, 15), font: Font(size: 11), color: theme.secondaryText, on: canvas)
        sound.draw(tr("Sound: \(soundName(alarm.sound))"), in: Rect(14, 95, w, 15), font: Font(size: 11), color: theme.secondaryText, on: canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: "\(timeText), \(alarm.label.isEmpty ? tr("Alarm") : alarm.label), \(words), \(tr("Sound: \(soundName(alarm.sound))"))")
        out.actions = [.press]
        return out
    }
}

/// A row of a form as on the Mac: the name on the left, ending where the control begins.
final class FormRow: View {
    static let labelWidth = 118.0
    private let label: Label, control: View
    init(_ title: String, _ control: View) {
        label = Label(title.isEmpty ? "" : title + ":", font: Font(size: 13), alignment: .trailing)
        self.control = control
        super.init()
        addSubview(label)
        addSubview(control)
        if !title.isEmpty, control.accessibilityLabel == nil { control.accessibilityLabel = title }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 360, max(24, control.naturalSize().height)) }
    override func layout() {
        let size = control.naturalSize(), w = Self.labelWidth, x = Theme.isRightToLeft ? 0 : w + 10
        label.frame = Rect(Theme.isRightToLeft ? bounds.width - w : 0, (bounds.height - 18) / 2, w, 18)
        let cw = min(size.width, bounds.width - w - 10)
        control.frame = Rect(Theme.isRightToLeft ? bounds.width - w - 10 - cw : x, (bounds.height - size.height) / 2, cw, size.height)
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
        let parts: [NumberFields.Part] = uses24 ? [.init(tr("Hour"), 0...23, after: ":"), .init(tr("Minute"), 0...59)] : [.init(tr("Hour"), 1...12, digits: 1, after: ":"), .init(tr("Minute"), 0...59)]
        let time = NumberFields(parts, values: uses24 ? [alarm.hour, alarm.minute] : [(alarm.hour + 11) % 12 + 1, alarm.minute], font: Font(size: 44, weight: 300))
        let half = SegmentedControl([names.amSymbol, names.pmSymbol], selected: alarm.hour / 12)
        half.accessibilityLabel = tr("Half of the day")
        func changed() {
            let v = time.values
            (alarm.hour, alarm.minute) = (uses24 ? v[0] : v[0] % 12 + 12 * half.selected, v[1])
        }
        time.onChange = { _ in changed() }
        half.onChange = { _ in changed() }

        let days = DayPicker(alarm.days, region.calendar) { self.alarm.days = $0 }
        days.accessibilityLabel = tr("Repeat")
        let label = TextField(alarm.label, placeholder: tr("Alarm"))
        let sounds = SoundChoice(alarm.sound) { self.alarm.sound = $0 }
        let lengths = Array(1...15) + [20, 30]
        let snoozeLength = PopUpButton(lengths.map { tr("\($0) min") }, selected: lengths.firstIndex(of: alarm.snoozeMinutes) ?? 8) { self.alarm.snoozeMinutes = lengths[$0] }
        snoozeLength.isEnabled = alarm.canSnooze
        let snooze = Checkbox(tr("Snooze"), state: alarm.canSnooze ? .on : .off) { on in self.alarm.canSnooze = on; snoozeLength.isEnabled = on }

        let size = Size(420, 416), sheet = Window(title: isNew ? tr("New Alarm") : tr("Alarm"), size: size, minimumSize: size, kind: .sheet(on: window))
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
        let done = Button(tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (done.isDefault, cancel.isCancel) = (true, true)
        time.onEnter = save
        var buttons: [View] = [Spacer(), cancel, done]
        if !isNew {
            let id = alarm.id
            buttons.insert(Button(tr("Delete")) { [unowned sheet] in ClockSettings.store.change { $0.alarms.removeAll { $0.id == id } }; sheet.close() }, at: 0)
        }
        let clock: [View] = uses24 ? [Stack(.horizontal, [Spacer(), time, Spacer()])] : [Stack(.horizontal, [Spacer(), time, Spacer()]), Stack(.horizontal, [Spacer(), half, Spacer()])]
        let form = Stack(.vertical, spacing: 10, alignment: .fill, [FormRow(tr("Repeat"), days), FormRow(tr("Label"), Sized(label, Size(220, 24))), FormRow(tr("Sound"), sounds.popUp), FormRow("", snooze), FormRow(tr("Snooze Duration"), snoozeLength)])
        let stack = Stack(.vertical, spacing: 14, insets: Insets(top: 22, left: 20, bottom: 20, right: 20), alignment: .fill, clock + [form, Spacer(), Stack(.horizontal, spacing: 8, buttons)])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        sheet.onClose = { sounds.stop() }
        time.edit()
    }
}

/// Another view at a size of its own.
final class Sized: View {
    private let inner: View, size: Size
    init(_ inner: View, _ size: Size) { (self.inner, self.size) = (inner, size); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { size }
    override func layout() { inner.frame = bounds }
}

/// A sound for ringing, which is heard when it is chosen.
final class SoundChoice {
    /// Instead of a sound, what plays on the computer stops, as when one falls asleep to music.
    static let stopPlaying = "stop-playing"
    let popUp: PopUpButton
    private var ends: EventLoop.Timer?
    init(_ sound: String, stops: Bool = false, _ onChange: @escaping (String) -> Void) {
        let names = SoundSettings.alerts.map(\.name), all = [""] + names + (stops ? [Self.stopPlaying] : [])
        popUp = PopUpButton([tr("Morning")] + names + (stops ? [tr("Stop Playing")] : []), selected: all.firstIndex(of: sound) ?? 0)
        popUp.onChange = { [unowned self] i in
            onChange(all[i])
            guard all[i] != Self.stopPlaying else { return stop() }
            Sound.ring(all[i])
            ends?.cancel()
            ends = Application.shared.loop.schedule(after: 5) { [weak self] in self?.stop() }
        }
    }
    func stop() { if ends != nil { Sound.stopRinging() }; ends?.cancel(); ends = nil }
}
