import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// The far end of the menu bar: the icons of apps, how the computer stands,
/// and the time. Each opens something.
final class StatusArea {
    let tray = TrayItems(), banners: Banners
    private let server: WindowServer
    var measure: (Screen) -> (width: Double, scale: Double) = { _ in (1280, 2) } { didSet { banners.measure = measure } }
    private let store = StatusSettings.store
    private var views: [(view: StatusView, bar: ScreenBar)] = []
    private var panel: BarPanel?, opened: StatusView.Part?
    private var list: NoticeList?
    private var observations: [Observation] = []
    private var isRefreshing = false
    private var warned = 1.0

    init(_ server: WindowServer) {
        self.server = server
        banners = Banners(server)
        banners.isCovered = { [unowned self] in list != nil }
        let soon = { [unowned self] in refreshSoon() }
        observations = [Network.shared.observe(soon), Bluetooth.shared.observe(soon), Audio.shared.observe(soon), Weather.shared.observe(soon), Tailscale.shared.observe(closely: false, soon), Battery.shared.observe { [unowned self] in warn(); refreshSoon() }]
        Notifications.shared.observe { [unowned self] in list?.refresh(); refreshSoon() }
        store.onChange = soon
        tray.onChange = soon
        tray.start()
        server.onLayout = soon
        server.onRecording = soon
        server.onStatus = { [unowned self] in shortcut($0) }
    }

    /// The menu bar of one more screen.
    func add(_ view: StatusView, _ bar: ScreenBar) {
        views.append((view, bar))
        view.onPress = { [unowned self, unowned view] in press($0, view) }
        view.onMenu = { [unowned self, unowned view] in menu(of: $0, view) }
        view.onPoint = { [unowned self, unowned view] part in if let opened, opened != part, panel?.isClosing != true { open(part, view) } }
        view.onScroll = { [unowned self] item, steps, vertical in tray.scroll(item, by: steps, isVertical: vertical) }
        view.onFocus = { [unowned bar] in bar.focus($0) }
        view.onLeave = { [unowned bar] in bar.setTakesKeyboard(false) }
        refresh()
    }
    func updateScreens() {
        let screens = Application.shared.screens
        views.removeAll { entry in !screens.contains { $0 === entry.bar.screen } }
        if let panel, !screens.contains(where: { $0 === panel.screen }) { panel.close() }
        banners.updateScreens()
        refresh()
    }

