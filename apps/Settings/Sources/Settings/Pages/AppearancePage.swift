import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

final class AppearancePage: Page {
    private let store = AppearanceSettings.store
    private var modes: [(AppearanceSettings.Mode, ChoiceTile)] = [], accents: [(AccentColor, ChoiceTile)] = []
    private let accentName = Label("", font: Font(size: 13), isSecondary: true)

    override func build() {
        modes = AppearanceSettings.Mode.allCases.map { mode in
            (mode, ChoiceTile(mode.title, size: Size(112, 72), caption: true, drawing: { Self.draw(mode, $0, $1) }) { [unowned self] in store.change { $0.mode = mode } })
        }
        accents = AccentColor.allCases.map { accent in
            (accent, ChoiceTile(accent.title, size: Size(22, 22), caption: false, drawing: { $0.fill($1, radius: 11, accent.color()) }) { [unowned self] in store.change { $0.accent = accent.rawValue } })
        }
        let pictures = TileRow(modes.map(\.1), spacing: 22), colors = TileRow(accents.map(\.1), spacing: 12)
        pictures.accessibilityLabel = tr("Appearance")
        colors.accessibilityLabel = tr("Accent color")
        add(nil, [Inset(Stack(.horizontal, [Spacer(), pictures, Spacer()]), Insets(top: 18, left: 12, bottom: 14, right: 12))],
            note: tr("Automatic is light during the day and dark between sunset and sunrise."))
        add(tr("Accent Color"), [Row(tr("Buttons, selections and the focus"), accentName), Inset(colors, Insets(top: 12, left: 14, bottom: 14, right: 12))])
        add(nil, [LinkRow(tr("Wallpaper")) { [unowned self] in owner.go(to: .wallpaper) }, LinkRow(tr("Reduce motion and more")) { [unowned self] in owner.go(to: .accessibility) }])
    }
    override func refresh() {
        // Without a choice of the user, it is as the computer was set up.
        let mode = store.settings.mode ?? (Theme.appearance == .dark ? .dark : .light)
        for (one, tile) in modes { tile.isChosen = one == mode }
        for (one, tile) in accents { tile.isChosen = one == Theme.accentColor }
        accentName.text = Theme.accentColor.title
    }

    /// A small window in front of a wallpaper.
    private static func draw(_ mode: AppearanceSettings.Mode, _ canvas: Canvas, _ r: Rect) {
        func half(_ isDark: Bool) {
            canvas.fill(r, radius: 8, from: Color(hex: isDark ? 0x2B2A5C : 0xA9C4FF), to: Color(hex: isDark ? 0x14142B : 0x7D82E8))
            let w = Rect(r.x + 16, r.y + 14, r.width - 26, r.height)
            canvas.fill(w, radius: 6, Color(hex: isDark ? 0x24262B : 0xF6F6F8))
            canvas.fill(Rect(w.x, w.y, 24, w.height), radius: 6, Color(hex: isDark ? 0x33363D : 0xE3E3E9))
            for (i, color) in [0xFF6259, 0xFDBD3F, 0x35C64A].enumerated() { canvas.fill(Rect(w.x + 5 + Double(i) * 6, w.y + 5, 4, 4), radius: 2, Color(hex: UInt32(color))) }
            canvas.fill(Rect(w.x + 31, w.y + 12, w.width - 42, 7), radius: 3, Theme.accentColor.color(in: isDark ? .dark : .light))
            for i in 0..<3 { canvas.fill(Rect(w.x + 31, w.y + 25 + Double(i) * 9, w.width - (i == 1 ? 58 : 48), 4), radius: 2, (isDark ? Color(1, 1, 1) : Color(0, 0, 0)).opacity(0.2)) }
        }
        canvas.clipped(to: r, radius: 8) {
            switch mode {
            case .light: half(false)
            case .dark: half(true)
            case .automatic:
                half(false)
                canvas.clipped(to: Rect(r.x + r.width / 2, r.y, r.width / 2, r.height)) { half(true) }
            }
        }
        canvas.stroke(r, radius: 8, width: 1, Theme.current.fieldBorder)
    }
}

