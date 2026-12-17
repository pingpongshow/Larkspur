import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Text on a picture, with a soft shadow so that it can be read on any.
final class Writing: View {
    var text: String { didSet { if text != oldValue { changed() } } }
    private let font: Font, strength: Double, isHeading: Bool, isAnnounced: Bool
    private var cache = CachedText(), shadow = CachedText()
    init(_ text: String = "", size: Double, weight: Int = 500, opacity: Double = 1, isHeading: Bool = false, isAnnounced: Bool = false) {
        (self.text, font, self.strength, self.isHeading, self.isAnnounced) = (text, Font(size: size, weight: weight), opacity, isHeading, isAnnounced)
        super.init()
    }
    private func changed() { setNeedsDisplay(); setNeedsLayout() }
    override var drawingOutset: Double { 4 }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let layout = TextLayout(text, font: font, color: Color(1, 1, 1), maxLines: 1, maxWidth: 1e6)
        return Size(layout.width.rounded(.up) + 2, layout.height.rounded(.up))
    }
    override func draw(_ canvas: Canvas) {
        let reach = max(1, font.size / 40)
        for (x, y) in [(0.0, reach), (-reach, 0), (reach, 0), (0, reach * 2)] {
            shadow.draw(text, in: bounds.offsetBy(x, y), font: font, color: Color(0, 0, 0, 0.10), alignment: .center, on: canvas)
        }
        cache.draw(text, in: bounds, font: font, color: Color(1, 1, 1, strength), alignment: .center, on: canvas)
    }
    override var accessibility: Accessibility? {
        guard !text.isEmpty else { return nil }
        var out = isHeading ? Accessibility(.heading, label: text) : Accessibility(.label, value: text)
        out.isAnnounced = isAnnounced
        return out
    }
}

/// A round button of glass, with its name below.
final class RoundButton: PressControl {
    private let symbol: Symbol, title: String, action: () -> Void
    private let glass = MaterialView(.glass), writing: Writing, picture: Picture
    private final class Picture: View {
        let symbol: Symbol
        init(_ symbol: Symbol) { self.symbol = symbol; super.init() }
        override func draw(_ canvas: Canvas) { canvas.draw(symbol, in: bounds, size: 18, weight: 1.5, Color(1, 1, 1)) }
    }
    static let side = 40.0, width = 76.0
    init(_ title: String, _ symbol: Symbol, _ action: @escaping () -> Void) {
        (self.title, self.symbol, self.action) = (title, symbol, action)
        (writing, picture) = (Writing(title, size: 11.5), Picture(symbol))
        super.init()
        glass.cornerRadius = Self.side / 2
        writing.isAccessibilityHidden = true
        for view in [glass, picture, writing] as [View] { addSubview(view) }
    }
    override var acceptsFocus: Bool { isEnabled }
    override var ringRadius: Double { Self.side / 2 }
    override var ringRect: Rect { glass.frame }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(Self.width, Self.side + 22) }
    override func layout() {
        glass.frame = Rect((bounds.width - Self.side) / 2, 0, Self.side, Self.side)
        picture.frame = glass.frame
        writing.frame = Rect(0, Self.side + 5, bounds.width, 16)
    }
    override func draw(_ canvas: Canvas) { drawFocusRing(canvas) }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: title)
        out.actions = [.press]
        return out
    }
}

/// Somebody else who can log in.
final class PersonButton: PressControl {
    let person: Person
    private let portrait: Portrait, writing: Writing, action: () -> Void
    static let side = 44.0, width = 96.0
    init(_ person: Person, _ action: @escaping () -> Void) {
        (self.person, self.action, portrait, writing) = (person, action, Portrait(person), Writing(person.title, size: 12))
        super.init()
        writing.isAccessibilityHidden = true
        addSubview(portrait)
        addSubview(writing)
    }
    override var acceptsFocus: Bool { isEnabled }
    override var ringRadius: Double { Self.side / 2 }
    override var ringRect: Rect { portrait.frame }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(Self.width, Self.side + 24) }
    override func layout() {
        portrait.frame = Rect((bounds.width - Self.side) / 2, 0, Self.side, Self.side)
        writing.frame = Rect(0, Self.side + 6, bounds.width, 17)
    }
    override func draw(_ canvas: Canvas) { drawFocusRing(canvas) }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: person.title)
        out.actions = [.press]
        return out
    }
}

