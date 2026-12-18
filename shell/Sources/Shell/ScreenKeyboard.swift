import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// A keyboard on the screen, along its bottom edge. It comes up by itself when a
/// finger taps a place to type and no keyboard is at hand: a tablet's keyboard
/// folded away or taken off, or a computer that has none. Settings › Accessibility
/// shows it at all times, to type with the pointer.
///
/// Its keys are those of a real keyboard, numbered as the kernel numbers them, and
/// the window server types them in the user's layout, so that each shows what it
/// types there and shortcuts work.
final class ScreenKeyboard {
    static let shared = ScreenKeyboard()
    var server: WindowServer!
    var screen: () -> Screen? = { Application.shared.screens.first }
    /// How wide a screen is in points, and its scale.
    var measure: (Screen) -> (Double, Double) = { _ in (1280, 1) }
    /// Whether it is there, for the Dock to give way.
    var onShown: (Bool) -> Void = { _ in }
    private var strip: ScreenStrip?
    private var view: KeyboardView?
    /// Its height follows the width of the screen, which changes as the screen turns.
    private var height = 0.0
    private var isTablet = false, hasKeyboard = true
    /// A place to type is in use, and a finger put it there.
    private var isTyping = false, byTouch = false
    /// Hidden with its own key, until the next place to type.
    private var dismissed = false
    private var ending: EventLoop.Timer?

    func start(_ server: WindowServer) {
        self.server = server
        server.onTabletMode = { [unowned self] on, keyboard in (isTablet, hasKeyboard) = (on, keyboard); update() }
        server.onTyping = { [unowned self] active, touched in
            if active, touched { dismissed = false }
            // Going from one place to type to the next, or a tap in the same one, ends it
            // for a moment: the keyboard stays meanwhile.
            ending?.cancel()
            guard active else {
                ending = Application.shared.loop.schedule(after: 0.25) { [unowned self] in
                    ending = nil
                    (isTyping, byTouch) = (false, false)
                    update()
                }
                return
            }
            isTyping = true
            byTouch = touched || byTouch
            update()
        }
        let layout = server.onLayout
        server.onLayout = { [unowned self] in layout(); layoutChanged() }
        let before = AppearanceSettings.store.onChange
        AppearanceSettings.store.onChange = { [unowned self] in before(); update() }
        update()
    }

    private var isAlwaysShown: Bool { AppearanceSettings.store.settings.screenKeyboard == true }
    private var isWanted: Bool {
        guard !dismissed else { return false }
        return isAlwaysShown || isTyping && byTouch && (isTablet || !hasKeyboard)
    }

    func update() {
        guard server != nil else { return }
        if isWanted { show() } else { hide() }
    }

    /// The layout changed: the keys show other letters.
    func layoutChanged() { view?.setNeedsLayout() }

    private func show() {
        guard let screen = screen() else { return hide() }
        let height = KeyboardView.height(for: measure(screen).0)
        if let strip, strip.screen === screen, height == self.height { return }
        hide()
        self.height = height
        let view = KeyboardView(server: server)
        view.onHide = { [unowned self] in dismissed = true; update() }
        guard let new = ScreenStrip(tr("Keyboard"), on: screen, edge: .bottom, depth: height, content: view) else { return }
        new.touchable = nil
        new.setReserved(height)
        onShown(true)
        new.show()
        (strip, self.view) = (new, view)
    }

    private func hide() {
        guard let strip else { return }
        view?.releaseAll()
        strip.close()
        (self.strip, view) = (nil, nil)
        onShown(false)
    }
}

/// The keys, in the rows of a Mac's keyboard.
final class KeyboardView: View {
    enum Kind: Equatable {
        /// Types what the layout says.
        case character
        /// Held as long as the finger stays: they repeat.
        case repeating
        /// Shift, Control, Option and Command hold for the next key.
        case modifier
        case capsLock
        case hide
    }
    struct Key {
        let code: UInt32
        let kind: Kind
        /// In widths of a letter key.
        let width: Double
        /// Shown instead of what the layout types.
        var symbol: Symbol? = nil
        var title: String? = nil
    }

