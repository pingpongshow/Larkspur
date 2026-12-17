import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Ten bands and a preamp, in decibels from −12 to 12.
struct EqualizerSetting: Codable, Equatable {
    var isOn = false, preamp = 0.0, bands = [Double](repeating: 0, count: 10)
    /// The name of the preset it was set to; empty once it is changed by hand.
    var preset = "Flat" // never shown
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isOn = (try? c.decode(Bool.self, forKey: .isOn)) ?? false
        preamp = Self.fit((try? c.decode(Double.self, forKey: .preamp)) ?? 0)
        let read = (try? c.decode([Double].self, forKey: .bands)) ?? []
        bands = (0..<10).map { read.indices.contains($0) ? Self.fit(read[$0]) : 0 }
        preset = (try? c.decode(String.self, forKey: .preset)) ?? ""
    }
    static func fit(_ v: Double) -> Double { v.isFinite ? min(max(v, -12), 12) : 0 }

    static let frequencies = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    /// As a stereo of old had them. The names are kept in English in the settings, and shown translated.
    static let presets: [(name: String, bands: [Double])] = [
        ("Acoustic", [5, 4.9, 3.95, 1.05, 2.15, 1.75, 3.5, 4.1, 3.55, 2.15]), // never shown: the key of the preset
        ("Bass Booster", [5.5, 4.25, 3.5, 2.5, 1.25, 0, 0, 0, 0, 0]), // never shown: the key of the preset
        ("Bass Reducer", [-5.5, -4.25, -3.5, -2.5, -1.25, 0, 0, 0, 0, 0]), // never shown: the key of the preset
        ("Classical", [4.75, 3.75, 3, 2.5, -1.5, -1.5, 0, 2.25, 3.25, 3.75]), // never shown: the key of the preset
        ("Dance", [3.57, 6.55, 4.99, 0, 1.92, 3.65, 5.15, 4.54, 3.59, 0]), // never shown: the key of the preset
        ("Deep", [4.95, 3.55, 1.75, 1, 2.85, 2.5, 1.45, -2.15, -3.55, -4.6]), // never shown: the key of the preset
        ("Electronic", [4.25, 3.8, 1.2, 0, -2.15, 2.25, 0.85, 1.25, 3.95, 4.8]), // never shown: the key of the preset
        ("Flat", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), // never shown: the key of the preset
        ("Hip-Hop", [5, 4.25, 1.5, 3, -1, -1, 1.5, -0.5, 2, 3]), // never shown: the key of the preset
        ("Jazz", [4, 3, 1.5, 2.25, -1.5, -1.5, 0, 1.5, 3, 3.75]), // never shown: the key of the preset
        ("Latin", [4.5, 3, 0, 0, -1.5, -1.5, -1.5, 0, 3, 4.5]), // never shown: the key of the preset
        ("Loudness", [6, 4, 0, 0, -2, 0, -1, -5, 5, 1]), // never shown: the key of the preset
        ("Lounge", [-3, -1.5, -0.5, 1.5, 4, 2.5, 0, -1.5, 2, 1]), // never shown: the key of the preset
        ("Piano", [3, 2, 0, 2.5, 3, 1.5, 3.5, 4.5, 3, 3.5]), // never shown: the key of the preset
        ("Pop", [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5]), // never shown: the key of the preset
        ("R&B", [2.62, 6.92, 5.65, 1.33, -2.19, -1.5, 2.32, 2.65, 3, 3.75]), // never shown: the key of the preset
        ("Rock", [5, 4, 3, 1.5, -0.5, -1, 0.5, 2.5, 3.5, 4.5]), // never shown: the key of the preset
        ("Small Speakers", [5.5, 4.25, 3.5, 2.5, 1.25, 0, -1.25, -2.5, -3.5, -4.25]), // never shown: the key of the preset
        ("Spoken Word", [-3.46, -0.47, 0, 0.69, 3.46, 4.61, 4.84, 4.28, 2.54, 0]), // never shown: the key of the preset
        ("Treble Booster", [0, 0, 0, 0, 0, 1.25, 2.5, 3.5, 4.25, 5.5]), // never shown: the key of the preset
        ("Treble Reducer", [0, 0, 0, 0, 0, -1.25, -2.5, -3.5, -4.25, -5.5]), // never shown: the key of the preset
        ("Vocal Booster", [-1.5, -3, -3, 1.5, 3.75, 3.75, 3, 1.5, 0, -1.5]), // never shown: the key of the preset
    ]
    static func title(_ preset: String) -> String {
        switch preset {
        case "Acoustic": tr("Acoustic"); case "Bass Booster": tr("Bass Booster"); case "Bass Reducer": tr("Bass Reducer"); case "Classical": tr("Classical")
        case "Dance": tr("Dance"); case "Deep": tr("Deep"); case "Electronic": tr("Electronic"); case "Flat": tr("Flat"); case "Hip-Hop": tr("Hip-Hop")
        case "Jazz": tr("Jazz"); case "Latin": tr("Latin"); case "Loudness": tr("Loudness"); case "Lounge": tr("Lounge"); case "Piano": tr("Piano"); case "Pop": tr("Pop")
        case "R&B": tr("R&B"); case "Rock": tr("Rock"); case "Small Speakers": tr("Small Speakers"); case "Spoken Word": tr("Spoken Word")
        case "Treble Booster": tr("Treble Booster"); case "Treble Reducer": tr("Treble Reducer"); case "Vocal Booster": tr("Vocal Booster")
        default: tr("Manual", context: "equalizer")
        }
    }
}