/// Where the password goes, or a name: a pill of glass, with signs at its end.
final class Pill: View {
    let field: TextField
    private let glass = MaterialView(.glass), end = End()
    var isBusy = false { didSet { end.isBusy = isBusy; field.isEnabled = !isBusy } }
    var isCapsLocked = false { didSet { end.isCapsLocked = isCapsLocked } }
    private let shade = Shade()
    private var shake = 0.0
    /// So that white can be read on it, whatever is behind.
    private final class Shade: View {
        override func draw(_ canvas: Canvas) { canvas.fill(bounds, radius: 16, Color(0, 0, 0, 0.26)) }
    }

    init(_ placeholder: String, label: String, isSecure: Bool) {
        field = TextField(placeholder: placeholder, isSecure: isSecure, font: Font(size: 13.5), isPlain: true)
        super.init()
        glass.cornerRadius = 16
        field.accessibilityLabel = label
        for view in [glass, shade, field, end] as [View] { addSubview(view) }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(230, 32) }
    /// As a head that says no.
    func refuse() {
        shake = Theme.reducesMotion ? 0 : 1
        setNeedsDisplay()
        setNeedsLayout()
    }
    override func animate(by dt: Double) -> Bool {
        guard shake > 0 else { return false }
        shake = max(0, shake - dt / 0.45)
        setNeedsLayout()
        return shake > 0
    }
    override func layout() {
        let x = sin((1 - shake) * .pi * 7) * 10 * shake, r = bounds.offsetBy(shake > 0 ? x : 0, 0)
        let rtl = Theme.isRightToLeft, room = 30.0
        glass.frame = r
        shade.frame = r
        field.frame = Rect(r.x + (rtl ? room : 8), 2, r.width - room - 8, 28)
        end.frame = Rect(rtl ? r.x + 4 : r.x + r.width - room, 0, room - 4, 32)
    }

    private final class End: View {
        var isBusy = false { didSet { if isBusy != oldValue { setNeedsDisplay() } } }
        var isCapsLocked = false { didSet { if isCapsLocked != oldValue { setNeedsDisplay() } } }
        private var turn = 0.0
        override func animate(by dt: Double) -> Bool {
            guard isBusy else { return false }
            turn += dt
            setNeedsDisplay()
            return true
        }
        override func draw(_ canvas: Canvas) {
            let middle = Point(bounds.width / 2, bounds.height / 2)
            if isBusy {
                for i in 0..<8 {
                    let angle = Double(i) / 8 * 2 * .pi, age = (Double(i) / 8 - turn * 1.1).truncatingRemainder(dividingBy: 1)
                    let share = Theme.reducesMotion ? 0.7 : 0.25 + 0.75 * (age < 0 ? age + 1 : age)
                    canvas.fill(Rect(middle.x + cos(angle) * 6 - 1.2, middle.y + sin(angle) * 6 - 1.2, 2.4, 2.4), radius: 1.2, Color(1, 1, 1, share))
                }
            } else if isCapsLocked {
                let sign = TextLayout("⇪", font: Font(size: 15, weight: 600), color: Color(1, 1, 1, 0.85), alignment: .center, maxLines: 1, maxWidth: bounds.width)
                canvas.draw(sign, at: Point(0, (bounds.height - sign.height) / 2))
            }
        }
        override var accessibility: Accessibility? { isCapsLocked ? Accessibility(.label, value: tr("Caps Lock is on")) : nil }
    }
}

/// One screen. The clock is on all of them; the rest is where the keyboard is.
final class LockView: View {
    private let date = Writing(size: 20, weight: 600, opacity: 0.94), time = Writing(size: 104, weight: 600, opacity: 0.94, isHeading: true)
    private let portrait: Portrait, name = Writing(size: 17, weight: 600, isHeading: true), remark = Writing(size: 12.5, isAnnounced: true)
    private let pill = Pill(tr("Enter Password"), label: tr("Password"), isSecure: true), login = Pill(tr("Enter Name"), label: tr("Account name"), isSecure: false)
    private let status = StatusRow(), note = Writing(size: 13, weight: 500, opacity: 0.86)
    /// The words of whoever looks after the computer.
    var message: String { get { note.text } set { note.text = newValue; note.isHidden = newValue.isEmpty; setNeedsLayout() } }
    private var others: [PersonButton] = [], powers: [RoundButton] = []
    private let isLogin: Bool
    weak var cover: ScreenCover?
    /// Someone typed a password, for the account with this name.
    var onSubmit: (_ login: String, _ password: String) -> Void = { _, _ in }
    var onChoose: (Person) -> Void = { _ in }
    var onLayout: () -> Void { get { status.onLayout } set { status.onLayout = newValue } }

