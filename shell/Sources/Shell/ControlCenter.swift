import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be opened from the end of the menu bar, besides the notifications.
enum StatusPage: String, CaseIterable, Codable {
    case sound, bluetooth, battery, wiFi, control
    var title: String {
        switch self {
        case .sound: "Sound"
        case .bluetooth: "Bluetooth"
        case .battery: "Battery"
        case .wiFi: "Wi-Fi"
        case .control: "Control Center"
        }
    }
}

/// Switches and sliders for what is used most, and a page for each with more.
final class ControlCenter: View {
    static let width = 320.0
    private let first: StatusPage
    private var page: StatusPage, content: ControlPage!
    /// Opens the window with all choices for sounds.
    var openSound: () -> Void = {}
    var focus: (View) -> Void = { _ in }

    init(_ page: StatusPage) {
        (first, self.page) = (page, page)
        super.init()
        show(page)
    }
    private func show(_ new: StatusPage) {
        content?.removeFromSuperview()
        page = new
        content = switch new {
        case .control: ControlOverview()
        case .wiFi: WiFiPage()
        case .bluetooth: BluetoothPage()
        case .sound: SoundPage()
        case .battery: BatteryPage()
        }
        content.center = self
        addSubview(content)
        if first == .control, new != .control { content.onBack = { [unowned self] in show(.control) } }
        content.build()
        content.refresh()
        setNeedsLayout()
        setNeedsDisplay()
    }
    func go(to page: StatusPage) { show(page) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { content.naturalSize(forWidth: width) }
    override func layout() { content.frame = bounds }
}

/// One page: rows below one another.
class ControlPage: View {
    unowned var center: ControlCenter!
    var onBack: (() -> Void)?
    private(set) var stack = Stack(.vertical, spacing: 10, insets: Insets(14))
    private var observations: [Observation] = []

    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); addSubview(stack) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
    override func layout() { stack.frame = bounds }
    /// Puts in what is always there.
    func build() {}
    /// Something has changed.
    func refresh() {}
    func watch(_ observation: Observation) { observations.append(observation) }

    /// The title, with a way back and maybe a switch.
    func addTitle(_ text: String, _ control: View? = nil) {
        let title = Label(text, font: Font(size: 15, weight: 700))
        title.isHeading = true
        let row = Stack(.horizontal, spacing: 8, [])
        if let onBack {
            let back = RoundButton(.back, "Back", isPlain: true)
            back.action = onBack
            row.addSubview(back)
        }
        row.addSubview(title)
        row.addSubview(Spacer())
        if let control { control.accessibilityLabel = text; row.addSubview(control) }
        stack.addSubview(row)
    }
    func small(_ text: String) -> Label { Label(text, font: Font(size: 11.5, weight: 600), isSecondary: true) }
    /// Above a group of rows in a list.
    func heading(_ text: String) -> View { Stack(.vertical, insets: Insets(top: 8, left: 6, bottom: 3, right: 6), [small(text)]) }
}

/// A rounded area for what belongs together.
final class Tile: View {
    let stack: Stack
    init(spacing: Double = 6, insets: Insets = Insets(top: 10, left: 12, bottom: 10, right: 12), _ views: [View]) {
        stack = Stack(.vertical, spacing: spacing, insets: insets, views)
        super.init()
        addSubview(stack)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
    override func layout() { stack.frame = bounds }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, radius: 14, theme.text.opacity(0.06)) }
}