    private func refreshSoon() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Application.shared.loop.schedule(after: 0.02) { [self] in isRefreshing = false; refresh() }
    }
    private func refresh() {
        let scale = views.map { measure($0.bar.screen).scale }.max() ?? 2
        tray.pixels = Int((18 * scale).rounded())
        let settings = store.settings
        var parts = tray.items.filter(\.isShown).map(StatusView.Part.tray)
        if server.isRecording { parts.append(.recording) }
        if Notifications.shared.isFocused { parts.append(.focus) }
        if server.layouts.count > 1 { parts.append(.layout) }
        for page in StatusPage.allCases where settings.shows(page) && exists(page) { parts.append(.page(page)) }
        parts.append(.clock)
        Weather.shared.keepFresh(settings.shows(.weather))
        for (view, _) in views { view.layoutName = server.layouts.indices.contains(server.layout) ? server.layouts[server.layout] : nil; view.show(parts, showsPercent: settings.showsPercent) }
    }
    private func exists(_ page: StatusPage) -> Bool {
        switch page {
        case .weather: true
        case .sound: Audio.shared.output != nil
        case .bluetooth: Bluetooth.shared.exists
        case .battery: Battery.shared.exists
        case .wiFi: Network.shared.hasWiFi
        case .tailscale: Tailscale.shared.isTurnedOn
        case .control: true
        }
    }

    // MARK: Opening

    private func press(_ part: StatusView.Part, _ view: StatusView) {
        if opened == part, panel != nil { return close() }
        open(part, view)
    }
    private func open(_ part: StatusView.Part, _ view: StatusView) {
        guard let bar = views.first(where: { $0.view === view })?.bar else { return }
        close()
        Menu.closeAll()
        bar.setTakesKeyboard(false)
        switch part {
        case .tray(let item):
            (opened, view.lit) = (part, part)
            guard let anchor = view.anchor(part) else { return }
            tray.press(item, from: anchor) { [weak self, weak view] in self?.ended(part, view) }
        case .recording: server.stopRecording()
        case .focus:
            (opened, view.lit) = (part, part)
            guard let anchor = view.anchor(part) else { return }
            Notifications.shared.focusMenu.open(hangingFrom: anchor) { [weak self, weak view] in self?.ended(part, view) }
        case .layout:
            (opened, view.lit) = (part, part)
            guard let anchor = view.anchor(part) else { return }
            let items = server.layouts.enumerated().map { i, layout in
                MenuItem(layout.title, state: i == server.layout ? .on : .off) { [unowned self] in server.useLayout(i) }
            }
            Menu(items + [.separator, MenuItem(tr("Keyboard Settings…")) { SettingsApp.open(.keyboard) }])
                .open(hangingFrom: anchor) { [weak self, weak view] in self?.ended(part, view) }
        case .page(let page): show(ControlCenter(page), page.title, ControlCenter.width, part, view, bar)
        case .clock:
            banners.hideAll()
            let new = NoticeList(scale: measure(bar.screen).scale)
            list = new
            new.onReply = { [unowned self] in panel?.focus($0) }
            show(new, tr("Notification Center"), NoticeList.width, part, view, bar)
        }
    }
    private func show(_ content: View, _ title: String, _ width: Double, _ part: StatusView.Part, _ view: StatusView, _ bar: ScreenBar) {
        let (whole, scale) = measure(bar.screen), height = bar.screen.pixels.height > 0 ? bar.screen.pixels.height / scale : 800
        guard let new = BarPanel(title, on: bar.screen, screenSize: Size(whole, height), center: view.center(of: part), width: width, fills: part == .clock, content: content) else { return }
        if let center = content as? ControlCenter {
            center.focus = { [weak new] in new?.focus($0) }
            center.leave = { [unowned self] action in close(); Application.shared.loop.schedule(after: 0.22, action) }
            center.openSettings = { [unowned self] in close(); SettingsApp.open($0) }
        }
        (panel, opened, view.lit) = (new, part, part)
        new.onClose = { [unowned self, weak new, weak view] in
            if panel === new { panel = nil }
            ended(part, view)
        }
    }
    private func ended(_ part: StatusView.Part, _ view: StatusView?) {
        if part == .clock { list?.close(); list = nil }
        guard opened == part else { return }
        opened = nil
        if view?.lit == part { view?.lit = nil }
    }
    func close() { panel?.close() }

    private func menu(of part: StatusView.Part, _ view: StatusView) {
        guard let anchor = view.anchor(part) else { return }
        close()
        (opened, view.lit) = (part, part)
        let done = { [weak self, weak view] in _ = self?.ended(part, view) }
        if case .tray(let item) = part { return tray.showMenu(item, from: anchor, onClose: done) }
        // What belongs into the menu bar.
        let settings = store.settings
        var items = [MenuItem.heading(tr("Show in Menu Bar"))]
        for page in StatusPage.allCases where page != .control && exists(page) {
            items.append(MenuItem(page.title, state: settings.shows(page) ? .on : .off) { [unowned self] in
                store.change { $0.shown[page.rawValue] = settings.shows(page) == StatusSettings.isUsual(page) ? !settings.shows(page) : nil }
            })
        }
        if exists(.battery) { items += [.separator, MenuItem(tr("Battery Percentage"), state: settings.showsPercent ? .on : .off) { [unowned self] in store.change { $0.showsPercent.toggle() } }] }
        items += [.separator, MenuItem(tr("Menu Bar Settings…")) { SettingsApp.open(.menuBar) }]
        Menu(items).open(hangingFrom: anchor, onClose: done)
    }

    private func shortcut(_ part: WindowServer.StatusPart) {
        guard let (view, bar) = views.first(where: { $0.bar.screen.name == server.screen }) ?? views.first else { return }
        switch part {
        case .menus:
            close()
            bar.setTakesKeyboard(true)
            bar.focus(view.firstItem)
        case .notifications: press(.clock, view)
        case .controlCenter: press(.page(.control), view)
        case .focus: Notifications.shared.setFocused(!Notifications.shared.isFocused)
        }
    }

    /// Before the computer turns itself off.
    private func warn() {
        let battery = Battery.shared
        guard battery.exists, battery.state == .discharging else { warned = 1; return }
        guard let limit = [0.05, 0.1, 0.2].first(where: { battery.level <= $0 }), limit < warned else { return }
        warned = limit
        let percent = battery.percent
        Notifications.shared.post(tr("Low Battery"), limit > 0.1 ? tr("\(percent) left. Connect the power adapter soon.") : tr("\(percent) left. Connect the power adapter, or the computer will turn off."),
                                  app: "org.larkspur.Battery", name: tr("Battery"), icon: "battery-low", urgency: limit > 0.1 ? .normal : .critical)
    }
}