    // Kernel numbers of keys.
    static let backspace: UInt32 = 14, tab: UInt32 = 15, enter: UInt32 = 28, leftShift: UInt32 = 42, rightShift: UInt32 = 54
    static let control: UInt32 = 29, option: UInt32 = 56, command: UInt32 = 125, rightOption: UInt32 = 100, rightCommand: UInt32 = 126
    static let space: UInt32 = 57, capsLock: UInt32 = 58, left: UInt32 = 105, right: UInt32 = 106, up: UInt32 = 103, down: UInt32 = 108

    static let rows: [[Key]] = [
        [Key(code: 41, kind: .character, width: 1)] + (2...13).map { Key(code: $0, kind: .character, width: 1) }
            + [Key(code: backspace, kind: .repeating, width: 1.5, symbol: .deleteBackward)],
        [Key(code: tab, kind: .character, width: 1.5, title: tr("tab", context: "key"))] + (16...27).map { Key(code: $0, kind: .character, width: 1) }
            + [Key(code: 43, kind: .character, width: 1)],
        [Key(code: capsLock, kind: .capsLock, width: 1.75, title: tr("caps lock", context: "key"))] + (30...40).map { Key(code: $0, kind: .character, width: 1) }
            + [Key(code: enter, kind: .character, width: 1.75, title: tr("return", context: "key"))],
        [Key(code: leftShift, kind: .modifier, width: 1.25, symbol: .shift), Key(code: 86, kind: .character, width: 1)]
            + (44...53).map { Key(code: $0, kind: .character, width: 1) } + [Key(code: rightShift, kind: .modifier, width: 1.25, symbol: .shift)],
        [Key(code: 0, kind: .hide, width: 1.25, symbol: .keyboardHide), Key(code: control, kind: .modifier, width: 1, title: "⌃"),
         Key(code: option, kind: .modifier, width: 1, title: "⌥"), Key(code: command, kind: .modifier, width: 1.25, title: "⌘"),
         Key(code: space, kind: .character, width: 4.25, title: ""), Key(code: rightCommand, kind: .modifier, width: 1.25, title: "⌘"),
         Key(code: rightOption, kind: .modifier, width: 1, title: "⌥"),
         Key(code: left, kind: .repeating, width: 1, symbol: .arrowLeft), Key(code: up, kind: .repeating, width: 1, symbol: .arrowUp),
         Key(code: down, kind: .repeating, width: 1, symbol: .arrowDown), Key(code: right, kind: .repeating, width: 1, symbol: .arrowRight)],
    ]
    /// In widths of a letter key, the longest row.
    private static let units = 15.0
    static func height(for width: Double) -> Double {
        let unit = min(64, (width - 16) / units)
        return (unit * 0.82 * 5 + 6 * 4 + 16).rounded()
    }

    private let server: WindowServer
    private let background = MaterialView(.panel)
    private var caps: [KeyCap] = []
    var onHide: () -> Void = {}
    /// Under the finger or the pointer now.
    private var pressed: KeyCap?
    /// Held for the next key, and whether twice, which keeps it.
    private var held: [UInt32: Bool] = [:]
    /// Went down with a key that repeats, to come up after it.
    private var heldWithRepeat: [UInt32] = []
    private var capsLocked = false
    private var lastShift = 0.0

    init(server: WindowServer) {
        self.server = server
        super.init()
        addSubview(background)
        accessibilityLabel = tr("Keyboard")
    }

    override var acceptsMouse: Bool { true }
    /// Each key answers a finger at once, and the next finger lets go of the last key.
    override func takesTouchDrag(at point: Point) -> Bool { true }

    override func layout() {
        background.frame = bounds
        let unit = min(64, (bounds.width - 16) / Self.units)
        let gap = 6.0, height = unit * 0.82
        let left = (bounds.width - unit * Self.units) / 2
        let keys = Self.rows.map { row in row.filter { $0.code != 86 || hasISOKey } }
        if caps.map(\.key.code) != keys.joined().map(\.code) {
            for cap in caps { cap.removeFromSuperview() }
            caps = keys.joined().map { KeyCap($0, board: self) }
            for cap in caps { addSubview(cap) }
        }
        var y = 8.0, index = 0
        for row in keys {
            // The row fills the width; the widest keys give way.
            let total = row.reduce(0) { $0 + $1.width }
            let stretch = (Self.units - total) / Double(row.filter { $0.width > 1 }.count.nonZero ?? 1)
            var x = left
            for key in row {
                let width = (key.width + (key.width > 1 ? stretch : 0)) * unit
                caps[index].frame = Rect(x + gap / 2, y, width - gap, height)
                caps[index].setNeedsDisplay()
                (x, index) = (x + width, index + 1)
            }
            y += height + gap
        }
    }

