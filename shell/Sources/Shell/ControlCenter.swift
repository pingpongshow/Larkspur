import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Switches and sliders for what is used most, and a page for each with more.
final class ControlCenter: View, PanelContent {
    static let width = 308.0
    private let first: StatusPage
    private var page: StatusPage, content: ControlPage!
    var openSettings: (SettingsApp.Page) -> Void = { _ in }
    var focus: (View) -> Void = { _ in } { didSet { if let first = content.firstField { focus(first) } } }
    /// Closes the panel, and then does something.
    var leave: (@escaping () -> Void) -> Void = { $0() }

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
        case .weather: WeatherPage()
        case .tailscale: TailscalePage()
        }
        content.center = self
        addSubview(content)
        if first == .control, new != .control { content.onBack = { [unowned self] in show(.control) } }
        content.build()
        content.refresh()
        setNeedsLayout()
        setNeedsDisplay()
        if let first = content.firstField { focus(first) }
    }
    func go(to page: StatusPage) { show(page) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { content.naturalSize(forWidth: width) }
    override func layout() { content.frame = bounds }
    var isLoose: Bool { content.isLoose }
}

/// One page: rows below one another.
class ControlPage: View, PanelContent {
    var isLoose: Bool { false }
    unowned var center: ControlCenter!
    var onBack: (() -> Void)?
    private(set) var stack = Stack(.vertical, spacing: 10, insets: Insets(14))
    private var observations: [Observation] = []

