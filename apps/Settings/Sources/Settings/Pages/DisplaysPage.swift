import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The window server writes this file.
enum DisplaySettings { static let store = SettingsStore<[String: Displays.Choice]>("displays", initial: [:]) }

/// Warmer colours in the evening. The window server reads this file, and ends what was set by hand.
struct NightLightSettings: Codable, Equatable {
    /// "off", "sun" from sunset to sunrise, or "custom".
    var schedule = "off"
    /// Minutes after midnight.
    var from = 22 * 60, to = 7 * 60
    /// 0 is a little warmer, 1 the warmest.
    var warmth = 0.5
    /// Turned on or off by hand at `since`, until the schedule says otherwise or the next morning.
    var manual: Bool?, since: Double?
    static let store = SettingsStore<NightLightSettings>("night-light", initial: .init())
}

final class DisplaysPage: Page {
    private var chosen = "", arrangement: Arrangement!, arrangementCard: Card!
    private let hint = Inset(Label(tr("Drag the displays to where they stand on your desk."), font: Font(size: 12), isSecondary: true, alignment: .center))
    private lazy var which = PopUpButton([]) { [unowned self] i in if displays.all.indices.contains(i) { chosen = displays.all[i].identity; refresh() } }
    private lazy var whichRow = Row(tr("Display"), which)
    private lazy var size = PopUpButton([]) { [unowned self] i in choose(scale: i) }
    private lazy var resolution = PopUpButton([]) { [unowned self] i in choose(resolution: i) }
    private lazy var rate = PopUpButton([]) { [unowned self] i in choose(rate: i) }
    private lazy var main = Switch { [unowned self] on in makeMain(on) }
    private lazy var light = Slider(Backlight.shared.level) { Backlight.shared.set($0) }
    private lazy var lightRow = Row(tr("Brightness"), share: 0.6, ends(light, tr("Dim"), tr("Bright")))
    private lazy var rateRow = Row(tr("Refresh rate"), rate)
    private lazy var mainRow = Row(tr("Main display"), note: tr("It has the Dock, and new windows open there."), main)
    private static let rotations = [0, 90, 180, 270]
    private lazy var turns = Switch { on in RotationSettings.store.change { $0.automatic = on } }
    private lazy var turnsRow = Row(tr("Rotate Automatically"), turns)
    private lazy var rotation = PopUpButton([tr("Standard"), "90°", "180°", "270°"]) { [unowned self] i in choose(rotation: Self.rotations[i]) }
    private lazy var useAs = PopUpButton([]) { [unowned self] i in choose(useAs: i) }
    private lazy var useAsRow = Row(tr("Use as"), useAs)
    private var mirrorChoices: [String] = []
    // Night light
    private lazy var schedule = PopUpButton([tr("Off"), tr("Sunset to Sunrise"), tr("Custom")]) { [unowned self] i in changeNight { $0.schedule = ["off", "sun", "custom"][i] } }
    private lazy var nightNow = Switch { [unowned self] on in changeNight { ($0.manual, $0.since) = (on, Date().timeIntervalSince1970) } }
    private lazy var nightNowRow = Row(tr("Now"), nightNow)
    private lazy var warmth = Slider(NightLightSettings.store.settings.warmth) { [unowned self] v in changeNight { $0.warmth = v } }
    private lazy var fromRow = Row(tr("From"), from)
    private lazy var toRow = Row(tr("To"), to)
    private lazy var from = timeFields { [unowned self] m in changeNight { $0.from = m } }
    private lazy var to = timeFields { [unowned self] m in changeNight { $0.to = m } }
    private var nightCard: Card!, nightNote: Note!
    private var scales: [Double] = [], resolutions: [[Int]] = [], rates: [Int] = []
    private weak var question: Window?
    private let left = Label("", font: Font(size: 12), isSecondary: true, alignment: .center)