/// The views at the end of one menu bar, from the last one inwards.
final class StatusView: View {
    enum Part: Equatable {
        case tray(TrayItems.Item), recording, focus, layout, page(StatusPage), clock
        static func == (a: Part, b: Part) -> Bool {
            switch (a, b) {
            case (.tray(let a), .tray(let b)): a === b
            case (.page(let a), .page(let b)): a == b
            case (.recording, .recording), (.focus, .focus), (.layout, .layout), (.clock, .clock): true
            default: false
            }
        }
    }
    private var items: [Item] = []
    fileprivate var showsPercent = true
    fileprivate var layoutName: KeyboardLayout?
    var time = "" { didSet { if time != oldValue { setNeedsLayout(); items.last?.setNeedsDisplay() } } }
    var isDimmed = false { didSet { if isDimmed != oldValue { items.forEach { $0.setNeedsDisplay() } } } }
    /// What it writes with, as it lies on the wallpaper; nil for the usual.
    var ink: Color? { didSet { items.forEach { $0.setNeedsDisplay() } } }
    /// What is open.
    var lit: Part? { didSet { if lit != oldValue { items.forEach { $0.setNeedsDisplay() } } } }
    var onPress: (Part) -> Void = { _ in }, onMenu: (Part) -> Void = { _ in }, onPoint: (Part) -> Void = { _ in }
    var onScroll: (TrayItems.Item, _ steps: Int, _ isVertical: Bool) -> Void = { _, _, _ in }, onLeave: () -> Void = {}, onFocus: (View) -> Void = { _ in }

    func show(_ parts: [Part], showsPercent: Bool) {
        self.showsPercent = showsPercent
        if parts != items.map(\.part) {
            let old = items
            items = parts.map { part in old.first { $0.part == part } ?? Item(part, self) }
            for item in old where !items.contains(where: { $0 === item }) { item.removeFromSuperview() }
            for item in items where item.superview == nil { addSubview(item) }
            arrangeSubviews(items)
        }
        items.forEach { $0.setNeedsDisplay() }
        setNeedsLayout()
    }
    func anchor(_ part: Part) -> View? { items.first { $0.part == part } }
    var firstItem: View? { items.first }
    /// From the end of the screen.
    func center(of part: Part) -> Double {
        guard let item = items.first(where: { $0.part == part }) else { return 0 }
        let x = item.frame.x + item.frame.width / 2
        return 4 + (Theme.isRightToLeft ? x : bounds.width - x)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(items.reduce(0) { $0 + $1.width }, MenuBar.height) }
    override func layout() {
        var x = 0.0
        for item in items {
            let w = item.width
            item.frame = Rect(Theme.isRightToLeft ? bounds.width - x - w : x, 0, w, bounds.height)
            x += w
        }
    }
    fileprivate func move(from item: Item, by step: Int) {
        guard let i = items.firstIndex(where: { $0 === item }) else { return }
        onFocus(items[(i + step + items.count) % items.count])
    }
    override var accessibility: Accessibility? { Accessibility(.toolbar, label: tr("Status")) }

    final class Item: Control {
        let part: Part
        private unowned let bar: StatusView
        private var cache = CachedText()
        private static let font = Font(size: 13, weight: 500), small = Font(size: 12, weight: 500)
        init(_ part: Part, _ bar: StatusView) { (self.part, self.bar) = (part, bar); super.init() }
        override var ringRadius: Double { 11 }
        override var ringRect: Rect { bounds.insetBy(1, 1) }