    override init(frame: Rect = Rect(0, 0, 0, 0)) { super.init(frame: frame); addSubview(stack) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { stack.naturalSize(forWidth: width) }
    override func layout() { stack.frame = bounds }
    func addSettings(_ title: String, _ page: SettingsApp.Page) {
        let all = TextButton(title)
        all.action = { [unowned self] in center.openSettings(page) }
        stack.addSubview(Stack(.horizontal, [all, Spacer()]))
    }
    /// Where typing starts when the page opens.
    var firstField: View? { nil }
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
            let back = RoundButton(.back, tr("Back"), isPlain: true)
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
        let end = trailing == nil ? 10.0 : 30, title = TextLayout(title, font: Font(size: 13, weight: isChosen ? 600 : 400), color: theme.text)
        // What the name leaves, and a fair share in any case.
        let free = max(110, w - 42 - end - 10 - title.width.rounded(.up)), second = detail.isEmpty ? 0 : min(free, TextLayout(detail, font: Font(size: 11.5), color: theme.text).width.rounded(.up) + 2)
        let room = w - 42 - end - (second > 0 ? second + 8 : 0)
        func place(_ x: Double, _ width: Double) -> Rect { Rect(rtl ? w - x - width : x, 0, width, bounds.height) }
        cache.0.draw(self.title, in: place(42, room), font: Font(size: 13, weight: isChosen ? 600 : 400), color: theme.text, on: canvas)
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

enum StatusText {
    static func wiFi(_ network: Network) -> String {
        if network.isWiFiBlocked { return tr("Turned off by a switch") }
        guard network.isWiFiOn else { return tr("Off") }
        if network.wiFiState == .connecting { return tr("Connecting…") }
        guard let now = network.currentWiFi else { return tr("Not connected") }
        return network.needsSignIn ? tr("\(now.name), sign in needed") : now.name
    }
    static func bluetooth(_ bluetooth: Bluetooth) -> String {
        guard bluetooth.isOn else { return tr("Off") }
        let connected = bluetooth.devices.filter(\.isConnected)
        return connected.isEmpty ? tr("On") : connected.count == 1 ? connected[0].name : tr("\(connected.count) devices", one: "\(connected.count) device", count: connected.count)
    }
}

// MARK: Sound

final class SoundPage: ControlPage {
    private let audio = Audio.shared
    private var volume: LevelRow!, lists = Stack(.vertical, spacing: 2)
    private var shown: [Audio.Device] = []
    override func build() {
        addTitle(tr("Sound"))
        volume = LevelRow(tr("Volume"), .speakerEmpty, .speaker, audio.output?.loudness ?? 0) { [unowned self] in if let output = audio.output { audio.setVolume($0, of: output) } }
        stack.addSubview(volume)
        stack.addSubview(lists)
        addSettings(tr("Sound Settings…"), .sound)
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
        add(tr("Output"), audio.outputs, audio.output?.name)
        add(tr("Input"), audio.inputs, audio.input?.name)
        if shown.isEmpty { lists.addSubview(Label(tr("No sound devices were found."), font: Font(size: 13), isSecondary: true)) }
    }
}

// MARK: Battery

final class BatteryPage: ControlPage {
    private let battery = Battery.shared, modes = PowerModes.shared
    private let source = Label("", font: Font(size: 13), isSecondary: true), status = Label("", font: Font(size: 13), isSecondary: true)
    private let percent = Label("", font: Font(size: 13), isSecondary: true), list = Stack(.vertical, spacing: 2), hungry = Stack(.vertical, spacing: 2)
    private var shownModes: [PowerModes.Mode] = [], shownMode: PowerModes.Mode?, watcher: HungryApps?
    override func build() {
        addTitle(tr("Battery"), percent)
        stack.addSubview(Stack(.vertical, spacing: 3, [source, status]))
        for part in [list, hungry] { part.isHidden = true; stack.addSubview(part) }
        stack.addSubview(Line())
        addSettings(tr("Battery Settings…"), .battery)
        watch(battery.observe { [unowned self] in refresh() })
        watch(modes.observe { [unowned self] in refresh() })
        watcher = HungryApps { [unowned self] in show($0) }
    }
    override func refresh() {
        percent.text = battery.percent
        source.text = battery.isPluggedIn ? tr("Power Source: Power Adapter") : tr("Power Source: Battery")
        status.text = battery.summary
        guard modes.all != shownModes || modes.current != shownMode else { return }
        (shownModes, shownMode) = (modes.all, modes.current)
        list.subviews.forEach { $0.removeFromSuperview() }
        list.isHidden = shownModes.isEmpty
        list.addSubview(Line())
        list.addSubview(heading(tr("Energy Mode")))
        // The usual one first.
        for mode in shownModes.sorted(by: { a, _ in a == .usual }) {
            list.addSubview(ChoiceRow(mode.title, isChosen: mode == shownMode, drawing: { Self.draw(mode, $0, $1, $2) }) { [unowned self] in modes.use(mode) })
        }
        stack.setNeedsLayout()
    }
    private static func draw(_ mode: PowerModes.Mode, _ canvas: Canvas, _ r: Rect, _ color: Color) {
        let body = Rect(r.x + 5, r.y + 8.5, 14, 9)
        canvas.stroke(body, radius: 2.6, width: 1.2, color)
        canvas.fill(Rect(body.x + body.width + 0.8, body.y + 3, 1.6, 3), radius: 0.8, color)
        let part = mode == .saver ? 0.3 : 1.0
        canvas.fill(Rect(body.x + 2, body.y + 2, (body.width - 4) * part, body.height - 4), radius: 1.2, color)
        if mode == .fast { canvas.draw(.bolt, in: r.offsetBy(-1, 0), size: 12, weight: 1.6, Color(hex: 0xF4C93A)) }
    }

    private func show(_ apps: [RunningApp]) {
        hungry.subviews.forEach { $0.removeFromSuperview() }
        hungry.isHidden = false
        hungry.addSubview(Line())
        hungry.addSubview(heading(apps.isEmpty ? tr("No Apps Using Significant Energy") : tr("Using Significant Energy")))
        for app in apps {
            let entry = DesktopEntry.find(app.id), icon = AppIcon(.app(id: entry?.id ?? app.id, icon: entry?.icon ?? app.id, name: app.name))
            let row = ChoiceRow(app.name, drawing: { canvas, r, _ in icon.draw(canvas, r) }) { [unowned self] in center.leave { app.perform(.activate) } }
            icon.onChange = { [weak row] in row?.setNeedsDisplay() }
            hungry.addSubview(row)
        }
        stack.setNeedsLayout()
    }

    /// The picture of an app in place of a symbol.
    private final class AppIcon {
        private var image: Image?
        var onChange: () -> Void = {}
        init(_ subject: Icons.Subject) { image = Icons.shared.image(subject, pixels: 64) { [weak self] in self?.image = $0; self?.onChange() } }
        func draw(_ canvas: Canvas, _ r: Rect) { if let image { canvas.draw(image, in: r) } }
    }
}

/// A thin line between parts of a page.
final class Line: View {
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 100, 5) }
    override func draw(_ canvas: Canvas) { canvas.fill(Rect(0, 2, bounds.width, 1), theme.text.opacity(0.12)) }
}

