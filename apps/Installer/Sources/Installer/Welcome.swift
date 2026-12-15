import Foundation
@_spi(Shell) import LarkspurKit

/// The first thing that somebody sees who starts from the stick.
final class Welcome {
    static let shared = Welcome()
    private var covers: [ScreenCover] = []

    func show() {
        Application.shared.onScreensChange = { [unowned self] in open() }
        open()
    }
    private func open() {
        guard InstallerWindow.current == nil, !isRepairing else { return }
        let screens = Application.shared.screens
        for cover in covers where !screens.contains(where: { $0 === cover.screen }) { cover.close() }
        covers.removeAll(where: \.isClosed)
        for screen in screens where !covers.contains(where: { $0.screen === screen }) {
            let view = WelcomeView(install: { [unowned self] in install() }, password: { [unowned self] in repair(Recovery.shared.password) }, version: { [unowned self] in repair(Recovery.shared.version) })
            // Not the window server's own helper: then only the installer makes sense.
            guard let cover = ScreenCover(tr("Welcome"), on: screen, content: view) else { return install() }
            view.cover = cover
            cover.setTakesKeyboard(covers.isEmpty)
            covers.append(cover)
            cover.show()
            if covers.count == 1 { view.begin() }
        }
    }
    /// The choices come back when it is over.
    private var isRepairing = false
    private func repair(_ work: (@escaping () -> Void) -> Void) {
        covers.forEach { $0.close() }
        (covers, isRepairing) = ([], true)
        work { [unowned self] in Application.shared.loop.post { self.isRepairing = false; self.open() } }
    }
    private func install() {
        covers.forEach { $0.close() }
        covers = []
        InstallerWindow.show { [unowned self] in Application.shared.loop.post { self.open() } }
    }
}

private final class WelcomeView: View {
    weak var cover: ScreenCover?
    private let flower = Flower(), title: Words, text: Words
    private let choices: [Choice], powers: [PowerButton]

    init(install: @escaping () -> Void, password: @escaping () -> Void, version: @escaping () -> Void) {
        title = Words(Recovery.isOn ? tr("Larkspur Recovery") : tr("Welcome to Larkspur"), size: 34, weight: 700)
        text = Words(Recovery.isOn ? tr("Your files stay as they are, whatever you choose here.") : tr("Look around first, or install it right away."), size: 15, weight: 500)
        choices = Recovery.isOn ? [Choice(.lock, tr("Change a Password"), tr("For somebody who can’t log in any more. An encrypted disk needs its recovery key."), password),
                                   Choice(.restart, tr("Start Another Version"), tr("Go back to the Larkspur from before the last update, or forward again."), version),
                                   Choice(.display, tr("Open the Desktop"), tr("With Disk Utility, Terminal and the browser. It runs in memory, without anything from your disk.")) { exit(0) }]
            : [Choice(.display, tr("Try Larkspur"), tr("The whole system runs from this USB stick. Nothing on this computer is changed.")) { exit(0) },
                   Choice(Symbol(path: "M10 2.8 V9.6 M7 6.8 L10 9.8 L13 6.8 M5 12 H15 A1.5 1.5 0 0 1 16.5 13.5 V15 A1.5 1.5 0 0 1 15 16.5 H5 A1.5 1.5 0 0 1 3.5 15 V13.5 A1.5 1.5 0 0 1 5 12 Z M13.6 14.2 H13.7"), tr("Install Larkspur"), tr("Put Larkspur on this computer. You choose the disk and confirm before anything is erased."), install)]
        powers = [PowerButton(tr("Restart"), .restart) { Machine.restart() }, PowerButton(tr("Shut Down"), .power) { Machine.shutDown() }]
        super.init()
        title.isHeading = true
        for view in [flower, title, text] + choices + powers as [View] { addSubview(view) }
    }
    /// As dark as the picture that the computer starts with, so that only the words come.
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, Color(0, 0, 0, 0.15)) }
    /// Return and Tab work at once.
    func begin() { cover?.focus(choices[0]) }
    override func layout() {
        let middle = bounds.width / 2, w = choices.count > 2 ? 248.0 : 264.0, h = 196.0, gap = 24.0
        let top = max(30, ((bounds.height - 470) / 2 - 20).rounded())
        flower.frame = Rect(middle - 44, top, 88, 88)
        title.frame = Rect(middle - 320, top + 104, 640, 46)
        text.frame = Rect(middle - 320, top + 152, 640, 24)
        let count = Double(choices.count), left = middle - (w * count + gap * (count - 1)) / 2, order = Theme.isRightToLeft ? Array(choices.reversed()) : choices
        for (i, choice) in order.enumerated() { choice.frame = Rect(left + Double(i) * (w + gap), top + 206, w, h) }
        for (i, power) in powers.enumerated() { power.frame = Rect(middle - 88 + Double(i) * 100, bounds.height - 92, 76, 62) }
    }
}