/// A round switch with what it is for and how it stands. A press on the words
/// leads to more.
final class SwitchRow: PressControl {
    let button: RoundButton
    private let title: String
    var status = "" { didSet { if status != oldValue { setNeedsDisplay() } } }
    private let more: (() -> Void)?
    private var cache = (CachedText(), CachedText()), isLit = false
    init(_ symbol: Symbol, _ title: String, toggle: @escaping () -> Void, more: (() -> Void)? = nil) {
        button = RoundButton(symbol, title)
        (self.title, self.more) = (title, more)
        super.init()
        button.action = toggle
        addSubview(button)
    }
    override func press() { if let more { more() } else { button.action() } }
    override func mouseInside(_ isInside: Bool) { isLit = isInside; setNeedsDisplay() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 140, 40) }
    override func layout() { button.frame = Rect(Theme.isRightToLeft ? bounds.width - 32 : 0, 4, 32, 32) }
    override func draw(_ canvas: Canvas) {
        let w = bounds.width - 42 - (more != nil ? 14 : 0), rtl = Theme.isRightToLeft, x = rtl ? bounds.width - 42 - w : 42
        cache.0.draw(title, in: Rect(x, status.isEmpty ? 0 : 3, w, status.isEmpty ? bounds.height : 18), font: Font(size: 13, weight: 600), color: theme.text, on: canvas)
        if !status.isEmpty { cache.1.draw(status, in: Rect(x, 20, w, 16), font: Font(size: 11.5), color: theme.secondaryText, on: canvas) }
        if more != nil { canvas.draw(.forward, in: Rect(rtl ? 0 : bounds.width - 12, 0, 12, bounds.height), size: 12, weight: 1.5, theme.text.opacity(isLit ? 0.8 : 0.35)) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        guard more != nil else { return nil }
        var out = Accessibility(.button, label: "\(title) Details")
        out.description = status
        out.actions = [.press]
        return out
    }
    override var acceptsFocus: Bool { more != nil && super.acceptsFocus }
}

/// A line of a list that can be chosen.
final class ChoiceRow: PressControl {
    private let title: String, detail: String, drawing: (Canvas, Rect, Color) -> Void, trailing: Symbol?, onPress: () -> Void
    var menuOf: (() -> Menu?)?
    private let isChosen: Bool, isBusy: Bool
    private var cache = (CachedText(), CachedText()), isLit = false, turn = 0.0
    init(_ title: String, detail: String = "", isChosen: Bool = false, isBusy: Bool = false, trailing: Symbol? = nil,
         drawing: @escaping (Canvas, Rect, Color) -> Void, onPress: @escaping () -> Void) {
        (self.title, self.detail, self.isChosen, self.isBusy, self.trailing, self.drawing, self.onPress) = (title, detail, isChosen, isBusy, trailing, drawing, onPress)
        super.init()
    }
    convenience init(_ title: String, detail: String = "", symbol: Symbol, isChosen: Bool = false, isBusy: Bool = false, onPress: @escaping () -> Void) {
        self.init(title, detail: detail, isChosen: isChosen, isBusy: isBusy, drawing: { $0.draw(symbol, in: $1, size: 17, weight: 1.4, $2) }, onPress: onPress)
    }
    override func press() { onPress() }
    override func mouseInside(_ isInside: Bool) { isLit = isInside; setNeedsDisplay() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, 34) }
    override func menu(for event: MouseEvent) -> Menu? { menuOf?() }
    override func animate(by dt: Double) -> Bool {
        let ring = super.animate(by: dt)
        guard isBusy else { return ring }
        turn += dt
        setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) {
        if isLit || isPressed { canvas.fill(bounds, radius: 9, theme.text.opacity(isPressed ? 0.14 : 0.07)) }
        let rtl = Theme.isRightToLeft, w = bounds.width
        let round = Rect(rtl ? w - 32 : 6, 4, 26, 26)
        canvas.fill(round, radius: 13, isChosen ? theme.accent : theme.text.opacity(0.10))
        let strength = isBusy ? 0.35 + 0.65 * abs(sin(turn * 3)) : 1
        drawing(canvas, round, (isChosen ? theme.onAccent : theme.text).opacity(strength))
        let end = trailing == nil ? 10.0 : 30, second = detail.isEmpty ? 0 : min(110, TextLayout(detail, font: Font(size: 11.5), color: theme.text).width.rounded(.up) + 2)
        let room = w - 42 - end - (second > 0 ? second + 8 : 0)
        func place(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? w - x - width : x, 0, width, bounds.height) }
        cache.0.draw(title, in: place(42, room), font: Font(size: 13, weight: isChosen ? 600 : 400), color: theme.text, on: canvas)
        if second > 0 { cache.1.draw(detail, in: place(w - end - second, second), font: Font(size: 11.5), color: theme.secondaryText, alignment: .trailing, on: canvas) }
        if let trailing { canvas.draw(trailing, in: place(w - 28, 20), size: 14, weight: 1.3, theme.secondaryText) }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: title)
        out.description = detail.isEmpty ? nil : detail
        out.actions = [.press]
        out.isSelected = isChosen
        return out
    }
}