        private var now: Forecast? { Weather.shared.places.first.flatMap(Weather.shared.forecast) }
        private var degrees: String { now.map { Weather.shared.text($0.degrees) } ?? "" }
        private var percent: String { bar.showsPercent ? Battery.shared.percent : "" }
        var width: Double {
            func text(_ s: String, _ font: Font) -> Double { TextLayout(s, font: font, color: Color(0, 0, 0)).width.rounded(.up) + 1 }
            switch part {
            case .clock: return text(bar.time, Self.font) + 16
            case .page(.battery): return 40 + (percent.isEmpty ? 0 : text(percent, Self.small) + 4)
            case .page(.weather): return degrees.isEmpty ? 32 : 34 + text(degrees, Self.font)
            case .layout: return text(bar.layoutName?.short ?? "", Self.small) + 20
            case .page(.control): return Audio.shared.isRecording ? 42 : 32
            case .tray(let item): return item.label.isEmpty ? 32 : 18 + 5 + text(item.label, Self.font) + 16
            default: return 32
            }
        }

        override func draw(_ canvas: Canvas) {
            let ink = bar.ink ?? theme.text
            if bar.lit == part { canvas.fill(bounds, radius: bounds.height / 2, ink.opacity(0.17)) }
            let color = ink.opacity(bar.isDimmed ? 0.45 : 1)
            switch part {
            case .tray(let item):
                guard let image = item.image else { break }
                let side = 18.0, fit = min(side / Double(image.width), side / Double(image.height)), w = Double(image.width) * fit, h = Double(image.height) * fit
                if item.label.isEmpty { canvas.draw(image, in: Rect((bounds.width - w) / 2, (bounds.height - h) / 2, w, h)); break }
                // The icon, then the words, in the order of the language.
                let rtl = Theme.isRightToLeft, x = rtl ? bounds.width - 8 - side : 8
                canvas.draw(image, in: Rect(x + (side - w) / 2, (bounds.height - h) / 2, w, h))
                cache.draw(item.label, in: Rect(rtl ? 8 : 8 + side + 5, 0, bounds.width - side - 21, bounds.height), font: Self.font, color: color, alignment: .leading, on: canvas)
            case .recording:
                let c = Point(bounds.width / 2, bounds.height / 2)
                canvas.stroke(Rect(c.x - 7.5, c.y - 7.5, 15, 15), radius: 7.5, width: 1.5, color)
                canvas.fill(Rect(c.x - 3.2, c.y - 3.2, 6.4, 6.4), radius: 1.5, Color(hex: 0xFF453A))
            case .focus: canvas.draw(.moon, in: bounds, size: 16, weight: 1.6, color)
            case .layout:
                let r = bounds.insetBy(5, 4.5)
                canvas.stroke(r, radius: 4, width: 1.2, color.opacity(0.6))
                cache.draw(bar.layoutName?.short ?? "", in: r, font: Self.small, color: color, alignment: .center, on: canvas)
            case .clock: cache.draw(bar.time, in: bounds.insetBy(8, 0), font: Self.font, color: color, alignment: .center, on: canvas)
            case .page(let page): draw(page, canvas, color)
            }
            drawFocusRing(canvas)
        }
        private func draw(_ page: StatusPage, _ canvas: Canvas, _ color: Color) {
            switch page {
            case .weather:
                let rtl = Theme.isRightToLeft, glyph = Rect(rtl ? bounds.width - 28 : 6, 0, 22, bounds.height)
                SkyGlyph.draw(now?.sky ?? .partlyCloudy, isDay: now?.isDay ?? true, in: degrees.isEmpty ? bounds : glyph, size: 18, ink: color, on: canvas)
                if !degrees.isEmpty { cache.draw(degrees, in: Rect(rtl ? 6 : 29, 0, bounds.width - 34, bounds.height), font: Self.font, color: color, on: canvas) }
            case .sound:
                let level = Audio.shared.output?.loudness ?? 0
                canvas.draw(level <= 0 ? .speakerMuted : level < 0.4 ? .speakerSoft : .speaker, in: bounds, size: 18, weight: 1.5, color)
            case .bluetooth:
                let blue = Bluetooth.shared
                canvas.draw(.bluetooth, in: bounds, size: 16, weight: 1.6, blue.isOn ? color : color.opacity(0.4))
            case .tailscale:
                canvas.draw(.tailnet, in: bounds, size: 17, weight: 1.5, Tailscale.shared.state == .connected ? color : color.opacity(0.4))
            case .wiFi:
                let network = Network.shared
                let strength = network.wiFiState == .connected ? network.currentWiFi?.strength ?? 1 : 0
                WiFiGlyph.draw(canvas, bounds, strength: network.isWiFiOn ? strength : 1, size: 18, network.isWiFiOn ? color : color.opacity(0.4))
                if !network.isWiFiOn { canvas.line(from: Point(bounds.width / 2 - 7, 5), to: Point(bounds.width / 2 + 7, 19), width: 1.5, color) }
            case .control:
                let isRecording = Audio.shared.isRecording, rtl = Theme.isRightToLeft
                canvas.draw(.controls, in: isRecording ? Rect(rtl ? 0 : 10, 0, 32, bounds.height) : bounds, size: 17, weight: 1.4, color)
                // An app listens. Nothing but this may look like it.
                if isRecording { canvas.fill(Rect(rtl ? bounds.width - 13 : 6, 8.5, 7, 7), radius: 3.5, Color(hex: 0xF08A24)) }
            case .battery:
                let rtl = Theme.isRightToLeft, text = percent
                if !text.isEmpty { cache.draw(text, in: Rect(rtl ? 36 : 4, 0, bounds.width - 42, bounds.height), font: Self.small, color: color, alignment: .trailing, on: canvas) }
                BatteryGlyph.draw(canvas, at: Point(rtl ? 9 : bounds.width - 34, 6.5), color)
            }
        }