    override func build() {
        arrangement = Arrangement { [unowned self] in chosen = $0; refresh() } onMove: { [unowned self] in move($0, $1, $2) }
        arrangementCard = add(nil, [Inset(Tall(arrangement, 190), Insets(0)), hint])
        (rotation.accessibilityLabel, useAs.accessibilityLabel, schedule.accessibilityLabel, nightNow.accessibilityLabel, warmth.accessibilityLabel) = (tr("Rotation"), tr("Use as"), tr("Schedule"), tr("Night Light now"), tr("Colour temperature"))
        add(nil, [whichRow, useAsRow, Row(tr("Size of text and controls"), size), Row(tr("Resolution"), resolution), rateRow, Row(tr("Rotation"), rotation), turnsRow, lightRow, mainRow],
            note: tr("The resolution that a display suggests looks sharpest. To make everything larger or smaller, change the size instead."))
        nightCard = add(tr("Night Light"), [Row(tr("Schedule"), schedule), fromRow, toRow, nightNowRow, Row(tr("Colour temperature"), share: 0.6, ends(warmth, tr("Less warm"), tr("More warm")))])
        nightNote = Note("")
        add(nightNote)
        watch(Backlight.shared.observe { [unowned self] in refresh() })
        watch(MotionSensor.shared.observe { [unowned self] in refresh() })
        Backlight.shared.look()
    }
    private var current: Displays.Display? { displays.all.first { $0.identity == chosen } }
    static func title(_ display: Displays.Display) -> String {
        display.isInternal ? tr("Built-in Display") : display.title.isEmpty ? tr("Display (\(display.name))") : display.title
    }