/// A slider between two drawings.
final class LevelRow: View {
    let slider: Slider
    private let low: Symbol, high: Symbol
    init(_ title: String, _ low: Symbol, _ high: Symbol, _ value: Double, onChange: @escaping (Double) -> Void) {
        (self.low, self.high) = (low, high)
        slider = Slider(value, onChange: onChange)
        super.init()
        slider.accessibilityLabel = title
        addSubview(slider)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 200, 24) }
    override func layout() { slider.frame = Rect(26, 1, bounds.width - 52, 22) }
    override func draw(_ canvas: Canvas) {
        let start = Rect(0, 0, 20, 24), end = Rect(bounds.width - 20, 0, 20, 24), rtl = Theme.isRightToLeft
        canvas.draw(low, in: rtl ? end : start, size: 15, weight: 1.4, theme.secondaryText)
        canvas.draw(high, in: rtl ? start : end, size: 18, weight: 1.4, theme.secondaryText)
    }
}

// MARK: The overview

final class ControlOverview: ControlPage {
    private let network = Network.shared, bluetooth = Bluetooth.shared, audio = Audio.shared, light = Backlight.shared
    private let battery = Battery.shared, players = MediaPlayers.shared, notices = Notifications.shared
    private var wiFi: SwitchRow!, wired: SwitchRow!, blue: SwitchRow!, focus: SwitchRow!, power: SwitchRow!
    private var connections: Tile!, quiet: Tile!, display: Tile!, sound: Tile!, music: PlayerTile!
    private var brightness: LevelRow!, volume: LevelRow!

    override func build() {
        wiFi = SwitchRow(.wiFi, "Wi-Fi", toggle: { [unowned self] in network.setWiFi(on: !network.isWiFiOn) }, more: { [unowned self] in center.go(to: .wiFi) })
        blue = SwitchRow(.bluetooth, "Bluetooth", toggle: { [unowned self] in bluetooth.set(on: !bluetooth.isOn) }, more: { [unowned self] in center.go(to: .bluetooth) })
        wired = SwitchRow(.wired, "Network", toggle: {})
        wired.button.isEnabled = false
        focus = SwitchRow(.moon, "Do Not Disturb", toggle: { [unowned self] in notices.setFocused(!notices.isFocused) }, more: { [unowned self] in notices.focusMenu.open(below: focus) })
        power = SwitchRow(.bolt, "Battery", toggle: { [unowned self] in center.go(to: .battery) }, more: { [unowned self] in center.go(to: .battery) })
        connections = Tile([wiFi, wired, blue])
        quiet = Tile([focus, power])
        brightness = LevelRow("Brightness", .sun, .sun, light.level) { [unowned self] in light.set($0) }
        display = Tile([small("Display"), brightness])
        volume = LevelRow("Volume", .speakerEmpty, .speaker, audio.output?.loudness ?? 0) { [unowned self] in if let output = audio.output { audio.setVolume($0, of: output) } }
        let more = RoundButton(.headphones, "Sound Details", isPlain: true)
        more.action = { [unowned self] in center.go(to: .sound) }
        sound = Tile(spacing: 0, insets: Insets(top: 6, left: 12, bottom: 10, right: 12), [Stack(.horizontal, spacing: 6, [small("Sound"), Spacer(), more]), volume])
        music = PlayerTile()
        for view in [connections, quiet, display, sound, music] as [View] { stack.addSubview(view) }
        light.look()
        for one in [network.observe { [unowned self] in refresh() }, bluetooth.observe { [unowned self] in refresh() }, audio.observe { [unowned self] in refresh() },
                    light.observe { [unowned self] in refresh() }, battery.observe { [unowned self] in refresh() }, players.observe { [unowned self] in refresh() }] { watch(one) }
    }

    override func refresh() {
        wiFi.isHidden = !network.hasWiFi
        wiFi.button.isOn = network.isWiFiOn
        wiFi.status = StatusText.wiFi(network)
        wired.isHidden = network.wiredState == .none && network.hasWiFi || !network.exists
        wired.button.isOn = network.wiredState == .connected
        wired.status = network.wiredState == .connected ? "Connected by cable" : network.wiredState == .connecting ? "Connecting…" : "Not connected"
        blue.isHidden = !bluetooth.exists
        blue.button.isOn = bluetooth.isOn
        blue.status = StatusText.bluetooth(bluetooth)
        connections.isHidden = wiFi.isHidden && wired.isHidden && blue.isHidden
        focus.button.isOn = notices.isFocused
        focus.status = notices.focusSummary
        power.isHidden = !battery.exists
        power.status = battery.exists ? "\(battery.percent), \(battery.summary)" : ""
        power.button.isOn = battery.isPluggedIn
        display.isHidden = !light.exists
        brightness.slider.set(light.level)
        volume.slider.set(audio.output?.loudness ?? 0)
        volume.slider.isEnabled = audio.output != nil
        music.show(players.current)
        stack.setNeedsLayout()
    }
}

