import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class AlarmPage: TilePage, ClockPage {
    private var tiles: [AlarmTile] = []
    init() { super.init(tr("Alarms"), least: 232, height: 112, none: tr("No Alarms")) }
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
        removeLabel = tr("Delete Alarm \(timeText)")
        toggle.accessibilityLabel = tr("Alarm \(timeText)")
        setNeedsDisplay()
        accessibilityChanged()
    }
    private var timeText: String { alarm.time(RegionSettings.format("jmm")) }
    private var words: String {
        if let snoozed = alarm.snoozed { return tr("Snoozed until \(RegionSettings.format("jmm").string(from: snoozed))") }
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
        label.draw(alarm.label.isEmpty ? tr("Alarm") : alarm.label, in: Rect(18, 62, w, 18), font: Font(size: 13, weight: 500), color: on ? theme.text : theme.secondaryText, on: canvas)
        summary.draw(words, in: Rect(18, 80, w, 17), font: Font(size: 11.5), color: theme.secondaryText, on: canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: "\(timeText), \(alarm.label.isEmpty ? tr("Alarm") : alarm.label), \(words)")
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
        let parts: [NumberFields.Part] = uses24 ? [.init(tr("Hour"), 0...23, after: ":"), .init(tr("Minute"), 0...59)]
            : [.init(tr("Hour"), 1...12, digits: 1, after: ":"), .init(tr("Minute"), 0...59), .init(tr("Half of the day"), [names.amSymbol, names.pmSymbol])]
        let time = NumberFields(parts, values: uses24 ? [alarm.hour, alarm.minute] : [(alarm.hour + 11) % 12 + 1, alarm.minute, alarm.hour / 12], font: Font(size: 30, weight: 400))
        time.onChange = { v in (self.alarm.hour, self.alarm.minute) = (uses24 ? v[0] : v[0] % 12 + 12 * v[2], v[1]) }

        let days = DayPicker(alarm.days, region.calendar) { self.alarm.days = $0 }
        let label = TextField(alarm.label, placeholder: tr("Alarm"))
        let sounds = SoundChoice(alarm.sound) { self.alarm.sound = $0 }
        let snooze = Switch(isOn: alarm.canSnooze) { self.alarm.canSnooze = $0 }
        let card = Card([Row(tr("Repeat"), days), Row(tr("Label"), share: 0.6, label), Row(tr("Sound"), sounds.popUp), Row(tr("Snooze"), note: tr("Rings again after 9 minutes."), snooze)])

        let size = Size(400, 388), sheet = Window(title: isNew ? tr("New Alarm") : tr("Alarm"), size: size, minimumSize: size, kind: .sheet(on: window))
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
        let done = Button(isNew ? tr("Add") : tr("Save"), style: .prominent) { save() }, cancel = Button(tr("Cancel")) { [unowned sheet] in sheet.close() }
        (done.isDefault, cancel.isCancel) = (true, true)
        time.onEnter = save
        var buttons: [View] = [Spacer(), cancel, done]
        if !isNew {
            let id = alarm.id
            buttons.insert(Button(tr("Delete")) { [unowned sheet] in ClockSettings.store.change { $0.alarms.removeAll { $0.id == id } }; sheet.close() }, at: 0)
        }
        let title = Label(isNew ? tr("New Alarm") : tr("Edit Alarm"), font: Font(size: 13, weight: 600), alignment: .center)
        title.isHeading = true
        let stack = Stack(.vertical, spacing: 16, insets: Insets(top: 18, left: 20, bottom: 20, right: 20), alignment: .fill,
                          [title, Stack(.horizontal, [Spacer(), time, Spacer()]), card, Spacer(), Stack(.horizontal, buttons)])
        stack.frame = Rect(size: size)
        sheet.content.addSubview(stack)
        sheet.onClose = { sounds.stop() }
        time.edit()
    }
}

/// A sound for ringing, which is heard when it is chosen.
final class SoundChoice {
    let popUp: PopUpButton
    private var ends: EventLoop.Timer?
    init(_ sound: String, _ onChange: @escaping (String) -> Void) {
        let names = SoundSettings.alerts.map(\.name), all = [""] + names
        popUp = PopUpButton([tr("Morning")] + names, selected: all.firstIndex(of: sound) ?? 0)
        popUp.onChange = { [unowned self] i in
            onChange(all[i])
            Sound.ring(all[i])
            ends?.cancel()
            ends = Application.shared.loop.schedule(after: 5) { [weak self] in self?.stop() }
        }
    }
    func stop() { if ends != nil { Sound.stopRinging() }; ends?.cancel(); ends = nil }
}