/// The window with the bands, as on a stereo.
enum EqualizerWindow {
    private static var window: Window?
    static var isOpen: Bool { window != nil }
    static func toggle() { if let window { window.close() } else { show() } }
    static func show() {
        if let window { return window.activate() }
        let size = Size(560, 226)
        let new = Window(title: tr("Equalizer"), size: size, minimumSize: size)
        new.onClose = { window = nil; MainMenu.refresh() }
        window = new
        fill(new)
        MainMenu.refresh()
    }
    private static func apply(_ edit: (inout EqualizerSetting) -> Void) {
        MusicSettings.change { edit(&$0.equalizer) }
        Playback.shared.tune()
    }
    private static func fill(_ window: Window) {
        let now = MusicSettings.now.equalizer
        let on = Checkbox(tr("On", context: "equalizer"), state: now.isOn ? .on : .off)
        let names = EqualizerSetting.presets.map(\.name), titles = names.map(EqualizerSetting.title)
        let preset = PopUpButton([tr("Manual", context: "equalizer")] + titles, selected: names.firstIndex(of: now.preset).map { $0 + 1 } ?? 0)
        preset.accessibilityLabel = tr("Preset")
        let pre = Band(now.preamp, tr("Preamp")), bands = (0..<10).map { Band(now.bands[$0], tr("\(EqualizerSetting.frequencies[$0]) Hz")) }
        func show(_ s: EqualizerSetting) {
            pre.set(s.preamp)
            for (b, v) in zip(bands, s.bands) { b.set(v) }
            preset.selected = names.firstIndex(of: s.preset).map { $0 + 1 } ?? 0
            for b in [pre] + bands { b.isEnabled = s.isOn }
        }
        on.onChange = { isOn in apply { $0.isOn = isOn }; show(MusicSettings.now.equalizer) }
        preset.onChange = { i in
            guard i > 0 else { return }
            apply { $0.bands = EqualizerSetting.presets[i - 1].bands; $0.preset = names[i - 1]; $0.isOn = true }
            on.state = .on
            show(MusicSettings.now.equalizer)
        }
        pre.onChange = { v in apply { $0.preamp = v } }
        for (i, b) in bands.enumerated() {
            b.onChange = { v in
                apply { $0.bands[i] = v; $0.preset = "" }
                preset.selected = 0
            }
        }
        show(now)
        let scale = Scale()
        func column(_ band: Band, _ word: String) -> View { Stack(.vertical, spacing: 4, alignment: .center, [Sized(band, Size(26, 150)), Label(word, font: Font(size: 11), isSecondary: true)]) }
        let row = Stack(.horizontal, spacing: 10, alignment: .leading, [column(pre, tr("Preamp")), Sized(scale, Size(34, 150))] + bands.enumerated().map { column($1, EqualizerSetting.frequencies[$0]) })
        let stack = Stack(.vertical, spacing: 16, insets: Insets(top: 18, left: 20, bottom: 18, right: 20), alignment: .fill, [
            Stack(.horizontal, spacing: 12, alignment: .center, [on, Spacer(), Sized(preset, Size(180, 24))]), row,
        ])
        window.content.addSubview(Filling(stack))
    }