/// One of several things that are told apart by how they look.
final class ChoiceTile: PressControl {
    let title: String
    private let size: Size, caption: Bool, drawing: (Canvas, Rect) -> Void, action: () -> Void
    var isChosen = false { didSet { if isChosen != oldValue { setNeedsDisplay() } } }
    init(_ title: String, size: Size, caption: Bool, drawing: @escaping (Canvas, Rect) -> Void, _ action: @escaping () -> Void) {
        (self.title, self.size, self.caption, self.drawing, self.action) = (title, size, caption, drawing, action)
        super.init()
    }
    override func press() { action() }
    private var area: Rect { Rect(0, 0, size.width, size.height) }
    private var radius: Double { caption ? 8 : size.height / 2 }
    override var ringRect: Rect { area.insetBy(-5) }
    override var ringRadius: Double { radius + 5 }
    override var drawingOutset: Double { 10 }
    /// Tab goes to the one in use.
    override var acceptsFocus: Bool { isEnabled && (isChosen || isFocused) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(size.width, size.height + (caption ? 24 : 0)) }
    override func draw(_ canvas: Canvas) {
        drawing(canvas, area)
        if isPressed { canvas.fill(area, radius: radius, Color(0, 0, 0, 0.16)) }
        if isChosen { canvas.stroke(area.insetBy(-3.5), radius: radius + 3.5, width: 2.5, theme.accent) }
        if caption {
            let text = TextLayout(title, font: Font(size: 12, weight: isChosen ? 600 : 400), color: theme.text, alignment: .center, maxLines: 1, maxWidth: size.width)
            canvas.draw(text, at: Point(0, size.height + 8))
        }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.radioButton, label: title)
        (out.toggle, out.actions) = (isChosen ? .on : .off, [.press])
        return out
    }
}

/// The arrow keys go from one to the next and choose it.
final class TileRow: View {
    private let tiles: [ChoiceTile], spacing: Double
    init(_ tiles: [ChoiceTile], spacing: Double) { (self.tiles, self.spacing) = (tiles, spacing); super.init(); tiles.forEach(addSubview) }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        let sizes = tiles.map { $0.naturalSize() }
        return Size(sizes.reduce(-spacing) { $0 + $1.width + spacing }, sizes.map(\.height).max() ?? 0)
    }
    override func layout() {
        var x = 0.0
        for tile in tiles {
            let size = tile.naturalSize()
            tile.frame = Rect(Theme.isRightToLeft ? bounds.width - x - size.width : x, 0, size.width, size.height)
            x += size.width + spacing
        }
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty, event.key == .left || event.key == .right, let now = tiles.firstIndex(where: \.isFocused) else { return false }
        let next = now + ((event.key == .right) != Theme.isRightToLeft ? 1 : -1)
        guard tiles.indices.contains(next) else { return true }
        tiles[next].press()
        // It can take the keyboard once it is the chosen one.
        tiles[next].isChosen = true
        window?.focus(tiles[next])
        return true
    }
    override var accessibility: Accessibility? { Accessibility(.radioGroup) }
}

final class AccessibilityPage: Page {
    private let store = AppearanceSettings.store
    private lazy var reader = Switch { [unowned self] on in store.change { $0.screenReader = on } }
    private lazy var motion = Switch { [unowned self] on in store.change { $0.reduceMotion = on } }
    private lazy var keyboard = Switch { [unowned self] on in store.change { $0.screenKeyboard = on } }
    override func build() {
        if Launcher.find("orca") != nil {
            add(tr("Screen Reader"), [Row(tr("Read the screen aloud"), note: tr("It says what is on the screen and what the keyboard does, also with a braille display."), reader)])
        }
        add(tr("Display"), [Row(tr("Reduce motion"), note: tr("Windows, menus and desktops fade or change at once instead of moving."), motion),
                        LinkRow(tr("Larger text and controls")) { [unowned self] in owner.go(to: .displays) }])
        add(tr("Keyboard and Pointer"), [Row(tr("Accessibility Keyboard"), note: tr("A keyboard on the screen, to type with the pointer or a finger. Without it, the keyboard shows by itself when a finger taps a place to type and no keyboard is at hand."), keyboard),
                                       LinkRow(tr("Key repeat and shortcuts")) { [unowned self] in owner.go(to: .keyboard) }, LinkRow(tr("Pointer speed")) { [unowned self] in owner.go(to: PointerSettings.devices.hasTrackpad ? .trackpad : .mouse) }],
            note: tr("Tab moves to every control of a window, and the space bar presses it."))
    }
    override func refresh() {
        motion.isOn = Theme.reducesMotion
        reader.isOn = store.settings.screenReader == true
        keyboard.isOn = store.settings.screenKeyboard == true
    }
}