    /// Keyboards of Europe have one more key, beside the left Shift.
    /// Not when it only repeats what other keys type, as in the layouts of America.
    private var hasISOKey: Bool {
        let app = Application.shared, layout = server.layout
        guard let own = app.keyLabel(86, layout: layout, shifted: false), !own.isEmpty else { return false }
        let others = Self.rows.joined().filter { $0.kind == .character && $0.title == nil && $0.code != 86 }
        return !others.contains { key in [false, true].contains { app.keyLabel(key.code, layout: layout, shifted: $0) == own } }
    }

    // MARK: What the keys show

    private var shifted: Bool { held[Self.leftShift] != nil || held[Self.rightShift] != nil }

    fileprivate func label(of key: Key) -> String {
        if let title = key.title { return title }
        let shift = shifted || capsLocked && isLetter(key)
        return Application.shared.keyLabel(key.code, layout: server.layout, shifted: shift) ?? ""
    }
    private func isLetter(_ key: Key) -> Bool {
        let plain = Application.shared.keyLabel(key.code, layout: server.layout, shifted: false) ?? ""
        return plain.count == 1 && plain.first!.isLetter
    }
    fileprivate func isOn(_ key: Key) -> Bool { held[key.code] != nil || key.kind == .capsLock && capsLocked }
    fileprivate func isLocked(_ key: Key) -> Bool { held[key.code] == true }
    fileprivate func isPressed(_ cap: KeyCap) -> Bool { pressed === cap }

    /// What a screen reader says for a key.
    fileprivate func spokenName(of key: Key) -> String {
        switch key.code {
        case Self.backspace: tr("delete", context: "key")
        case Self.leftShift, Self.rightShift: tr("shift", context: "key")
        case Self.control: tr("control", context: "key")
        case Self.option, Self.rightOption: tr("option", context: "key")
        case Self.command, Self.rightCommand: tr("command", context: "key")
        case Self.space: tr("space", context: "key")
        case Self.left: tr("left arrow", context: "key")
        case Self.right: tr("right arrow", context: "key")
        case Self.up: tr("up arrow", context: "key")
        case Self.down: tr("down arrow", context: "key")
        case 0: tr("Hide Keyboard")
        default: label(of: key)
        }
    }

    private func redraw() { for cap in caps { cap.setNeedsDisplay() } }

    // MARK: Pressing

    private func cap(at p: Point) -> KeyCap? {
        caps.first { $0.frame.insetBy(-3, -3).contains(p) }
    }

    override func mouseDown(_ event: MouseEvent) {
        press(cap(at: event.location))
    }
    override func mouseDragged(_ event: MouseEvent) {
        let now = cap(at: event.location)
        guard now !== pressed else { return }
        // Sliding to another key: what repeats stops, and the new one is the one to type.
        if let old = pressed, old.key.kind == .repeating { letGoOfRepeat(old.key) }
        press(now)
    }
    override func mouseUp(_ event: MouseEvent) {
        guard let cap = pressed else { return }
        pressed = nil
        cap.setNeedsDisplay()
        // A key that repeats went down when it was pressed.
        if cap.key.kind == .repeating { letGoOfRepeat(cap.key) } else { use(cap.key) }
    }

    private func press(_ cap: KeyCap?) {
        pressed = cap
        cap?.setNeedsDisplay()
        guard let key = cap?.key, key.kind == .repeating else { return }
        // The held keys stay down for as long as it repeats.
        heldWithRepeat = held.keys.sorted()
        for code in heldWithRepeat { server.pressKey(code, true) }
        server.pressKey(key.code, true)
    }

    private func letGoOfRepeat(_ key: Key) {
        server.pressKey(key.code, false)
        for code in heldWithRepeat.reversed() { server.pressKey(code, false) }
        heldWithRepeat = []
        releaseModifiers()
    }