/// The apps that need much of the battery, with all the programs that belong to them.
final class HungryApps {
    /// About a fifth of one processor all the time.
    private static let much = 20.0
    private let watcher = ProcessWatcher(), onFound: ([RunningApp]) -> Void
    private var timer: EventLoop.Timer?, isLooking = false, smooth: [UInt32: Double] = [:], shown: [UInt32]?

    init(_ onFound: @escaping ([RunningApp]) -> Void) {
        self.onFound = onFound
        look()
        timer = Application.shared.loop.schedule(after: 1.5, every: 3) { [weak self] in self?.look() }
    }
    deinit { timer?.cancel() }

    private func look() {
        guard !isLooking, let server = WindowServer.current else { return }
        isLooking = true
        let watcher = watcher, pids = Set(server.apps.filter { !$0.isShell }.map { Int32(bitPattern: $0.pid) })
        Application.shared.loop.inBackground({ () -> [UInt32: Double]? in
            let picture = watcher.look(.wakeUps)
            guard picture.span != nil else { return nil }
let groups = ProcessGroups.gather(picture.processes) { pids.contains($0.pid) }
            var out: [UInt32: Double] = [:]
            for (pid, all) in groups { out[UInt32(bitPattern: pid)] = all.map(\.energy).reduce(0, +) }
            return out
        }) { [weak self] now in
            guard let self else { return }
            isLooking = false
            guard let now else { return }
            // One short effort is not worth a word.
            let old = smooth
            smooth = [:]
            for (pid, value) in now { smooth[pid] = old[pid].map { ($0 + value) / 2 } ?? value }
            let found = smooth.filter { $0.value >= Self.much }.sorted { $0.value > $1.value }.prefix(5).map(\.key)
            guard Set(found) != shown.map(Set.init) else { return }
            shown = found
            onFound(found.compactMap { pid in WindowServer.current?.apps.first { $0.pid == pid } })
        }
    }
}

// MARK: Bluetooth

final class BluetoothPage: ControlPage {
    private let bluetooth = Bluetooth.shared, list = Stack(.vertical, spacing: 2), problem = Label("", font: Font(size: 12), isSecondary: true, maxLines: 3)
    private var toggle: Switch!, shown: [Bluetooth.Device]?, busy: Set<String> = []
    override func build() {
        toggle = Switch(isOn: bluetooth.isOn) { [unowned self] in bluetooth.set(on: $0) }
        addTitle(tr("Bluetooth"), toggle)
        stack.addSubview(list)
        stack.addSubview(problem)
        addSettings(tr("Bluetooth Settings…"), .bluetooth)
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
            let isBusy = busy.contains(device.path), charge = device.battery.map { " " + tr("\(Int(($0 * 100).rounded()))%") } ?? ""
            let detail = isBusy ? tr("Connecting…") : device.isConnected ? (charge.isEmpty ? tr("Connected") : charge) : ""
            list.addSubview(ChoiceRow(device.name, detail: detail, symbol: symbol, isChosen: device.isConnected, isBusy: isBusy) { [unowned self] in
                problem.text = ""
                bluetooth.setConnected(!device.isConnected, device) { [weak self] error in
                    guard let self, error != nil else { return }
                    problem.text = tr("“\(device.name)” did not answer. Make sure that it is turned on and near.")
                    refresh()
                }
            })
        }
        if devices.isEmpty { list.addSubview(Label(bluetooth.isOn ? tr("No devices are paired with this computer.") : tr("Bluetooth is off."), font: Font(size: 13), isSecondary: true)) }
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
        addTitle(tr("Wi-Fi"), toggle)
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
            let row = ChoiceRow(wiFi.name, detail: isJoining ? tr("Connecting…") : "", isChosen: wiFi.isCurrent && state == .connected, isBusy: isJoining,
                                trailing: wiFi.security == .open ? nil : .lock, drawing: { WiFiGlyph.draw($0, $1, strength: wiFi.strength, $2) }) { [unowned self] in choose(wiFi) }
            row.menuOf = { [unowned self] in menu(of: wiFi) }
            rows.append(row)
            if asking == wiFi.name { rows.append(passwordRow(wiFi)) }
            if problem?.name == wiFi.name { rows.append(Stack(.vertical, insets: Insets(top: 0, left: 42, bottom: 8, right: 6), [Label(problem!.text, font: Font(size: 12), isSecondary: true, maxLines: 3)])) }
        }
        let known = all.filter { $0.isCurrent || $0.isKnown }, others = all.filter { !$0.isCurrent && !$0.isKnown }
        if !known.isEmpty { rows.append(heading(tr("Known Networks"))); known.forEach(add) }
        if !others.isEmpty { rows.append(heading(known.isEmpty ? tr("Networks") : tr("Other Networks"))); others.forEach(add) }
        if all.isEmpty { rows.append(Label(network.isWiFiBlocked ? tr("A switch at this computer turns Wi-Fi off.") : isOn ? tr("Looking for networks…") : tr("Wi-Fi is off."), font: Font(size: 13), isSecondary: true, maxLines: 2)) }
        list.show(rows)
        stack.setNeedsLayout()
    }

    private func choose(_ wiFi: Network.WiFi) {
        problem = nil
        if wiFi.isCurrent { return fill() }
        if wiFi.isKnown || wiFi.security == .open { return join(wiFi, nil) }
        if wiFi.security == .enterprise {
            problem = (wiFi.name, tr("This network needs a name and a certificate, which cannot be entered here yet."))
            return fill()
        }
        asking = asking == wiFi.name ? nil : wiFi.name
        fill()
        if let field { center.focus(field) }
    }
    private func passwordRow(_ wiFi: Network.WiFi) -> View {
        let field = TextField(placeholder: tr("Password"), isSecure: true)
        field.accessibilityLabel = tr("Password for \(wiFi.name)")
        let button = Button(tr("Join"), style: .prominent) { [unowned self, unowned field] in join(wiFi, field.text) }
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
                problem = (wiFi.name, tr("The password is not right."))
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
        if wiFi.isCurrent { items.append(MenuItem(tr("Disconnect")) { [unowned self] in network.leave() }) }
        if wiFi.isKnown { items.append(MenuItem(tr("Forget This Network")) { [unowned self] in network.forget(wiFi) }) }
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
}

