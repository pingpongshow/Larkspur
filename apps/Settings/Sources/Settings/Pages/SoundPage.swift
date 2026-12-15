import Foundation
@_spi(Shell) import LarkspurKit
@_spi(Shell) import LarkspurSystem

final class SoundPage: Page {
    private let store = SoundSettings.store, audio = Audio.shared
    private let alerts = SoundSettings.alerts
    private var list: TableView!, demo: EventLoop.Timer?
    private var outputs: Card!, inputs: Card!, shown: [Audio.Device]?
    private let noOutput = Row(tr("No speakers or headphones are connected")), noInput = Row(tr("No microphone is connected"))
    private lazy var volume = Slider(audio.output?.loudness ?? 0) { [unowned self] in if let output = audio.output { audio.setVolume($0, of: output) } }
    private lazy var gain = Slider(audio.input?.loudness ?? 0) { [unowned self] in if let input = audio.input { audio.setVolume($0, of: input) } }
    private lazy var volumeRow = Row(tr("Output volume"), share: 0.6, ends(volume, tr("Off"), tr("Loud")))
    private lazy var gainRow = Row(tr("Input volume"), share: 0.6, ends(gain, tr("Off"), tr("Loud")))
    private lazy var alertVolume = Slider(store.settings.alertVolume) { [unowned self] v in store.change { $0.alertVolume = v }; play(after: 0.25) }
    private lazy var effects = Switch { [unowned self] on in store.change { $0.effects = on } }
    private lazy var startup = Switch { [unowned self] on in store.change { $0.startup = on } }
    deinit { demo?.cancel() }

    override func build() {
        outputs = add(tr("Output"), [volumeRow])
        inputs = add(tr("Input"), [gainRow])
        let names = alerts.map(\.name)
        list = TableView(list: names.count, style: .plain) { names[$0] }
        list.accessibilityLabel = tr("Alert sound")
        list.onSelect = { [unowned self] rows in
            // Not when the setting was changed elsewhere and the list only follows.
            guard let i = rows.first, alerts.indices.contains(i), alerts[i].name != store.settings.alert else { return }
            store.change { $0.alert = alerts[i].name }
            play(after: 0)
        }
        add(tr("Alert Sound"), [Inset(Tall(list, 24 * Double(max(1, names.count)))), Row(tr("Alert volume"), share: 0.6, ends(alertVolume, tr("Off"), tr("Loud"))), Row(tr("Play sound effects"), effects), Row(tr("Play sound at login"), startup)])
        watch(audio.observe { [unowned self] in refresh() })
    }
    private func play(after delay: Double) {
        demo?.cancel()
        demo = Application.shared.loop.schedule(after: delay) { [unowned self] in
            let settings = store.settings
            guard settings.alertVolume > 0, let file = alerts.first(where: { $0.name == settings.alert })?.file else { return }
            Sound.preview(file, volume: settings.alertVolume)
        }
    }
    override func refresh() {
        let now = store.settings
        if let i = alerts.firstIndex(where: { $0.name == now.alert }), list.selectedRows != [i] { list.selectedRows = [i] }
        alertVolume.set(now.alertVolume)
        (effects.isOn, startup.isOn) = (now.effects, now.startup)
        volume.set(audio.output?.loudness ?? 0)
        gain.set(audio.input?.loudness ?? 0)
        // Not for a mere change of how loud it is, as the mouse may be at a row.
        let devices = (audio.outputs + audio.inputs).map { var d = $0; (d.volume, d.isMuted) = (0, false); return d }
        guard devices != shown else { return }
        shown = devices
        func rows(_ all: [Audio.Device], _ current: Audio.Device?, _ level: View, _ none: View) -> [View] {
            guard !all.isEmpty else { return [none] }
            return all.map { device in
                let symbol: Symbol = switch device.kind {
                case .headphones: .headphones
                case .microphone: .microphone
                case .display: .display
                case .speaker, .usb: .speaker
                }
                return PickRow(device.title, symbol, isChosen: device.name == current?.name) { [unowned self] in audio.use(device) }
            } + [level]
        }
        outputs.show(rows(audio.outputs, audio.output, volumeRow, noOutput))
        inputs.show(rows(audio.inputs, audio.input, gainRow, noInput))
    }
}

/// Keeps a view at one height.
final class Tall: View {
    private let inner: View, height: Double
    init(_ inner: View, _ height: Double) { (self.inner, self.height) = (inner, height); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, height) }
    override func layout() { inner.frame = bounds }
}

/// One of several on a card.
final class PickRow: PressControl {
    private let row: Row, title: String, isChosen: Bool, action: () -> Void
    init(_ title: String, _ symbol: Symbol, isChosen: Bool, _ action: @escaping () -> Void) {
        (self.title, self.isChosen, self.action) = (title, isChosen, action)
        row = Row(title, icon: Mark(symbol, isOn: isChosen))
        super.init()
        row.isAccessibilityHidden = true
        addSubview(row)
    }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { row.naturalSize(forWidth: width) }
    override func layout() { row.frame = bounds }
    override var ringRect: Rect { bounds.insetBy(2) }
    override func draw(_ canvas: Canvas) {
        if isPressed { canvas.fill(bounds.insetBy(3), radius: 7, theme.text.opacity(0.07)) }
        if isChosen { canvas.draw(.check, in: Rect(Theme.isRightToLeft ? 12 : bounds.width - 30, 0, 18, bounds.height), size: 15, weight: 1.8, theme.accent) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.radioButton, label: title)
        (out.toggle, out.actions) = (isChosen ? .on : .off, [.press])
        return out
    }
}
