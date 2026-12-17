import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The keys for sound, light and music, and the picture that shows how loud or
/// bright it is now.
final class Levels {
    static let shared = Levels()
    enum Kind { case volume, microphone, brightness, keyboardLight }
    var screen: () -> Screen? = { Application.shared.screens.first }
    var announce: (String) -> Void = { _ in }
    /// Sixteen steps, or quarters of them.
    private static let steps = 16.0, patience = 1.3
    private var repeating: EventLoop.Timer?, panel: ScreenPanel?, view: LevelView?, ends: EventLoop.Timer?

    func key(_ key: WindowServer.MediaKey, pressed: Bool, fine: Bool) {
        repeating?.cancel()
        repeating = nil
        guard pressed else {
            if key == .volumeUp || key == .volumeDown { Sound.volume.play() }
            return
        }
        let players = MediaPlayers.shared
        switch key {
        case .volumeUp: hold { [unowned self] in step(.volume, 1, fine: fine) }
        case .volumeDown: hold { [unowned self] in step(.volume, -1, fine: fine) }
        case .brightnessUp: hold { [unowned self] in step(.brightness, 1, fine: fine) }
        case .brightnessDown: hold { [unowned self] in step(.brightness, -1, fine: fine) }
        case .keyboardLightUp: hold { [unowned self] in step(.keyboardLight, 1, fine: fine) }
        case .keyboardLightDown: hold { [unowned self] in step(.keyboardLight, -1, fine: fine) }
        case .mute:
            if let output = Audio.shared.output { Audio.shared.setMuted(!output.isMuted, of: output) }
            show(.volume)
        case .muteMicrophone:
            if let input = Audio.shared.input { Audio.shared.setMuted(!input.isMuted, of: input) }
            show(.microphone)
        case .play: players.current?.playPause()
        case .stop: if let player = players.current, player.isPlaying { player.playPause() }
        case .next: players.current?.next()
        case .previous: players.current?.back()
        }
    }
    /// Goes on for as long as the key is down.
    private func hold(_ act: @escaping () -> Void) {
        act()
        repeating = Application.shared.loop.schedule(after: 0.4) { [unowned self] in
            act()
            repeating = Application.shared.loop.schedule(after: 0.06, every: 0.06, act)
        }
    }

    func step(_ kind: Kind, _ by: Int, fine: Bool) {
        let each = 1 / (Self.steps * (fine ? 4 : 1))
        func next(_ value: Double) -> Double { min(1, max(0, (value / each + Double(by)).rounded() * each)) }
        switch kind {
        case .volume: if let output = Audio.shared.output { Audio.shared.setVolume(next(output.isMuted && by > 0 ? max(output.volume - each, 0) : output.loudness), of: output) }
        case .brightness:
            Backlight.shared.look()
            Backlight.shared.set(next(Backlight.shared.level))
        case .keyboardLight:
            KeyboardLight.shared.look()
            KeyboardLight.shared.set(next(KeyboardLight.shared.level))
        case .microphone: break
        }
        show(kind)
    }

    private func show(_ kind: Kind) {
        let symbol: Symbol, level: Double?, text: String
        switch kind {
        case .volume:
            let output = Audio.shared.output, now = output?.loudness ?? 0
            (symbol, level) = (now <= 0 ? .speakerMuted : now < 0.4 ? .speakerSoft : .speaker, output == nil ? nil : now)
            text = output == nil ? tr("No Sound Output") : output!.isMuted ? tr("Muted") : tr("Volume \(Int((now * 100).rounded()))%")
        case .microphone:
            let input = Audio.shared.input, isOff = input?.isMuted ?? true
            (symbol, level) = (isOff ? .microphoneMuted : .microphone, nil)
            text = input == nil ? tr("No Microphone") : isOff ? tr("Microphone Off") : tr("Microphone On")
        case .brightness:
            guard Backlight.shared.exists else { return }
            (symbol, level) = (.sun, Backlight.shared.level)
            text = tr("Brightness \(Int((Backlight.shared.level * 100).rounded()))%")
        case .keyboardLight:
            guard KeyboardLight.shared.exists else { return }
            (symbol, level) = (.keyboardLight, KeyboardLight.shared.level)
            text = KeyboardLight.shared.level <= 0 ? tr("Keyboard Light Off") : tr("Keyboard Brightness \(Int((KeyboardLight.shared.level * 100).rounded()))%")
        }
        announce(text)
        guard let screen = screen() else { return }
        if panel == nil || panel?.screen !== screen {
            end()
            let view = LevelView()
            guard let new = ScreenPanel(tr("Level"), on: screen, size: LevelView.size, fromTop: MenuBar.height, content: view) else { return }
            new.touchable = []
            view.onGone = { [unowned self] in Application.shared.loop.schedule(after: 0) { [weak self] in self?.end() } }
            (panel, self.view) = (new, view)
            view.show(symbol, level, text)
            new.show()
        } else { view?.show(symbol, level, text) }
        ends?.cancel()
        ends = Application.shared.loop.schedule(after: Self.patience) { [unowned self] in view?.leave() }
    }
    private func end() {
        guard view?.isLeaving ?? true || panel?.screen !== screen() else { return }
        panel?.close()
        (panel, view) = (nil, nil)
    }
}