/// A list that scrolls once it is taller than `most`.
final class Limited: View {
    private let inner: View, document: View, most: Double
    init(_ inner: View, _ document: View, most: Double) { (self.inner, self.document, self.most) = (inner, document, most); super.init(); addSubview(inner) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 280, min(most, document.naturalSize(forWidth: width).height)) }
    override func layout() { inner.frame = bounds }
}

/// Tailscale: connected or not, this computer and the others of the tailnet, and the exit node.
/// A device is clicked to copy its address, as in Tailscale's own menu on the Mac.
final class TailscalePage: ControlPage {
    private let tailscale = Tailscale.shared, list = Stack(.vertical, spacing: 2), scroller: ScrollView
    private var toggle: Switch!, problem = "", copied: String?, busy = false
    /// What is shown now, so that the list changes only when something in it does.
    private struct Shown: Equatable { var state: Tailscale.State, me: Tailscale.Device?, devices: [Tailscale.Device], exitNode: Tailscale.Device?, isSigningIn: Bool, problem: String, copied: String?, busy: Bool }
    private var shown: Shown?

    override init(frame: Rect = Rect(0, 0, 0, 0)) { scroller = ScrollView(list); super.init(frame: frame) }

    override func build() {
        toggle = Switch(isOn: false) { [unowned self] on in act(on ? tailscale.connect : tailscale.disconnect) }
        addTitle(tr("Tailscale"), toggle)
        stack.addSubview(Limited(scroller, list, most: 400))
        addSettings(tr("Tailscale Settings…"), .network)
        watch(tailscale.observe { [unowned self] in refresh() })
    }