/// White text on the wallpaper.
private final class Words: View {
    var isHeading = false
    private let text: String, font: Font
    private var cache = CachedText()
    init(_ text: String, size: Double, weight: Int) { (self.text, font) = (text, Font(size: size, weight: weight)); super.init() }
    override var drawingOutset: Double { 24 }
    override func draw(_ canvas: Canvas) {
        // A wide one for a bright sky, a small one for the edges of the letters.
        for (blur, depth) in [(9.0, 0.45), (1.5, 0.3)] {
            canvas.shadowed(y: 1, blur: blur, Color(0.1, 0.07, 0.25, depth)) { cache.draw(text, in: bounds, font: font, color: Color(1, 1, 1), alignment: .center, on: canvas) }
        }
    }
    override var accessibility: Accessibility? { isHeading ? Accessibility(.heading, label: text) : Accessibility(.label, value: text) }
}

/// The same badge as in the picture that the computer starts with.
private final class Flower: View {
    private static let petals = Shape((0..<5).map { turn in
        let angle = Double(turn) * 2 * .pi / 5
        func at(_ x: Double, _ y: Double) -> String { String(format: "%.3f %.3f ", x * cos(angle) - y * sin(angle), x * sin(angle) + y * cos(angle)) }
        return "M" + at(0, -2.4) + "C" + at(-3.6, -4.6) + at(-3.9, -9) + at(0, -11.2) + "C" + at(3.9, -9) + at(3.6, -4.6) + at(0, -2.4) + "Z"
    }.joined())
    override var drawingOutset: Double { 20 }
    override func draw(_ canvas: Canvas) {
        let radius = bounds.width / 2
        canvas.shadow(bounds.offsetBy(0, 3), radius: radius, blur: 8, Color(0.1, 0.07, 0.25, 0.3))
        canvas.fill(bounds, radius: radius, Color(0.424, 0.357, 0.816))
        canvas.stroke(bounds.insetBy(0.5), radius: radius - 0.5, width: 1, Color(1, 1, 1, 0.45))
        let scale = bounds.width / 71 * 2.1
        canvas.mapped(to: Rect(radius, bounds.height / 2 + 1, scale, scale)) { canvas.fill(Self.petals, Color(1, 1, 1)) }
    }
}

/// One of the two ways to go on.
private final class Choice: PressControl {
    private let symbol: Symbol, title: String, action: () -> Void
    private let glass = MaterialView(.menu), face: Face, words: Label, name: Label
    private final class Face: View {
        let symbol: Symbol
        init(_ symbol: Symbol) { self.symbol = symbol; super.init() }
        override func draw(_ canvas: Canvas) {
            canvas.fill(bounds, radius: bounds.width / 2, theme.accent)
            canvas.draw(symbol, in: bounds, size: 32, weight: 1.3, theme.onAccent)
        }
    }
    init(_ symbol: Symbol, _ title: String, _ text: String, _ action: @escaping () -> Void) {
        (self.symbol, self.title, self.action, face) = (symbol, title, action, Face(symbol))
        name = Label(title, font: Font(size: 17, weight: 650), alignment: .center)
        words = Label(text, font: Font(size: 12.5), alignment: .center, maxLines: 4)
        super.init()
        glass.cornerRadius = 22
        for view in [glass, face, name, words] as [View] { view.isAccessibilityHidden = true; addSubview(view) }
    }
    override func press() { action() }
    override var ringRadius: Double { 22 }
    override func layout() {
        glass.frame = bounds
        face.frame = Rect((bounds.width - 56) / 2, 20, 56, 56)
        name.frame = Rect(12, 88, bounds.width - 24, 24)
        words.frame = Rect(20, 116, bounds.width - 40, bounds.height - 124)
    }
    override func draw(_ canvas: Canvas) { drawFocusRing(canvas) }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: title)
        (out.description, out.actions) = (words.text, [.press])
        return out
    }
}

private final class PowerButton: PressControl {
    private let symbol: Symbol, title: String, action: () -> Void
    private let glass = MaterialView(.glass), words: Words, sign: Sign
    private final class Sign: View {
        let symbol: Symbol
        init(_ symbol: Symbol) { self.symbol = symbol; super.init() }
        override func draw(_ canvas: Canvas) { canvas.draw(symbol, in: bounds, size: 18, weight: 1.5, Color(1, 1, 1)) }
    }
    init(_ title: String, _ symbol: Symbol, _ action: @escaping () -> Void) {
        (self.symbol, self.title, self.action, words, sign) = (symbol, title, action, Words(title, size: 11.5, weight: 500), Sign(symbol))
        super.init()
        glass.cornerRadius = 20
        for view in [glass, sign, words] as [View] { view.isAccessibilityHidden = true; addSubview(view) }
    }
    override func press() { action() }
    override var ringRadius: Double { 20 }
    override var ringRect: Rect { glass.frame }
    override func layout() {
        glass.frame = Rect((bounds.width - 40) / 2, 0, 40, 40)
        sign.frame = glass.frame
        words.frame = Rect(0, 45, bounds.width, 16)
    }
    override func draw(_ canvas: Canvas) { drawFocusRing(canvas) }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: title)
        out.actions = [.press]
        return out
    }
}