    override func refresh() {
        let all = displays.all
        if current == nil { chosen = all.first { $0.isMain }?.identity ?? all.first?.identity ?? "" }
        // One that shows another lies where that one does.
        arrangement.show(all.filter { $0.mirrors.isEmpty }, chosen)
        showNightLight()
        whichRow.isHidden = all.count < 2
        hint.isHidden = all.count < 2
        mainRow.isHidden = all.count < 2
        set(which, all.map(Self.title), all.firstIndex { $0.identity == chosen } ?? 0)
        guard let now = current, let mode = now.mode else { return }
        let (w, h) = (Double(mode.width), Double(mode.height))
        // With fewer points than this, windows do not fit any more.
        let possible = Array(stride(from: 1.0, through: 4, by: 0.25)).filter { $0 == 1 || w / $0 >= 960 && h / $0 >= 540 }
        scales = (possible + [now.scale, now.naturalScale]).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }.sorted(by: >)
        func text(_ scale: Double) -> String { "\(Int((w / scale).rounded())) × \(Int((h / scale).rounded()))" + (scale == now.naturalScale ? " (Default)" : "") }
        set(size, scales.map(text), scales.firstIndex(of: now.scale) ?? 0)
        resolutions = now.modes.map { [$0.width, $0.height] }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }.sorted { ($0[0] * $0[1], $0[0]) > ($1[0] * $1[1], $1[0]) }
        let best = now.modes.first(where: \.isPreferred)
        set(resolution, resolutions.map { "\($0[0]) × \($0[1])" + (best.map { [$0.width, $0.height] } == $0 ? " (Default)" : "") }, resolutions.firstIndex(of: [mode.width, mode.height]) ?? 0)
        rates = now.modes.filter { $0.width == mode.width && $0.height == mode.height }.map(\.refresh).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }.sorted(by: >)
        func hertz(_ rate: Int) -> String { rate % 1000 == 0 ? tr("\(rate / 1000) Hz") : String(format: "%.2f Hz", Double(rate) / 1000) }
        set(rate, rates.map(hertz), rates.firstIndex(of: mode.refresh) ?? 0)
        resolution.isEnabled = resolutions.count > 1
        rateRow.isHidden = rates.count < 2
        lightRow.isHidden = !now.isInternal || !Backlight.shared.exists
        light.set(Backlight.shared.level)
        main.isOn = now.isMain
        // Another one has to be chosen instead.
        main.isEnabled = !now.isMain
        rotation.selected = Self.rotations.firstIndex(of: now.rotation) ?? 0
        // Tablets turn their screen as they are held, while the keyboard is away.
        turnsRow.isHidden = !(now.isInternal || all.count == 1) || !MotionSensor.shared.exists
        turns.isOn = RotationSettings.store.settings.automatic != false
        // Only one that is a place of its own can be shown by another.
        let others = all.filter { d in d.identity != now.identity && d.mirrors.isEmpty && !all.contains(where: { o in o.mirrors == now.identity && o.identity == d.identity }) }
        mirrorChoices = others.map(\.identity)
        let showsOthers = all.contains { $0.mirrors == now.identity }
        set(useAs, [tr("Extended display")] + others.map { tr("Mirror for \(Self.title($0))") }, mirrorChoices.firstIndex(of: now.mirrors).map { $0 + 1 } ?? 0)
        useAsRow.isHidden = all.count < 2 || showsOthers && now.mirrors.isEmpty
        mainRow.isHidden = all.count < 2 || !now.mirrors.isEmpty
        showTrial()
    }
    private func set(_ button: PopUpButton, _ choices: [String], _ selected: Int) {
        if button.choices != choices { button.choices = choices }
        button.selected = selected
    }

    // MARK: Changes

    private func change(_ identity: String, trial: Bool, _ edit: (inout Displays.Choice) -> Void) {
        var choice = DisplaySettings.store.settings[identity] ?? .init()
        edit(&choice)
        displays.set([identity: choice], trial: trial)
    }
    private func choose(scale i: Int) {
        guard let now = current, scales.indices.contains(i) else { return }
        change(now.identity, trial: true) { $0.scale = scales[i] == now.naturalScale ? nil : scales[i] }
    }
    private func choose(resolution i: Int) {
        guard let now = current, resolutions.indices.contains(i) else { return }
        // The one it suggests if it has this size, or else the fastest.
        let modes = now.modes.filter { [$0.width, $0.height] == resolutions[i] }
        if let mode = modes.first(where: \.isPreferred) ?? modes.max(by: { $0.refresh < $1.refresh }) { use(mode, now) }
    }
    private func choose(rate i: Int) {
        guard let now = current, let mode = now.mode, rates.indices.contains(i) else { return }
        if let new = now.modes.first(where: { $0.width == mode.width && $0.height == mode.height && $0.refresh == rates[i] }) { use(new, now) }
    }
    private func use(_ mode: Displays.Mode, _ display: Displays.Display) {
        guard !mode.isCurrent else { return }
        change(display.identity, trial: true) { $0.mode = mode.isPreferred ? nil : [mode.width, mode.height, mode.refresh] }
    }
    private func choose(rotation degrees: Int) {
        guard let now = current, now.rotation != degrees else { return }
        change(now.identity, trial: true) { $0.rotation = degrees == 0 ? nil : degrees }
    }
    private func choose(useAs i: Int) {
        guard let now = current else { return }
        let source = i == 0 ? nil : mirrorChoices.indices.contains(i - 1) ? mirrorChoices[i - 1] : nil
        guard source != (now.mirrors.isEmpty ? nil : now.mirrors) else { return }
        change(now.identity, trial: true) { ($0.mirror, $0.main) = (source, source == nil ? $0.main : nil) }
    }
    private func makeMain(_ on: Bool) {
        guard on, let now = current else { return }
        var all = choices()
        for identity in all.keys { all[identity]!.main = identity == now.identity ? true : nil }
        displays.set(all, trial: false)
    }
    /// Those of the displays that are here, with where they are now.
    private func choices() -> [String: Displays.Choice] {
        Dictionary(displays.all.map { display in
            var choice = DisplaySettings.store.settings[display.identity] ?? .init()
            choice.position = [Int(display.frame.x), Int(display.frame.y)]
            return (display.identity, choice)
        }) { $1 }
    }
    private func move(_ identity: String, _ x: Double, _ y: Double) {
        var all = choices()
        all[identity]?.position = [Int(x.rounded()), Int(y.rounded())]
        displays.set(all, trial: false)
    }

    // MARK: Night light

    private func timeFields(_ changed: @escaping (Int) -> Void) -> NumberFields {
        let region = RegionSettings.store.settings, names = DateFormatter()
        names.locale = region.locale
        let uses24 = region.uses24Hours ?? region.regionUses24Hours
        let parts: [NumberFields.Part] = uses24 ? [.init(tr("Hour"), 0...23, after: ":"), .init(tr("Minute"), 0...59)]
            : [.init(tr("Hour"), 1...12, digits: 1, after: ":"), .init(tr("Minute"), 0...59), .init(tr("Half of the day"), [names.amSymbol, names.pmSymbol])]
        let fields = NumberFields(parts, values: uses24 ? [0, 0] : [12, 0, 0])
        fields.onChange = { (v: [Int]) in
            let hour: Int = uses24 ? v[0] : v[0] % 12 + 12 * v[2]
            changed(hour * 60 + v[1])
        }
        return fields
    }
    private func show(_ minutes: Int, in fields: NumberFields) {
        let region = RegionSettings.store.settings, (hour, minute) = (minutes / 60, minutes % 60)
        let values = region.uses24Hours ?? region.regionUses24Hours ? [hour, minute] : [(hour + 11) % 12 + 1, minute, hour / 12]
        if fields.values != values { fields.set(values) }
    }
    private func changeNight(_ edit: (inout NightLightSettings) -> Void) {
        NightLightSettings.store.change(edit)
    }
    private func showNightLight() {
        let s = NightLightSettings.store.settings, all = displays.all
        schedule.selected = ["off", "sun", "custom"].firstIndex(of: s.schedule) ?? 0
        (fromRow.isHidden, toRow.isHidden) = (s.schedule != "custom", s.schedule != "custom")
        show(s.from, in: from)
        show(s.to, in: to)
        // Set by hand, it lasts until the schedule says otherwise.
        let isOn = displays.isNightLightOn
        nightNow.isOn = isOn
        let time = DateFormatter()
        time.locale = RegionSettings.store.settings.locale
        time.setLocalizedDateFormatFromTemplate(RegionSettings.store.settings.uses24Hours ?? RegionSettings.store.settings.regionUses24Hours ? "Hm" : "hm")
        func at(_ minutes: Int) -> String { time.string(from: Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()) }
        switch (s.schedule, isOn) {
        case ("sun", true): nightNowRow.setNote(tr("Until sunrise"))
        case ("sun", false): nightNowRow.setNote(tr("From sunset"))
        case ("custom", true): nightNowRow.setNote(tr("Until \(at(s.to))"))
        case ("custom", false): nightNowRow.setNote(tr("From \(at(s.from))"))
        default: nightNowRow.setNote(isOn ? tr("Until \(at(7 * 60)) tomorrow") : "")
        }
        warmth.set(s.warmth)
        let none = !all.isEmpty && !all.contains(where: \.canWarm)
        nightNote.text = none ? tr("These displays can’t change their colours. It works with most built-in displays and monitors on a cable, not in a virtual machine.") : tr("Night Light makes the colours warmer, which can be kinder to the eyes in the evening. Screenshots stay as they are.")
        nightCard.isHidden = all.isEmpty
    }

    /// Whoever sees nothing any more cannot find a button. So it goes back by itself.
    private func showTrial() {
        left.text = tr("It goes back by itself in \(displays.trial) seconds.")
        if displays.trial == 0 {
            question?.close()
            question = nil
        } else if question == nil {
            let alert = Alert(tr("Do you want to keep it like this?"))
            alert.extra = left
            alert.button(tr("Keep")) { displays.keep() }
            alert.button(tr("Go Back"), role: .cancel) { displays.revert() }
            question = alert.show(on: owner.window)
        }
    }
}