    override func refresh() {
        let state = tailscale.state
        toggle.isOn = state == .connected || state == .connecting
        toggle.isEnabled = !busy && [.connected, .connecting, .disconnected].contains(state)
        let new = Shown(state: state, me: tailscale.me, devices: tailscale.devices, exitNode: tailscale.exitNode, isSigningIn: tailscale.isSigningIn, problem: problem, copied: copied, busy: busy)
        guard new != shown else { return }
        shown = new
        fill()
    }
    private func fill() {
        var rows: [View] = []
        func note(_ text: String) { rows.append(Stack(.vertical, insets: Insets(top: 2, left: 6, bottom: 6, right: 6), [Label(text, font: Font(size: 13), isSecondary: true, maxLines: 4)])) }
        switch tailscale.state {
        case .off: note(tr("Tailscale is off. Turn it on in Network settings."))
        case .starting: note(tr("Starting…"))
        case .signedOut:
            if tailscale.isSigningIn {
                note(tr("Sign in to Tailscale in your browser."))
                rows.append(buttonRow(tr("Cancel")) { [unowned self] in tailscale.stopSigningIn() })
            } else {
                note(tr("Sign in to join this computer to your tailnet."))
                rows.append(buttonRow(tr("Sign In…"), isProminent: true) { [unowned self] in signIn() })
            }
        case .waitingForApproval: note(tr("An administrator of your tailnet has to approve this computer first."))
        case .disconnected: note(tr("Not connected. The devices of your tailnet can’t be reached."))
        case .connecting, .connected:
            if let me = tailscale.me {
                rows.append(heading(tr("This Computer")))
                rows.append(device(me, symbol: .computer))
            }
            let exits = tailscale.devices.filter(\.offersExitNode)
            if !exits.isEmpty {
                rows.append(heading(tr("Exit Node")))
                let current = tailscale.exitNode
                rows.append(ChoiceRow(tr("None"), detail: tr("Direct"), symbol: .globe, isChosen: current == nil) { [unowned self] in
                    if current != nil { act { self.tailscale.setExitNode(nil, $0) } }
                })
                for node in exits {
                    let isCurrent = current?.id == node.id
                    rows.append(ChoiceRow(node.name, detail: node.isOnline ? "" : tr("Offline"), symbol: .globe, isChosen: isCurrent) { [unowned self] in
                        if !isCurrent { act { self.tailscale.setExitNode(node, $0) } }
                    })
                }
            }
            rows.append(heading(tr("Devices")))
            for one in tailscale.devices { rows.append(device(one, symbol: .tailnet)) }
            if tailscale.devices.isEmpty { note(tr("No other devices are in your tailnet yet.")) }
        }
        if !problem.isEmpty { note(problem) }
        list.subviews.forEach { $0.removeFromSuperview() }
        rows.forEach(list.addSubview)
        list.setNeedsLayout()
        stack.setNeedsLayout()
    }
    /// A device of the tailnet; clicking it copies its address.
    private func device(_ device: Tailscale.Device, symbol: Symbol) -> View {
        let detail = copied == device.id ? tr("Copied") : device.isOnline || device.id == tailscale.me?.id ? device.address : tr("Offline")
        let row = ChoiceRow(device.name, detail: detail, symbol: symbol, isChosen: false) { [unowned self] in copy(device.address, of: device) }
        row.menuOf = { [unowned self] in
            Menu(device.addresses.map { address in MenuItem(tr("Copy \(address)")) { [unowned self] in copy(address, of: device) } }
                 + (device.dnsName.isEmpty ? [] : [MenuItem(tr("Copy \(device.dnsName)")) { [unowned self] in copy(device.dnsName, of: device) }]))
        }
        return row
    }
    private func copy(_ text: String, of device: Tailscale.Device) {
        guard !text.isEmpty else { return }
        Clipboard.shared.copy(text)
        copied = device.id
        refresh()
        Application.shared.loop.schedule(after: 1.5) { [weak self] in
            guard let self, copied == device.id else { return }
            copied = nil
            refresh()
        }
    }
    private func buttonRow(_ title: String, isProminent: Bool = false, _ action: @escaping () -> Void) -> View {
        Stack(.horizontal, insets: Insets(top: 0, left: 6, bottom: 4, right: 6), [Button(title, style: isProminent ? .prominent : .standard, action: action), Spacer()])
    }
    private func signIn() {
        problem = ""
        tailscale.signIn(open: { address in FileApps.open([address]) { _, _ in } }) { [weak self] failure in
            guard let self else { return }
            problem = failure ?? ""
            refresh()
        }
    }
    /// Does something that takes a moment, and says what went wrong.
    private func act(_ work: @escaping (@escaping (String?) -> Void) -> Void) {
        problem = ""
        busy = true
        refresh()
        work { [weak self] failure in
            guard let self else { return }
            busy = false
            problem = failure ?? ""
            refresh()
        }
    }
}