        override func mouseDown(_ event: MouseEvent) { if event.modifiers == .control { bar.onMenu(part) } else { bar.onPress(part) } }
        override func mouseMoved(_ event: MouseEvent) { bar.onPoint(part) }
        override func menu(for event: MouseEvent) -> Menu? { bar.onMenu(part); return nil }
        private var turned = Point(0, 0)
        override func scroll(_ event: ScrollEvent) -> Bool {
            if case .page(.sound) = part { turn(event) { Levels.shared.step(.volume, $0, fine: true) }; return true }
            guard case .tray(let item) = part else { return false }
            turn(event) { [unowned self] in bar.onScroll(item, -$0 * 120, true) }
            return true
        }
        /// Upwards is more.
        private func turn(_ event: ScrollEvent, _ step: (Int) -> Void) {
            if event.phase == .began { turned = Point(0, 0) }
            turned.y -= event.phase == .wheel ? event.delta.y * 10 : event.delta.y
            let steps = Int(turned.y / 10)
            if steps != 0 { turned.y -= Double(steps) * 10; step(steps) }
        }

        override func keyDown(_ event: KeyEvent) -> Bool {
            switch event.key {
            case .left: bar.move(from: self, by: Theme.isRightToLeft ? 1 : -1)
            case .right: bar.move(from: self, by: Theme.isRightToLeft ? -1 : 1)
            case .space, .returnKey, .down: if !event.isRepeat { bar.onPress(part) }
            case .escape: bar.onLeave()
            default: return false
            }
            return true
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: label)
            out.description = detail.isEmpty ? nil : detail
            (out.actions, out.opensMenu, out.isExpanded) = ([.press], part != .recording, bar.lit == part)
            return out
        }
        private var label: String {
            switch part {
            case .tray(let item): item.title
            case .recording: tr("Stop Screen Recording")
            case .focus: tr("Do Not Disturb")
            case .layout: tr("Keyboard Layout")
            case .page(let page): page.title
            case .clock: bar.time
            }
        }
        private var detail: String {
            switch part {
            case .page(.wiFi): StatusText.wiFi(.shared)
            case .page(.bluetooth): StatusText.bluetooth(.shared)
            case .page(.tailscale): Tailscale.shared.summary
            case .page(.battery): "\(Battery.shared.percent), \(Battery.shared.summary)"
            case .page(.weather): now.map { "\(Weather.shared.places[0].name), \(degrees), \($0.sky.title(isDay: $0.isDay))" } ?? ""
            case .page(.sound): tr("\(Int(((Audio.shared.output?.loudness ?? 0) * 100).rounded()))%")
            case .page(.control): Audio.shared.isRecording ? tr("An app uses the microphone") : ""
            case .focus: Notifications.shared.focusSummary
            case .layout: bar.layoutName?.title ?? ""
            case .tray(let item): item.label
            default: ""
            }
        }
        override func accessibilityPress() { bar.onPress(part) }
    }
}