/// The displays as they lie beside each other. They can be dragged, or moved
/// with the arrow keys.
private final class Arrangement: View {
    private var tiles: [DisplayTile] = [], all: [Displays.Display] = []
    private let onChoose: (String) -> Void, onMove: (String, Double, Double) -> Void
    init(_ onChoose: @escaping (String) -> Void, onMove: @escaping (String, Double, Double) -> Void) { (self.onChoose, self.onMove) = (onChoose, onMove); super.init() }

    func show(_ new: [Displays.Display], _ chosen: String) {
        if new != all {
            all = new
            if tiles.map(\.identity) != new.map(\.identity) {
                tiles.forEach { $0.removeFromSuperview() }
                tiles = new.map { DisplayTile($0.identity, self) }
                tiles.forEach(addSubview)
            }
            for (tile, display) in zip(tiles, new) { tile.display = display }
            setNeedsLayout()
        }
        for tile in tiles { tile.isChosen = tile.identity == chosen }
    }
    private var whole: Rect { all.dropFirst().reduce(all.first?.frame ?? Rect(0, 0, 1, 1)) { $0.union($1.frame) } }
    /// Points here for each of theirs. Some room stays for dragging one around.
    private var factor: Double { min((bounds.width - 120) / max(1, whole.width), (bounds.height - 50) / max(1, whole.height), 0.12) }
    override func layout() {
        let f = factor, w = whole, x = (bounds.width - w.width * f) / 2, y = (bounds.height - w.height * f) / 2
        for (tile, display) in zip(tiles, all) where !tile.isDragged {
            tile.frame = Rect(x + (display.frame.x - w.x) * f, y + (display.frame.y - w.y) * f, display.frame.width * f, display.frame.height * f)
        }
    }
    fileprivate var canMove: Bool { all.count > 1 }
    fileprivate func choose(_ tile: DisplayTile) { onChoose(tile.identity) }
    fileprivate func dropped(_ tile: DisplayTile) {
        let f = factor, w = whole, x = (bounds.width - w.width * f) / 2, y = (bounds.height - w.height * f) / 2
        onMove(tile.identity, w.x + (tile.frame.x - x) / f, w.y + (tile.frame.y - y) / f)
        setNeedsLayout()
    }
    /// To the other side of those that are there.
    fileprivate func move(_ tile: DisplayTile, _ key: Key) {
        guard let mine = all.first(where: { $0.identity == tile.identity }) else { return }
        let others = all.filter { $0.identity != tile.identity }
        guard let first = others.first else { return }
        let rest = others.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        switch key {
        case .left: onMove(tile.identity, rest.x - mine.frame.width, rest.y)
        case .right: onMove(tile.identity, rest.x + rest.width, rest.y)
        case .up: onMove(tile.identity, rest.x, rest.y - mine.frame.height)
        default: onMove(tile.identity, rest.x, rest.y + rest.height)
        }
    }
}