enum StatusText {
    static func wiFi(_ network: Network) -> String {
        if network.isWiFiBlocked { return "Turned off by a switch" }
        guard network.isWiFiOn else { return "Off" }
        if network.wiFiState == .connecting { return "Connecting…" }
        guard let now = network.currentWiFi else { return "Not connected" }
        return network.needsSignIn ? "\(now.name), sign in needed" : now.name
    }
    static func bluetooth(_ bluetooth: Bluetooth) -> String {
        guard bluetooth.isOn else { return "Off" }
        let connected = bluetooth.devices.filter(\.isConnected)
        return connected.isEmpty ? "On" : connected.count == 1 ? connected[0].name : "\(connected.count) devices"
    }
}

/// What plays now.
final class PlayerTile: View {
    private let title = Label("", font: Font(size: 13, weight: 600)), artist = Label("", font: Font(size: 12), isSecondary: true)
    private let back = RoundButton(.skipBack, "Previous", isPlain: true), play = RoundButton(.play, "Play", isPlain: true), next = RoundButton(.skipForward, "Next", isPlain: true)
    private var player: MediaPlayers.Player?, art: Image?, artAddress = ""
    init() {
        super.init()
        for view in [title, artist, back, play, next] as [View] { addSubview(view) }
        back.action = { [unowned self] in player?.back() }
        play.action = { [unowned self] in player?.playPause() }
        next.action = { [unowned self] in player?.next() }
    }
    func show(_ new: MediaPlayers.Player?) {
        player = new
        isHidden = new == nil
        guard let new else { return }
        (title.text, artist.text) = (new.title, new.artist)
        play.symbol = new.isPlaying ? .pause : .play
        play.accessibilityLabel = new.isPlaying ? "Pause" : "Play"
        (back.isEnabled, next.isEnabled) = (new.canGoBack, new.canGoNext)
        if new.art != artAddress {
            (artAddress, art) = (new.art, nil)
            // Only from this computer: looking one up would tell others what is played.
            if let url = URL(string: new.art), url.isFileURL {
                let (address, path) = (new.art, url.path)
                Application.shared.loop.inBackground({ () -> Image? in
                    let about = try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath)
                    guard about?[.type] as? FileAttributeType == .typeRegular, (about?[.size] as? Int ?? .max) < 20 << 20 else { return nil }
                    return Image(path: path, fitting: 160, 160)
                }) { [weak self] image in
                    guard let self, artAddress == address else { return }
                    art = image
                    setNeedsDisplay()
                }
            }
        }
        setNeedsDisplay()
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, 64) }
    override func layout() {
        let w = bounds.width, rtl = Theme.isRightToLeft
        func place(_ x: Double, _ y: Double, _ width: Double, _ h: Double) -> Rect { Rect(rtl ? w - x - width : x, y, width, h) }
        title.frame = place(64, artist.text.isEmpty ? 23 : 14, w - 64 - 106, 18)
        artist.frame = place(64, 33, w - 64 - 106, 16)
        for (i, button) in [back, play, next].enumerated() { button.frame = place(w - 102 + Double(i) * 32, 17, 30, 30) }
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 14, theme.text.opacity(0.06))
        let r = Rect(Theme.isRightToLeft ? bounds.width - 54 : 10, 10, 44, 44)
        if let art {
            let fit = max(44 / Double(art.width), 44 / Double(art.height)), w = Double(art.width) * fit, h = Double(art.height) * fit
            canvas.clipped(to: r, radius: 8) { canvas.draw(art, in: Rect(r.x + (44 - w) / 2, r.y + (44 - h) / 2, w, h)) }
        } else {
            canvas.fill(r, radius: 8, theme.text.opacity(0.10))
            canvas.draw(.speaker, in: r, size: 22, weight: 1.4, theme.secondaryText)
        }
    }
}

// MARK: Sound