    /// The key was let go of over itself, or pressed by assistive software.
    fileprivate func use(_ key: Key) {
        switch key.kind {
        case .character, .repeating:
            withModifiers { tap(key.code) }
            releaseModifiers()
        case .modifier: hold(key)
        case .capsLock:
            capsLocked.toggle()
            tap(Self.capsLock)
            redraw()
        case .hide:
            releaseAll()
            onHide()
        }
    }

    /// Shift, Control, Option or Command are held for the next key; Shift twice in a row stays.
    private func hold(_ key: Key) {
        let now = ProcessInfo.processInfo.systemUptime
        if let locked = held[key.code] {
            if !locked, key.code == Self.leftShift || key.code == Self.rightShift, now - lastShift < 0.4 {
                held[key.code] = true
            } else {
                held[key.code] = nil
            }
        } else {
            held[key.code] = false
        }
        if key.code == Self.leftShift || key.code == Self.rightShift { lastShift = now }
        redraw()
    }

    private func tap(_ code: UInt32) {
        server.pressKey(code, true)
        server.pressKey(code, false)
    }

    /// The keys held for this one go down first and up after.
    private func withModifiers(_ body: () -> Void) {
        let codes = held.keys.sorted()
        for code in codes { server.pressKey(code, true) }
        body()
        for code in codes.reversed() { server.pressKey(code, false) }
    }

    /// Held keys are let go of after a key, unless they were pressed twice.
    private func releaseModifiers() {
        held = held.filter { $0.value }
        redraw()
    }

    /// Nothing stays down when the keyboard goes.
    func releaseAll() {
        if let cap = pressed, cap.key.kind == .repeating {
            server.pressKey(cap.key.code, false)
            for code in heldWithRepeat.reversed() { server.pressKey(code, false) }
        }
        (pressed, held, heldWithRepeat) = (nil, [:], [])
    }

    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Keyboard")) }
}

/// One key: it draws itself and tells a screen reader what it is. The keyboard
/// takes the mouse and the fingers for all of them.
private final class KeyCap: View {
    let key: KeyboardView.Key
    weak var board: KeyboardView?
    private var text = CachedText()

    init(_ key: KeyboardView.Key, board: KeyboardView) {
        (self.key, self.board) = (key, board)
        super.init()
    }

    override func draw(_ canvas: Canvas) {
        guard let board else { return }
        let dark = Theme.appearance == .dark
        let isOn = board.isOn(key)
        let fill: Color
        if board.isPressed(self) {
            fill = dark ? Color(1, 1, 1, 0.55) : Color(0.82, 0.84, 0.88)
        } else if isOn {
            fill = dark ? Color(1, 1, 1, 0.62) : Color(1, 1, 1)
        } else if key.kind == .character && key.title == nil || key.code == KeyboardView.space {
            fill = dark ? Color(1, 1, 1, 0.30) : Color(1, 1, 1, 0.92)
        } else {
            fill = dark ? Color(1, 1, 1, 0.14) : Color(0.67, 0.69, 0.73, 0.55)
        }
        canvas.shadow(bounds.offsetBy(0, 1), radius: 7, blur: 0.5, Color(0, 0, 0, dark ? 0.5 : 0.28))
        canvas.fill(bounds, radius: 7, fill)
        if let symbol = key.symbol {
            let locked = key.kind == .modifier && board.isLocked(key)
            canvas.draw(locked ? .shiftLocked : symbol, in: bounds, size: min(22, bounds.height * 0.45), weight: 1.6, theme.text)
        } else {
            let label = board.label(of: key)
            let size = key.title != nil && label.count > 1 ? min(14, bounds.height * 0.3) : min(22, bounds.height * 0.42)
            text.draw(label, in: bounds, font: Font(size: size, weight: key.title != nil ? 500 : 400), color: theme.text, alignment: .center, on: canvas)
        }
    }

    override var accessibility: Accessibility? {
        guard let board else { return nil }
        var out = Accessibility(.button, label: board.spokenName(of: key))
        out.actions = [.press]
        if key.kind == .modifier || key.kind == .capsLock { out.toggle = board.isOn(key) ? .on : .off }
        return out
    }
    override func accessibilityPress() { board?.use(key) }
}

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