/// A small bar that drops out of the menu bar for a moment.
final class LevelView: View {
    static let size = Size(300, 96)
    private let background = MaterialView(.menu), content = Content()
    private var shown = Spring(0, response: 0.28, damping: 0.9)
    private(set) var isLeaving = false
    var onGone: () -> Void = {}
    init() {
        super.init()
        background.cornerRadius = 22
        addSubview(background)
        background.addSubview(content)
    }
    func show(_ symbol: Symbol, _ level: Double?, _ text: String) {
        (content.symbol, content.text) = (symbol, text)
        content.set(level)
        isLeaving = false
        shown.target = 1
        if Theme.reducesMotion { shown = Spring(1) }
        setNeedsLayout()
        setNeedsDisplay()
    }
    func leave() {
        isLeaving = true
        shown.target = 0
        if Theme.reducesMotion { shown = Spring(0); onGone() }
        setNeedsDisplay()
    }
    override func layout() {
        background.frame = Rect(40, -54 + 64 * shown.value, bounds.width - 80, 44)
        content.frame = background.bounds
    }
    override func animate(by dt: Double) -> Bool {
        guard !shown.isSettled else { return false }
        shown.advance(by: dt)
        setNeedsLayout()
        setNeedsDisplay()
        if isLeaving, shown.value < 0.02 { onGone() }
        return !shown.isSettled
    }
    override func draw(_ canvas: Canvas) { canvas.shadow(background.frame.offsetBy(0, 4), radius: 22, blur: 18, Color(0, 0, 0, 0.26)) }

    private final class Content: View {
        var symbol = Symbol.speaker, text = ""
        private var level: Double?, now = Spring(0, response: 0.16, damping: 1), cache = CachedText()
        func set(_ new: Double?) {
            if level == nil || Theme.reducesMotion { now = Spring(new ?? 0, response: 0.16, damping: 1) }
            level = new
            now.target = new ?? 0
            setNeedsDisplay()
        }
        override func animate(by dt: Double) -> Bool {
            guard !now.isSettled else { return false }
            now.advance(by: dt)
            setNeedsDisplay()
            return !now.isSettled
        }
        override func draw(_ canvas: Canvas) {
            let rtl = Theme.isRightToLeft, w = bounds.width
            canvas.draw(symbol, in: Rect(rtl ? w - 40 : 12, 0, 28, bounds.height), size: 22, weight: 1.7, theme.text)
            let rest = Rect(rtl ? 20 : 50, 0, w - 70, bounds.height)
            guard level != nil else { return cache.draw(text, in: rest, font: Font(size: 13, weight: 600), color: theme.text, on: canvas) }
            let track = Rect(rest.x, bounds.height / 2 - 3, rest.width, 6), done = track.width * min(1, max(0, now.value))
            canvas.fill(track, radius: 3, theme.text.opacity(0.16))
            if done > 0.5 { canvas.fill(Rect(rtl ? track.x + track.width - done : track.x, track.y, max(6, done), 6), radius: 3, theme.text.opacity(0.9)) }
        }
        override var accessibility: Accessibility? { Accessibility(.label, value: text) }
    }
}