private final class DisplayTile: Control {
    let identity: String
    var display: Displays.Display? { didSet { setNeedsDisplay() } }
    var isChosen = false { didSet { if isChosen != oldValue { setNeedsDisplay() } } }
    private(set) var isDragged = false
    private unowned let owner: Arrangement
    private var grip = Point(0, 0)
    init(_ identity: String, _ owner: Arrangement) { (self.identity, self.owner) = (identity, owner); super.init() }
    override var ringRadius: Double { 6 }
    override var drawingOutset: Double { 10 }
    override func mouseDown(_ event: MouseEvent) { grip = event.location; owner.choose(self) }
    override func mouseDragged(_ event: MouseEvent) {
        guard owner.canMove else { return }
        let (dx, dy) = (event.location.x - grip.x, event.location.y - grip.y)
        guard isDragged || abs(dx) + abs(dy) > 4 else { return }
        isDragged = true
        // Its own coordinates move along with it.
        frame = Rect(max(0, min(owner.bounds.width - frame.width, frame.x + dx)), max(0, min(owner.bounds.height - frame.height, frame.y + dy)), frame.width, frame.height)
    }
    override func mouseUp(_ event: MouseEvent) {
        guard isDragged else { return }
        isDragged = false
        owner.dropped(self)
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .space: owner.choose(self)
        case .left, .right, .up, .down: if owner.canMove { owner.move(self, event.key) }
        default: return false
        }
        return true
    }
    override func draw(_ canvas: Canvas) {
        guard let display else { return }
        canvas.shadow(bounds.offsetBy(0, 1), radius: 6, blur: 4, Color(0, 0, 0, 0.25))
        canvas.fill(bounds, radius: 6, from: Color(hex: 0x7F9BFF), to: Color(hex: 0x5A58D6))
        if display.isMain { canvas.clipped(to: bounds, radius: 6) { canvas.fill(Rect(0, 0, bounds.width, 4), Color(1, 1, 1, 0.85)) } }
        canvas.stroke(bounds, radius: 6, width: 1, Color(0, 0, 0, 0.3))
        if isChosen { canvas.stroke(bounds.insetBy(-3), radius: 9, width: 2.5, theme.accent) }
        let text = TextLayout(DisplaysPage.title(display), font: Font(size: 12, weight: 600), color: Color(1, 1, 1), alignment: .center, maxLines: 2, maxWidth: bounds.width - 12)
        canvas.draw(text, at: Point(6, (bounds.height - text.height) / 2))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        guard let display else { return nil }
        var out = Accessibility(.button, label: DisplaysPage.title(display))
        out.description = display.isMain ? tr("Main display") : nil
        (out.isSelected, out.actions) = (isChosen, [.press])
        return out
    }
    override func accessibilityPress() { owner.choose(self) }
}