final class SoundPage: ControlPage {
    private let audio = Audio.shared
    private var volume: LevelRow!, lists = Stack(.vertical, spacing: 2)
    private var shown: [Audio.Device] = []
    override func build() {
        addTitle("Sound")
        volume = LevelRow("Volume", .speakerEmpty, .speaker, audio.output?.loudness ?? 0) { [unowned self] in if let output = audio.output { audio.setVolume($0, of: output) } }
        stack.addSubview(volume)
        stack.addSubview(lists)
        let all = TextButton("Sound Settings…")
        all.action = { [unowned self] in center.openSound() }
        stack.addSubview(Stack(.horizontal, [all, Spacer()]))
        watch(audio.observe { [unowned self] in refresh() })
    }
    override func refresh() {
        volume.slider.set(audio.output?.loudness ?? 0)
        volume.slider.isEnabled = audio.output != nil
        // Not for a mere change of how loud it is, as the mouse may be at a row.
        func plain(_ devices: [Audio.Device]) -> [Audio.Device] { devices.map { var d = $0; (d.volume, d.isMuted) = (0, false); return d } }
        let new = plain(audio.outputs + audio.inputs)
        guard new != shown || lists.subviews.isEmpty else { return }
        shown = new
        lists.subviews.forEach { $0.removeFromSuperview() }
        func add(_ title: String, _ devices: [Audio.Device], _ current: String?) {
            guard !devices.isEmpty else { return }
            lists.addSubview(heading(title))
            for device in devices {
                let symbol: Symbol = switch device.kind {
                case .speaker, .usb: .speaker
                case .headphones: .headphones
                case .display: .display
                case .microphone: .microphone
                }
                lists.addSubview(ChoiceRow(device.title, symbol: symbol, isChosen: device.name == current) { [unowned self] in audio.use(device) })
            }
        }
        add("Output", audio.outputs, audio.output?.name)
        add("Input", audio.inputs, audio.input?.name)
        if shown.isEmpty { lists.addSubview(Label("No sound devices were found.", font: Font(size: 13), isSecondary: true)) }
    }
}

// MARK: Battery

final class BatteryPage: ControlPage {
    private let battery = Battery.shared, modes = PowerModes.shared
    private let status = Label("", font: Font(size: 13), isSecondary: true), percent = Label("", font: Font(size: 15, weight: 600)), list = Stack(.vertical, spacing: 2)
    override func build() {
        addTitle("Battery", percent)
        stack.addSubview(status)
        stack.addSubview(list)
        watch(battery.observe { [unowned self] in refresh() })
        watch(modes.observe { [unowned self] in refresh() })
    }
    override func refresh() {
        percent.text = battery.percent
        status.text = battery.summary
        list.subviews.forEach { $0.removeFromSuperview() }
        list.isHidden = modes.all.isEmpty
        guard !modes.all.isEmpty else { return }
        list.addSubview(heading("Energy"))
        for mode in modes.all {
            list.addSubview(ChoiceRow(mode.title, symbol: mode == .saver ? .moon : mode == .fast ? .bolt : .power, isChosen: mode == modes.current) { [unowned self] in modes.use(mode) })
        }
    }
}

// MARK: Bluetooth

final class BluetoothPage: ControlPage {
    private let bluetooth = Bluetooth.shared, list = Stack(.vertical, spacing: 2), problem = Label("", font: Font(size: 12), isSecondary: true, maxLines: 3)
    private var toggle: Switch!, shown: [Bluetooth.Device]?, busy: Set<String> = []
    override func build() {
        toggle = Switch(isOn: bluetooth.isOn) { [unowned self] in bluetooth.set(on: $0) }
        addTitle("Bluetooth", toggle)
        stack.addSubview(list)
        stack.addSubview(problem)
        watch(bluetooth.observe { [unowned self] in refresh() })
    }
    override func refresh() {
        toggle.isOn = bluetooth.isOn
        problem.isHidden = problem.text.isEmpty
        let devices = bluetooth.isOn ? bluetooth.devices.filter(\.isPaired) : []
        guard devices != shown || busy != bluetooth.busy else { return }
        (shown, busy) = (devices, bluetooth.busy)
        list.subviews.forEach { $0.removeFromSuperview() }
        for device in devices {
            let symbol: Symbol = switch device.kind {
            case .headphones: .headphones
            case .speaker: .speaker
            case .mouse: .mouse
            case .keyboard: .keyboard
            case .phone: .phone
            case .computer: .computer
            case .game: .game
            case .other: .bluetooth
            }
            let isBusy = busy.contains(device.path), charge = device.battery.map { " \(Int(($0 * 100).rounded()))%" } ?? ""
            let detail = isBusy ? "Connecting…" : device.isConnected ? (charge.isEmpty ? "Connected" : charge) : ""
            list.addSubview(ChoiceRow(device.name, detail: detail, symbol: symbol, isChosen: device.isConnected, isBusy: isBusy) { [unowned self] in
                problem.text = ""
                bluetooth.setConnected(!device.isConnected, device) { [weak self] error in
                    guard let self, error != nil else { return }
                    problem.text = "“\(device.name)” did not answer. Make sure that it is turned on and near."
                    refresh()
                }
            })
        }
        if devices.isEmpty { list.addSubview(Label(bluetooth.isOn ? "No devices are paired with this computer." : "Bluetooth is off.", font: Font(size: 13), isSecondary: true)) }
        list.setNeedsLayout()
    }
}