    init(_ person: Person, isLogin: Bool, powers: [RoundButton]) {
        (portrait, self.isLogin, self.powers) = (Portrait(person), isLogin, powers)
        super.init()
        portrait.isAccessibilityHidden = true
        for view in [date, time, status, portrait, name, login, pill, remark, note] + powers as [View] { addSubview(view) }
        note.isHidden = true
        show(person, others: [])
        pill.field.onSubmit = { [unowned self] in
            let name = portrait.person.isOther ? login.field.text.trimmingCharacters(in: .whitespaces) : portrait.person.login
            if name.isEmpty { cover?.focus(login.field) } else if !$0.isEmpty || !portrait.person.needsPassword || portrait.person.isOther { onSubmit(name, $0) }
            return true
        }
        login.field.onSubmit = { [unowned self] _ in cover?.focus(pill.field); return true }
        pill.field.onCancel = { [unowned self] in pill.field.text = ""; return true }
        setHasKeyboard(false)
        tick()
    }
    func show(_ person: Person, others people: [Person]) {
        portrait.person = person
        name.text = person.title
        pill.field.placeholder = person.needsPassword ? tr("Enter Password") : tr("Press Return")
        arrange()
        guard people != others.map(\.person) else { return }
        others.forEach { $0.removeFromSuperview() }
        others = people.map { person in PersonButton(person) { [unowned self] in onChoose(person) } }
        others.forEach { $0.isHidden = pill.isHidden; addSubview($0) }
        setNeedsLayout()
    }
    private var hasKeyboard = false
    func setHasKeyboard(_ has: Bool) {
        hasKeyboard = has
        arrange()
        focus()
    }
    private func arrange() {
        for view in [portrait, pill, remark, status] + powers + others as [View] { view.isHidden = !hasKeyboard }
        login.isHidden = !hasKeyboard || !portrait.person.isOther
        name.isHidden = !hasKeyboard || portrait.person.isOther
        setNeedsLayout()
    }
    func focus() {
        guard hasKeyboard, !pill.isBusy else { return }
        cover?.focus(portrait.person.isOther && login.field.text.isEmpty ? login.field : pill.field)
    }
    func setBusy(_ busy: Bool) {
        pill.isBusy = busy
        login.field.isEnabled = !busy
        focus()
    }
    func clear() { pill.field.text = ""; login.field.text = ""; remark.text = "" }
    func say(_ text: String) { remark.text = text }
    func refuse(_ text: String) {
        pill.field.text = ""
        remark.text = text
        pill.refuse()
    }
    func tick() {
        let now = Date()
        date.text = RegionSettings.format("EEEEdMMMM").string(from: now)
        // Without AM and PM, as on every big clock.
        let format = RegionSettings.format("jmm")
        format.amSymbol = ""
        format.pmSymbol = ""
        time.text = format.string(from: now).trimmingCharacters(in: .whitespaces)
    }
    func update(layout: String, isCapsLocked: Bool) {
        pill.isCapsLocked = isCapsLocked
        status.update(layout: layout)
    }

    /// A little darker than the picture, so that white can be read on it.
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, Color(0, 0, 0, 0.14))
        canvas.fill(Rect(0, bounds.height * 0.55, bounds.width, bounds.height * 0.45), from: Color(0, 0, 0, 0), to: Color(0, 0, 0, 0.30))
    }
    override func layout() {
        let (w, h) = (bounds.width, bounds.height), middle = w / 2
        func center(_ view: View, _ y: Double, _ size: Size) { view.frame = Rect((middle - size.width / 2).rounded(), y.rounded(), size.width, size.height) }
        let top = max(40, h * 0.10), dateSize = date.naturalSize()
        center(date, top, dateSize)
        center(time, top + dateSize.height - 4, time.naturalSize())
        // From the bottom up, so that it is at the same place with or without others.
        let low = h - max(34, h * 0.06) - (isLogin ? 76 : 0)
        center(remark, low - 22, Size(min(w - 40, 520), 20))
        center(pill, low - 62, pill.naturalSize())
        center(login, low - 102, login.naturalSize())
        center(name, low - 92, Size(min(w - 40, 520), 24))
        center(portrait, low - 92 - 88, Size(72, 72))
        // Where there are too many, the rest type their names: "Other…" is the last one.
        let side = PersonButton.width, room = max(1, Int((w - 40) / side)), y = low - 92 - 88 - 96
        let shown = others.count <= room ? others : Array(others.prefix(room - 1)) + others.suffix(1), row = Double(shown.count) * side
        for other in others where !shown.contains(where: { $0 === other }) { other.frame = Rect(0, 0, 0, 0) }
        for (i, other) in shown.enumerated() {
            let place = Theme.isRightToLeft ? shown.count - 1 - i : i
            other.frame = Rect((middle - row / 2 + Double(place) * side).rounded(), y.rounded(), side, other.naturalSize().height)
        }
        let all = Double(powers.count) * RoundButton.width
        for (i, power) in powers.enumerated() {
            let place = Theme.isRightToLeft ? powers.count - 1 - i : i
            power.frame = Rect((middle - all / 2 + Double(place) * RoundButton.width).rounded(), h - max(28, h * 0.04) - 62, RoundButton.width, 62)
        }
        // As on the Mac, low down: under what is said about the password, above the buttons.
        center(note, low + 4, Size(min(w - 40, note.naturalSize().width), 20))
        let size = status.naturalSize()
        status.frame = Rect(Theme.isRightToLeft ? 20 : w - 20 - size.width, 16, size.width, size.height)
    }
}