    /// The decibels beside the bands.
    private final class Scale: View {
        private var cache = [CachedText(), CachedText(), CachedText()]
        override func draw(_ canvas: Canvas) {
            for (i, (word, y)) in [("+12 dB", 10.0), ("0 dB", bounds.height / 2), ("−12 dB", bounds.height - 10)].enumerated() { // the same in every language
                cache[i].draw(word, in: Rect(0, y - 7, bounds.width, 14), font: Font(size: 10), color: theme.secondaryText, alignment: .trailing, on: canvas)
            }
        }
        override var accessibility: Accessibility? { nil }
    }

    /// One band, slid up and down.
    final class Band: Control {
        private(set) var value: Double
        var onChange: (Double) -> Void = { _ in }
        private let label: String
        init(_ value: Double, _ label: String) { (self.value, self.label) = (EqualizerSetting.fit(value), label); super.init() }
        func set(_ v: Double) { let v = EqualizerSetting.fit(v); if v != value { value = v; setNeedsDisplay(); accessibilityChanged() } }
        private func change(_ v: Double) {
            let v = (EqualizerSetting.fit(v) * 2).rounded() / 2
            guard v != value else { return }
            set(v)
            onChange(v)
        }
        private var track: Rect { Rect(bounds.width / 2 - 2, 10, 4, bounds.height - 20) }
        private func value(at y: Double) -> Double { let t = track; return 12 - (y - t.y) / t.height * 24 }
        override func mouseDown(_ event: MouseEvent) { if isEnabled { change(value(at: event.location.y)) } }
        override func mouseDragged(_ event: MouseEvent) { if isEnabled { change(value(at: event.location.y)) } }
        override func keyDown(_ event: KeyEvent) -> Bool {
            switch event.key {
            case .up, .right: change(value + 1)
            case .down, .left: change(value - 1)
            case .pageUp: change(value + 6)
            case .pageDown: change(value - 6)
            case .home: change(12)
            case .end: change(-12)
            default: return false
            }
            return true
        }
        override var ringRect: Rect { knob }
        override var ringRadius: Double { 6 }
        override func accessibilityAdjust(up: Bool) { if isEnabled { change(value + (up ? 1 : -1)) } }
        override func accessibilitySet(_ v: Double) { if isEnabled, v.isFinite { change(v) } }
        private var knob: Rect { let t = track; return Rect(bounds.width / 2 - 9, t.y + t.height / 2 - value / 12 * t.height / 2 - 6, 18, 12) }
        override func draw(_ canvas: Canvas) {
            let t = track, middle = t.y + t.height / 2, y = middle - value / 12 * t.height / 2, knob = self.knob
            canvas.fill(t, radius: 2, theme.separator)
            canvas.fill(Rect(t.x - 5, middle - 0.5, t.width + 10, 1), theme.separator)
            if value != 0 { canvas.fill(Rect(t.x, min(y, middle), t.width, abs(y - middle)), radius: 2, isEnabled ? theme.accent : theme.disabledText) }
            canvas.shadow(knob, radius: 6, blur: 3, Color(0, 0, 0, 0.25))
            canvas.fill(knob, radius: 6, Color(1, 1, 1))
            canvas.stroke(knob.insetBy(0.25), radius: 6, width: 0.5, Color(0, 0, 0, 0.2))
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var a = Accessibility(.slider, label: label)
            a.isEnabled = isEnabled
            a.number = .init(value, -12...12, step: 1)
            a.actions = [.adjust]
            return a
        }
    }
}