// MARK: Wi-Fi

final class WiFiPage: ControlPage {
    private let network = Network.shared, list = WiFiList(), scroller: ScrollView
    private var toggle: Switch!, shown: ([Network.WiFi], Bool, Network.State)?, timer: EventLoop.Timer?
    /// The one whose password is asked for, the one being joined, and what went wrong with which.
    private var asking: String?, joining: String?, problem: (name: String, text: String)?
    private var field: TextField?

    override init(frame: Rect = Rect(0, 0, 0, 0)) { scroller = ScrollView(list); super.init(frame: frame) }
    deinit { timer?.cancel() }

    override func build() {
        toggle = Switch(isOn: network.isWiFiOn) { [unowned self] in network.setWiFi(on: $0) }
        addTitle("Wi-Fi", toggle)
        let holder = Limited(scroller, list, most: 380)
        stack.addSubview(holder)
        watch(network.observe { [unowned self] in refresh() })
        network.scan()
        timer = Application.shared.loop.schedule(after: 12, every: 12) { [weak self] in self?.network.scan() }
    }

    override func refresh() {
        toggle.isOn = network.isWiFiOn
        toggle.isEnabled = !network.isWiFiBlocked
        let new = (network.isWiFiOn ? network.wiFis : [], network.isWiFiOn, network.wiFiState)
        // How strong they are varies all the time; what is drawn has four steps.
        func rough(_ all: [Network.WiFi]) -> [Network.WiFi] { all.map { var n = $0; n.strength = Double(WiFiGlyph.bars($0.strength)); return n } }
        let same = shown.map { rough($0.0) == rough(new.0) && $0.1 == new.1 && $0.2 == new.2 } ?? false
        // Nothing moves while someone types a password.
        guard !same, asking == nil || !new.0.contains(where: { $0.name == asking }) else { return }
        shown = new
        fill()
    }

    private func fill() {
        guard let (all, isOn, state) = shown else { return }
        var rows: [View] = []
        func add(_ wiFi: Network.WiFi) {
            let isJoining = joining == wiFi.name || wiFi.isCurrent && state == .connecting
            let row = ChoiceRow(wiFi.name, detail: isJoining ? "Connecting…" : "", isChosen: wiFi.isCurrent && state == .connected, isBusy: isJoining,
                                trailing: wiFi.security == .open ? nil : .lock, drawing: { WiFiGlyph.draw($0, $1, strength: wiFi.strength, $2) }) { [unowned self] in choose(wiFi) }
            row.menuOf = { [unowned self] in menu(of: wiFi) }
            rows.append(row)
            if asking == wiFi.name { rows.append(passwordRow(wiFi)) }
            if problem?.name == wiFi.name { rows.append(Stack(.vertical, insets: Insets(top: 0, left: 42, bottom: 8, right: 6), [Label(problem!.text, font: Font(size: 12), isSecondary: true, maxLines: 3)])) }
        }
        let known = all.filter { $0.isCurrent || $0.isKnown }, others = all.filter { !$0.isCurrent && !$0.isKnown }
        if !known.isEmpty { rows.append(heading("Known Networks")); known.forEach(add) }
        if !others.isEmpty { rows.append(heading(known.isEmpty ? "Networks" : "Other Networks")); others.forEach(add) }
        if all.isEmpty { rows.append(Label(network.isWiFiBlocked ? "A switch at this computer turns Wi-Fi off." : isOn ? "Looking for networks…" : "Wi-Fi is off.", font: Font(size: 13), isSecondary: true, maxLines: 2)) }
        list.show(rows)
        stack.setNeedsLayout()
    }