/// In the corner: the keyboard layout, which matters for a password, and the battery.
final class StatusRow: View {
    var onLayout: () -> Void = {}
    private let battery = BatteryView()
    private lazy var keyboard = LayoutButton { [unowned self] in onLayout() }
    private var watch: Observation?

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        addSubview(keyboard)
        addSubview(battery)
        keyboard.isHidden = true
        watch = Battery.shared.observe { [unowned self] in updateBattery() }
        updateBattery()
    }
    private func updateBattery() {
        let now = Battery.shared
        battery.update()
        battery.isHidden = !now.exists
        setNeedsLayout()
        superview?.setNeedsLayout()
    }
    func update(layout name: String) {
        keyboard.isHidden = name.isEmpty
        keyboard.name = name
        setNeedsLayout()
    }
    private var shown: [View] { [keyboard, battery].filter { !$0.isHidden } }
    private static let gap = 14.0
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size(max(0, shown.reduce(-Self.gap) { $0 + $1.naturalSize().width + Self.gap }), 26)
    }
    override func layout() {
        var x = 0.0
        for view in Theme.isRightToLeft ? shown.reversed() : shown {
            let size = view.naturalSize()
            view.frame = Rect(x, ((bounds.height - size.height) / 2).rounded(), size.width, size.height)
            x += size.width + Self.gap
        }
    }
}

final class BatteryView: View {
    private let percent = Writing(size: 13, weight: 600)
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        percent.isAccessibilityHidden = true
        addSubview(percent)
    }
    func update() {
        percent.text = Battery.shared.percent
        setNeedsDisplay()
    }
    private static let drawing = BatteryGlyph.size.width + BatteryGlyph.tip
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(percent.naturalSize().width + 5 + Self.drawing, 20) }
    override func layout() {
        let size = percent.naturalSize()
        percent.frame = Rect(Theme.isRightToLeft ? Self.drawing + 5 : 0, ((bounds.height - size.height) / 2).rounded(), size.width, size.height)
    }
    override func draw(_ canvas: Canvas) {
        BatteryGlyph.draw(canvas, at: Point(Theme.isRightToLeft ? BatteryGlyph.tip : bounds.width - Self.drawing, (bounds.height - BatteryGlyph.size.height) / 2), Color(1, 1, 1))
    }
    override var accessibility: Accessibility? { Accessibility(.label, value: tr("Battery \(Battery.shared.percent), \(Battery.shared.summary)")) }
}

/// Says which layout the keyboard has. A click takes the next one.
final class LayoutButton: PressControl {
    var name = "" { didSet { if name != oldValue { writing.text = name; setNeedsLayout() } } }
    private let writing = Writing(size: 13, weight: 600), action: () -> Void
    init(_ action: @escaping () -> Void) {
        self.action = action
        super.init()
        writing.isAccessibilityHidden = true
        addSubview(writing)
    }
    override var acceptsFocus: Bool { isEnabled }
    override var ringRadius: Double { 6 }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(writing.naturalSize().width + 14, 24) }
    override func layout() {
        let size = writing.naturalSize()
        writing.frame = Rect(7, ((bounds.height - size.height) / 2).rounded(), size.width, size.height)
    }
    override func draw(_ canvas: Canvas) {
        canvas.stroke(bounds, radius: 6, width: 1, Color(1, 1, 1, 0.5))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: tr("Keyboard layout: \(name)"))
        out.actions = [.press]
        return out
    }
}