    private func choose(_ wiFi: Network.WiFi) {
        problem = nil
        if wiFi.isCurrent { return fill() }
        if wiFi.isKnown || wiFi.security == .open { return join(wiFi, nil) }
        if wiFi.security == .enterprise {
            problem = (wiFi.name, "This network needs a name and a certificate, which cannot be entered here yet.")
            return fill()
        }
        asking = asking == wiFi.name ? nil : wiFi.name
        fill()
        if let field { center.focus(field) }
    }
    private func passwordRow(_ wiFi: Network.WiFi) -> View {
        let field = TextField(placeholder: "Password", isSecure: true)
        field.accessibilityLabel = "Password for \(wiFi.name)"
        let button = Button("Join", style: .prominent) { [unowned self, unowned field] in join(wiFi, field.text) }
        button.isEnabled = false
        field.onChange = { [unowned button] in button.isEnabled = Self.isPossible($0) }
        field.onSubmit = { [unowned self] text in
            if Self.isPossible(text) { join(wiFi, text) }
            return true
        }
        field.onCancel = { [unowned self] in asking = nil; fill(); return true }
        self.field = field
        return Stack(.horizontal, spacing: 8, insets: Insets(top: 2, left: 42, bottom: 6, right: 4), [field, button]).stretching(field)
    }
    /// A password has 8 to 63 characters, or is a key of 64 digits.
    static func isPossible(_ text: String) -> Bool { (8...64).contains(text.utf8.count) }

    private func join(_ wiFi: Network.WiFi, _ password: String?) {
        (asking, field, problem, joining) = (nil, nil, nil, wiFi.name)
        fill()
        network.join(wiFi, password: password) { [weak self] failure in
            guard let self else { return }
            joining = nil
            switch failure {
            case nil: break
            case .password:
                asking = wiFi.name
                problem = (wiFi.name, "The password is not right.")
            case .other(let text): problem = (wiFi.name, text)
            }
            let now = (network.isWiFiOn ? network.wiFis : [], network.isWiFiOn, network.wiFiState)
            shown = now
            fill()
            if asking != nil, let field { center.focus(field) }
        }
    }
    private func menu(of wiFi: Network.WiFi) -> Menu? {
        var items: [MenuItem] = []
        if wiFi.isCurrent { items.append(MenuItem("Disconnect") { [unowned self] in network.leave() }) }
        if wiFi.isKnown { items.append(MenuItem("Forget This Network") { [unowned self] in network.forget(wiFi) }) }
        return items.isEmpty ? nil : Menu(items)
    }

    private final class WiFiList: View {
        private let stack = Stack(.vertical, spacing: 2)
        override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); addSubview(stack) }
        func show(_ rows: [View]) {
            stack.subviews.forEach { $0.removeFromSuperview() }
            rows.forEach(stack.addSubview)
            setNeedsLayout()
        }
        override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
        override func layout() { stack.frame = bounds }
    }
    /// As high as what is in it, up to a point.
    private final class Limited: View {
        private let inner: View, document: View, most: Double
        init(_ inner: View, _ document: View, most: Double) { (self.inner, self.document, self.most) = (inner, document, most); super.init(); addSubview(inner) }
        override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, min(most, document.naturalSize(forWidth: width).height)) }
        override func layout() { inner.frame = bounds }
    }
}

/// Arcs, as many as the network is strong.
enum WiFiGlyph {
    private static let dot = Symbol(path: "M10 15.9 H10.1")
    private static let arcs = [Symbol(path: "M7.8 13.4 A3.2 3.2 0 0 1 12.2 13.4"), Symbol(path: "M5.2 10.8 A6.9 6.9 0 0 1 14.8 10.8"), Symbol(path: "M2.6 8 A10.6 10.6 0 0 1 17.4 8")]
    static func bars(_ strength: Double) -> Int { strength > 0.7 ? 3 : strength > 0.45 ? 2 : strength > 0.2 ? 1 : 0 }
    static func draw(_ canvas: Canvas, _ r: Rect, strength: Double, size: Double = 17, _ color: Color) {
        canvas.draw(dot, in: r, size: size, weight: size / 9, color)
        for (i, arc) in arcs.enumerated() { canvas.draw(arc, in: r, size: size, weight: size / 11, i < bars(strength) ? color : color.opacity(0.28)) }
    }
}
