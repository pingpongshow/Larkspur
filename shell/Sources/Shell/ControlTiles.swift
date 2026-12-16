import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// What can be put into Control Center.
enum ControlKind: String, CaseIterable {
    case wiFi, music, bluetooth, wired, focus, dark, screenshot, overview, desktop, battery, lock, display, sound

    var title: String {
        switch self {
        case .wiFi: tr("Wi-Fi")
        case .music: tr("Now Playing")
        case .bluetooth: tr("Bluetooth")
        case .wired: tr("Network")
        case .focus: tr("Do Not Disturb")
        case .dark: tr("Dark Mode")
        case .screenshot: tr("Screenshot")
        case .overview: tr("Overview")
        case .desktop: tr("Show Desktop")
        case .battery: tr("Battery")
        case .lock: tr("Lock Screen", context: "action")
        case .display: "Display"
        case .sound: tr("Sound")
        }
    }
    /// In cells of the grid.
    var cells: ControlGrid.Cells {
        switch self {
        case .music: .init(2, 2)
        case .wiFi, .bluetooth, .wired, .focus, .battery: .init(2, 1)
        case .display, .sound: .init(4, 1)
        default: .init(1, 1)
        }
    }
    static let usual: [ControlKind] = [.wiFi, .music, .bluetooth, .wired, .overview, .desktop, .dark, .screenshot, .focus, .battery, .display, .sound]
}

/// Where the tiles go: each into the first gap that it fits into.
enum ControlGrid {
    struct Cells: Equatable {
        let width: Int, height: Int
        init(_ width: Int, _ height: Int) { (self.width, self.height) = (width, height) }
    }
    static let columns = 4, cell = 64.0, gap = 12.0
    static let width = Double(columns) * (cell + gap) - gap

    static func places(_ tiles: [Cells]) -> [(column: Int, row: Int)] {
        var taken: Set<Int> = []
        return tiles.map { tile in
            for at in 0... {
                let (row, column) = (at / columns, at % columns)
                guard column + tile.width <= columns else { continue }
                let needed = (0..<tile.height).flatMap { y in (0..<tile.width).map { (row + y) * columns + column + $0 } }
                if taken.isDisjoint(with: needed) { taken.formUnion(needed); return (column, row) }
            }
            return (0, 0)
        }
    }
    static func frames(_ tiles: [Cells]) -> [Rect] {
        zip(tiles, places(tiles)).map { tile, at in
            let step = cell + gap
            return Rect(Double(at.column) * step, Double(at.row) * step, Double(tile.width) * step - gap, Double(tile.height) * step - gap)
        }
    }
}

/// Clear glass with a control on it. The glass goes while the control is a
/// solid white one.
class ControlTile: View {
    let kind: ControlKind
    fileprivate let glass = MaterialView(.tile)
    /// Covers the control while the tiles are being arranged.
    fileprivate var cover: ArrangeCover? {
        didSet { oldValue?.removeFromSuperview(); if let cover { addSubview(cover) }; setNeedsLayout() }
    }
    fileprivate var x = Spring(0, response: 0.32, damping: 0.86), y = Spring(0, response: 0.32, damping: 0.86), isPlaced = false
    init(_ kind: ControlKind) {
        self.kind = kind
        super.init()
        addSubview(glass)
    }
    var radius: Double { min(32, bounds.height / 2) }
    /// Can be used on this computer, and now.
    var exists: Bool { true }
    func refresh() {}
    override func layout() {
        glass.cornerRadius = radius
        glass.frame = bounds
        cover?.frame = bounds
    }
    fileprivate func place(_ r: Rect, animated: Bool) {
        (x.target, y.target) = (r.x, r.y)
        if !isPlaced || !animated || Theme.reducesMotion { (x, y) = (Spring(r.x, response: 0.32, damping: 0.86), Spring(r.y, response: 0.32, damping: 0.86)) }
        isPlaced = true
        frame = Rect(x.value, y.value, r.width, r.height)
        setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        guard !x.isSettled || !y.isSettled else { return false }
        x.advance(by: dt); y.advance(by: dt)
        superview?.setNeedsDisplay()
        frame = Rect(x.value, y.value, frame.width, frame.height)
        superview?.setNeedsDisplay()
        return !x.isSettled || !y.isSettled
    }
    /// From the side where reading starts.
    func side(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
        Rect(Theme.isRightToLeft ? bounds.width - x - width : x, y, width, height)
    }
}

/// A round switch on a wide tile, with how it stands. The words lead to more.
final class SwitchTile: ControlTile {
    let button: GlassButton
    private let words: Words
    private let find: () -> Bool
    var status: String { get { words.status.text } set { words.status.text = newValue; words.setNeedsLayout() } }
    init(_ kind: ControlKind, _ symbol: Symbol, toggle: @escaping () -> Void, more: (() -> Void)? = nil, exists: @escaping () -> Bool = { true }) {
        button = GlassButton(symbol, kind.title, isSwitch: true)
        button.action = toggle
        words = Words(kind.title, more ?? toggle, hasMore: more != nil)
        find = exists
        super.init(kind)
        glass.addSubview(words)
        glass.addSubview(button)
    }
    override var exists: Bool { find() }
    override func layout() {
        super.layout()
        words.frame = bounds
        button.frame = side(14, 14, 36, 36)
    }

    /// The whole tile, except for the switch.
    private final class Words: PressControl {
        let name: Label, status = Label("", font: Font(size: 12), maxLines: 2)
        private let action: () -> Void, hasMore: Bool, title: String
        init(_ title: String, _ action: @escaping () -> Void, hasMore: Bool) {
            (self.title, self.action, self.hasMore) = (title, action, hasMore)
            name = Label(title, font: Font(size: 13, weight: 600), maxLines: 2)
            super.init()
            status.isSecondary = true
            // The switch and this view say the same.
            name.isAccessibilityHidden = true
            status.isAccessibilityHidden = hasMore
            addSubview(name)
            addSubview(status)
        }
        override func press() { action() }
        override var ringRadius: Double { bounds.height / 2 }
        override func layout() {
            let width = bounds.width - 58 - 10, rtl = Theme.isRightToLeft, x = rtl ? 10.0 : 58
            let first = name.naturalSize(forWidth: width).height
            // Three lines are all that fits.
            status.maxLines = first > 20 ? 1 : 2
            status.isHidden = status.text.isEmpty
            let second = status.isHidden ? 0 : status.naturalSize(forWidth: width).height
            let top = ((bounds.height - first - second) / 2).rounded()
            name.frame = Rect(x, top, width, first)
            status.frame = Rect(x, top + first, width, second)
        }
        override func draw(_ canvas: Canvas) {
            if isPressed { canvas.fill(bounds, radius: bounds.height / 2, theme.text.opacity(0.10)) }
            drawFocusRing(canvas)
        }
        override var acceptsFocus: Bool { hasMore && super.acceptsFocus }
        override var accessibility: Accessibility? {
            guard hasMore else { return nil }
            var out = Accessibility(.button, label: tr("\(title) Details"))
            out.description = status.text
            out.actions = [.press]
            return out
        }
    }
}

/// A round button on glass. White with the colour of choice while it is on.
final class GlassButton: PressControl {
    var symbol: Symbol { didSet { if symbol != oldValue { setNeedsDisplay() } } }
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
    var action: () -> Void = {}
    private let title: String, isSwitch: Bool, isPlain: Bool, size: Double
    private var isLit = false
    init(_ symbol: Symbol, _ title: String, isSwitch: Bool = false, isPlain: Bool = false, size: Double = 0.56) {
        (self.symbol, self.title, self.isSwitch, self.isPlain, self.size) = (symbol, title, isSwitch, isPlain, size)
        super.init()
    }
    override func press() { action() }
    override var ringRadius: Double { bounds.height / 2 }
    override func mouseInside(_ isInside: Bool) { isLit = isInside; setNeedsDisplay() }
    override func draw(_ canvas: Canvas) {
        let fill = isOn ? pressed(Color(1, 1, 1)) : theme.text.opacity((isPlain ? 0 : 0.17) + (isPressed ? 0.16 : isLit ? 0.07 : 0))
        canvas.fill(bounds, radius: bounds.height / 2, fill)
        let color = isOn ? Theme.accentColor.color(in: .light) : theme.text
        canvas.draw(symbol, in: bounds, size: bounds.height * size, weight: 1.7, isEnabled ? color : color.opacity(isOn ? 1 : 0.4))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: accessibilityLabel ?? title)
        out.isEnabled = isEnabled
        out.actions = [.press]
        if isSwitch { out.toggle = isOn ? .on : .off }
        return out
    }
}

/// A tile that is one round button. All of it is white while it is on.
final class RoundTile: ControlTile {
    private let button: Face
    private let find: () -> Bool
    var isOn: Bool { get { button.isOn } set { button.isOn = newValue; glass.isHidden = newValue; setNeedsDisplay() } }
    init(_ kind: ControlKind, _ symbol: Symbol, isSwitch: Bool = false, exists: @escaping () -> Bool = { true }, _ action: @escaping () -> Void) {
        button = Face(symbol, kind.title, isSwitch, action)
        find = exists
        super.init(kind)
        addSubview(button)
    }
    override var exists: Bool { find() }
    override func layout() { super.layout(); button.frame = bounds }

    private final class Face: PressControl {
        var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
        private let symbol: Symbol, title: String, isSwitch: Bool, action: () -> Void
        private var isLit = false
        init(_ symbol: Symbol, _ title: String, _ isSwitch: Bool, _ action: @escaping () -> Void) {
            (self.symbol, self.title, self.isSwitch, self.action) = (symbol, title, isSwitch, action)
            super.init()
        }
        override func press() { action() }
        override var ringRadius: Double { bounds.height / 2 }
        override func mouseInside(_ isInside: Bool) { isLit = isInside; setNeedsDisplay() }
        override func draw(_ canvas: Canvas) {
            let fill = isOn ? pressed(Color(1, 1, 1)) : theme.text.opacity(isPressed ? 0.16 : isLit ? 0.06 : 0)
            canvas.fill(bounds, radius: bounds.height / 2, fill)
            canvas.draw(symbol, in: bounds, size: 27, weight: 1.8, isOn ? Color(hex: 0x15181D) : theme.text)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var out = Accessibility(.button, label: title)
            out.actions = [.press]
            if isSwitch { out.toggle = isOn ? .on : .off }
            return out
        }
    }
}

/// A slider over the whole width, with its name above it.
final class LevelTile: ControlTile {
    let slider: Slider
    private let low: Symbol, high: Symbol, end: GlassButton?, find: () -> Bool
    private var title = CachedText()
    init(_ kind: ControlKind, _ name: String, _ low: Symbol, _ high: Symbol, _ value: Double, end: GlassButton? = nil, exists: @escaping () -> Bool = { true },
         onChange: @escaping (Double) -> Void) {
        (self.low, self.high, self.end, find) = (low, high, end, exists)
        slider = Slider(value, onChange: onChange)
        slider.isSlim = true
        super.init(kind)
        slider.accessibilityLabel = name
        glass.addSubview(Drawing(self))
        glass.addSubview(slider)
        if let end { glass.addSubview(end) }
    }
    override var exists: Bool { find() }
    override var radius: Double { 24 }
    private var endWidth: Double { end == nil ? 0 : 38 }
    override func layout() {
        super.layout()
        glass.subviews.first?.frame = bounds
        slider.frame = side(38, 32, bounds.width - 38 - 46 - endWidth, 22)
        end?.frame = side(bounds.width - 14 - 26, 30, 26, 26)
    }
    private final class Drawing: View {
        private unowned let tile: LevelTile
        init(_ tile: LevelTile) { self.tile = tile; super.init() }
        override func draw(_ canvas: Canvas) {
            tile.title.draw(tile.kind.title, in: tile.side(16, 10, bounds.width - 32, 18), font: Font(size: 13, weight: 600), color: theme.text, on: canvas)
            canvas.draw(tile.low, in: tile.side(14, 32, 20, 22), size: 16, weight: 1.6, theme.text)
            canvas.draw(tile.high, in: tile.side(bounds.width - 14 - tile.endWidth - 24, 32, 22, 22), size: 20, weight: 1.6, theme.text)
        }
    }
}

/// What plays now.
final class PlayerTile: ControlTile {
    private let title = Label("", font: Font(size: 13, weight: 600)), artist = Label("", font: Font(size: 12), isSecondary: true)
    private let back = GlassButton(.skipBack, tr("Previous"), isPlain: true), play = GlassButton(.play, tr("Play"), isPlain: true, size: 0.74), next = GlassButton(.skipForward, tr("Next"), isPlain: true)
    private var player: MediaPlayers.Player?, art: Image?, artAddress = "", cover2 = Cover()
    init() {
        super.init(.music)
        for view in [cover2, title, artist, back, play, next] as [View] { glass.addSubview(view) }
        back.action = { [unowned self] in player?.back() }
        play.action = { [unowned self] in player?.playPause() }
        next.action = { [unowned self] in player?.next() }
        show(nil)
    }
    func show(_ new: MediaPlayers.Player?) {
        player = new
        (title.text, artist.text) = (new?.title ?? tr("Not Playing"), new?.artist ?? "")
        title.isSecondary = new == nil
        play.symbol = new?.isPlaying == true ? .pause : .play
        play.accessibilityLabel = new?.isPlaying == true ? tr("Pause") : tr("Play")
        (back.isEnabled, play.isEnabled, next.isEnabled) = (new?.canGoBack == true, new != nil, new?.canGoNext == true)
        let address = new?.art ?? ""
        if address != artAddress {
            (artAddress, cover2.art) = (address, nil)
            // Only from this computer: looking one up would tell others what is played.
            if let url = URL(string: address), url.isFileURL {
                let path = url.path
                Application.shared.loop.inBackground({ () -> Image? in
                    let about = try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath)
                    guard about?[.type] as? FileAttributeType == .typeRegular, (about?[.size] as? Int ?? .max) < 20 << 20 else { return nil }
                    return PictureFile.image(path, fitting: 160, 160)
                }) { [weak self] image in
                    guard let self, artAddress == address else { return }
                    cover2.art = image
                }
            }
        }
        setNeedsLayout()
        setNeedsDisplay()
    }
    override func layout() {
        super.layout()
        let w = bounds.width, width = w - 32
        cover2.frame = side(14, 14, 40, 40)
        title.frame = side(16, artist.text.isEmpty ? 70 : 62, width, 18)
        artist.frame = side(16, 80, width, 16)
        for (i, button) in [back, play, next].enumerated() { button.frame = side(14 + Double(i) * (w - 28 - 32) / 2, 100, 32, 32) }
    }
    private final class Cover: View {
        var art: Image? { didSet { setNeedsDisplay() } }
        override func draw(_ canvas: Canvas) {
            let r = bounds
            guard let art else {
                canvas.fill(r, radius: 10, theme.text.opacity(0.14))
                return canvas.draw(.note, in: r, size: 22, weight: 1.6, theme.text.opacity(0.8))
            }
            let fit = max(r.width / Double(art.width), r.height / Double(art.height)), w = Double(art.width) * fit, h = Double(art.height) * fit
            canvas.clipped(to: r, radius: 10) { canvas.draw(art, in: Rect((r.width - w) / 2, (r.height - h) / 2, w, h)) }
        }
    }
}

/// Lies over a tile while the tiles are arranged: a drag moves it, the badge
/// takes it out or puts it in.
fileprivate final class ArrangeCover: PressControl {
    private unowned let tile: ControlTile
    let isShown: Bool
    var onPress: () -> Void = {}, onDrag: (Point) -> Void = { _ in }, onDrop: () -> Void = {}, onMove: (Int) -> Void = { _ in }
    private var start: Point?, isDragging = false
    init(_ tile: ControlTile, isShown: Bool) { (self.tile, self.isShown) = (tile, isShown); super.init() }
    private static let badge = 20.0
    override var drawingOutset: Double { 8 }
    override var ringRadius: Double { tile.radius }
    override func press() { onPress() }
    override func mouseDown(_ event: MouseEvent) {
        start = event.location
        isDragging = false
        super.mouseDown(event)
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard isShown, let start else { return super.mouseDragged(event) }
        let by = Point(event.location.x - start.x, event.location.y - start.y)
        if isDragging || abs(by.x) + abs(by.y) > 5 { isDragging = true; onDrag(by) }
    }
    override func mouseUp(_ event: MouseEvent) {
        let wasDragging = isDragging
        (start, isDragging) = (nil, false)
        if wasDragging {
            // It was held, not pressed.
            super.mouseDragged(event.moved(to: Point(-1000, -1000)))
            super.mouseUp(event)
            return onDrop()
        }
        super.mouseUp(event)
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard isShown, event.modifiers == .option || event.modifiers.isEmpty else { return super.keyDown(event) }
        let forward: Key = Theme.isRightToLeft ? .left : .right, back: Key = Theme.isRightToLeft ? .right : .left
        switch event.key {
        case forward, .down: onMove(1)
        case back, .up: onMove(-1)
        default: return super.keyDown(event)
        }
        return true
    }
    override func draw(_ canvas: Canvas) {
        let side = Self.badge, corner = min(tile.radius * 0.29, 9) - side / 2
        let r = Rect(Theme.isRightToLeft ? bounds.width - corner - side : corner, corner, side, side)
        canvas.fill(r, radius: side / 2, isShown ? Color(hex: 0xF2F2F5) : Color(hex: 0x34A853))
        canvas.draw(isShown ? .minus : .plus, in: r, size: 14, weight: 2.4, isShown ? Color(hex: 0x15181D) : Color(1, 1, 1))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        let title = tile.kind.title
        var out = Accessibility(.button, label: isShown ? tr("Remove \(title)") : tr("Add \(title)"))
        out.actions = [.press]
        return out
    }
}

/// Glass with a word on it.
final class GlassWord: PressControl {
    var title: String { didSet { setNeedsDisplay() } }
    private let glass = MaterialView(.tile), action: () -> Void
    private var text = CachedText(), face: Face!
    init(_ title: String, _ action: @escaping () -> Void) {
        (self.title, self.action) = (title, action)
        super.init()
        face = Face(self)
        addSubview(glass)
        glass.addSubview(face)
    }
    override func press() { action() }
    override var ringRadius: Double { bounds.height / 2 }
    override func naturalSize(forWidth width: Double? = nil) -> Size {
        Size((TextLayout(title, font: Font(size: 12.5, weight: 500), color: theme.text).width + 22).rounded(.up), 24)
    }
    override func layout() { (glass.frame, face.frame) = (bounds, bounds); glass.cornerRadius = bounds.height / 2 }
    override func setNeedsDisplay() { super.setNeedsDisplay(); face?.setNeedsDisplay() }
    private final class Face: View {
        private unowned let word: GlassWord
        init(_ word: GlassWord) { self.word = word; super.init() }
        override func draw(_ canvas: Canvas) {
            if word.isPressed { canvas.fill(bounds, radius: bounds.height / 2, theme.text.opacity(0.15)) }
            word.text.draw(word.title, in: bounds, font: Font(size: 12.5, weight: 500), color: theme.text, alignment: .center, on: canvas)
            word.drawFocusRing(canvas)
        }
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.button, label: title)
        out.actions = [.press]
        return out
    }
}

// MARK: The overview

/// Tiles of clear glass, straight on what is behind, with only a soft blur
/// between them.
final class ControlOverview: ControlPage {
    private let network = Network.shared, bluetooth = Bluetooth.shared, audio = Audio.shared, light = Backlight.shared
    private let battery = Battery.shared, players = MediaPlayers.shared, notices = Notifications.shared
    private let veil = MaterialView(.veil), moreGlass = MaterialView(.tile)
    private var tiles: [ControlKind: ControlTile] = [:]
    private var edit: GlassWord!, more = Label(tr("More Controls"), font: Font(size: 12, weight: 600))
    private var isArranging = false
    private var dragged: (kind: ControlKind, from: Rect, at: Point)?
    private static let inset = 8.0, top = 6.0

    override var isLoose: Bool { true }

    private func add(_ tile: ControlTile) { tiles[tile.kind] = tile; addSubview(tile) }
    private func go(_ page: StatusPage) -> () -> Void { { [unowned self] in center.go(to: page) } }
    /// Closes first, as what comes next is about the whole screen.
    private func leaving(_ action: @escaping () -> Void) -> () -> Void { { [unowned self] in center.leave(action) } }

    override func build() {
        addSubview(veil)
        add(SwitchTile(.wiFi, .wiFi, toggle: { [unowned self] in network.setWiFi(on: !network.isWiFiOn) }, more: go(.wiFi), exists: { [unowned self] in network.hasWiFi }))
        add(SwitchTile(.bluetooth, .bluetooth, toggle: { [unowned self] in bluetooth.set(on: !bluetooth.isOn) }, more: go(.bluetooth), exists: { [unowned self] in bluetooth.exists }))
        let wired = SwitchTile(.wired, .wired, toggle: {}, exists: { [unowned self] in network.exists && (network.wiredState != .none || !network.hasWiFi) })
        wired.button.isEnabled = false
        add(wired)
        add(SwitchTile(.focus, .moon, toggle: { [unowned self] in notices.setFocused(!notices.isFocused) },
                       more: { [unowned self] in if let tile = tiles[.focus] { notices.focusMenu.open(below: tile) } }))
        add(SwitchTile(.battery, .bolt, toggle: go(.battery), more: go(.battery), exists: { [unowned self] in battery.exists }))
        add(RoundTile(.dark, .contrast, isSwitch: true) {
            let isDark = Theme.appearance == .dark
            AppearanceSettings.store.change { $0.mode = isDark ? .light : .dark }
        })
        add(RoundTile(.screenshot, .camera, leaving { WindowServer.current?.showCapturePanel() }))
        add(RoundTile(.overview, .windows, leaving { WindowServer.current?.showOverview(.windows) }))
        add(RoundTile(.desktop, .desktop, leaving { WindowServer.current?.showOverview(.desktop) }))
        add(RoundTile(.lock, .lock, exists: { WindowServer.current?.canLock == true }, leaving { WindowServer.current?.lock() }))
        add(LevelTile(.display, tr("Brightness"), .sun, .sun, light.level, exists: { [unowned self] in light.exists }) { [unowned self] in light.set($0) })
        let outputs = GlassButton(.headphones, tr("Sound Details"))
        outputs.action = go(.sound)
        add(LevelTile(.sound, tr("Volume"), .speakerEmpty, .speaker, audio.output?.loudness ?? 0, end: outputs) { [unowned self] in if let output = audio.output { audio.setVolume($0, of: output) } })
        add(PlayerTile())
        edit = GlassWord(tr("Edit Controls")) { [unowned self] in arrange(!isArranging) }
        for view in [edit!, moreGlass] as [View] { addSubview(view) }
        moreGlass.addSubview(more)
        more.isHeading = true
        light.look()
        for one in [network.observe { [unowned self] in refresh() }, bluetooth.observe { [unowned self] in refresh() }, audio.observe { [unowned self] in refresh() },
                    light.observe { [unowned self] in refresh() }, battery.observe { [unowned self] in refresh() }, players.observe { [unowned self] in refresh() }] { watch(one) }
    }

    override func refresh() {
        func toggle(_ kind: ControlKind, _ isOn: Bool, _ status: String) {
            guard let tile = tiles[kind] as? SwitchTile else { return }
            (tile.button.isOn, tile.status) = (isOn, status)
        }
        toggle(.wiFi, network.isWiFiOn, StatusText.wiFi(network))
        toggle(.wired, network.wiredState == .connected, network.wiredState == .connected ? tr("Connected") : network.wiredState == .connecting ? tr("Connecting…") : tr("Not connected"))
        toggle(.bluetooth, bluetooth.isOn, StatusText.bluetooth(bluetooth))
        toggle(.focus, notices.isFocused, notices.isFocused ? notices.focusSummary : "")
        toggle(.battery, battery.isPluggedIn, battery.exists ? "\(battery.percent), \(battery.summary)" : "")
        (tiles[.dark] as? RoundTile)?.isOn = Theme.appearance == .dark
        (tiles[.display] as? LevelTile)?.slider.set(light.level)
        if let sound = tiles[.sound] as? LevelTile { sound.slider.set(audio.output?.loudness ?? 0); sound.slider.isEnabled = audio.output != nil }
        (tiles[.music] as? PlayerTile)?.show(players.current)
        updateCovers()
        setNeedsLayout()
    }

    // MARK: Order

    private var chosen: [ControlKind] { StatusSettings.store.settings.controls?.compactMap(ControlKind.init) ?? ControlKind.usual }
    private func isUseful(_ kind: ControlKind) -> Bool { tiles[kind]?.exists == true }
    private var shown: [ControlKind] { chosen.filter(isUseful) }
    private var others: [ControlKind] { let chosen = chosen; return ControlKind.allCases.filter { isUseful($0) && !chosen.contains($0) } }
    private func keep(_ order: [ControlKind]) {
        StatusSettings.store.change { $0.controls = order == ControlKind.usual ? nil : order.map(\.rawValue) }
        updateCovers()
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func arrange(_ on: Bool) {
        isArranging = on
        edit.title = on ? tr("Done") : tr("Edit Controls")
        updateCovers()
        setNeedsLayout()
        setNeedsDisplay()
    }
    private func updateCovers() {
        let shown = shown
        for (kind, tile) in tiles {
            guard isArranging else { if tile.cover != nil { tile.cover = nil }; continue }
            let isShown = shown.contains(kind)
            guard tile.cover?.isShown != isShown else { continue }
            let cover = ArrangeCover(tile, isShown: isShown)
            cover.onPress = { [unowned self] in keep(isShown ? chosen.filter { $0 != kind } : chosen + [kind]) }
            cover.onMove = { [unowned self] in step(kind, $0) }
            cover.onDrag = { [unowned self] in drag(tile, by: $0) }
            cover.onDrop = { [unowned self] in dragged = nil; setNeedsLayout(); setNeedsDisplay() }
            tile.cover = cover
        }
    }
    private func step(_ kind: ControlKind, _ by: Int) {
        var order = shown
        guard let i = order.firstIndex(of: kind), order.indices.contains(i + by) else { return }
        order.swapAt(i, i + by)
        keep(complete(order))
    }
    /// With those that this computer cannot use now, where they were.
    private func complete(_ order: [ControlKind]) -> [ControlKind] {
        var out = order
        for (i, kind) in chosen.enumerated() where !isUseful(kind) { out.insert(kind, at: min(i, out.count)) }
        return out
    }
    /// Follows the mouse; the others make room where it is.
    private func drag(_ tile: ControlTile, by: Point) {
        if dragged == nil {
            dragged = (tile.kind, tile.frame, Point(0, 0))
            // Above the others.
            arrangeSubviews(subviews.filter { $0 !== tile } + [tile])
        }
        // The tile moves along with the mouse, and so does what `by` is measured from.
        let at = Point(tile.frame.x + by.x, tile.frame.y + by.y)
        dragged?.at = at
        let middle = Point(at.x + tile.frame.width / 2, at.y + tile.frame.height / 2)
        let order = shown
        if let over = order.first(where: { $0 != tile.kind && frames[$0]?.contains(middle) == true }), let from = order.firstIndex(of: tile.kind), let to = order.firstIndex(of: over) {
            var new = order
            new.remove(at: from)
            new.insert(tile.kind, at: to)
            // A large one must not swap back and forth with what it lands on.
            if places(new)[tile.kind]?.contains(middle) == true { keep(complete(new)) }
        }
        setNeedsLayout()
        setNeedsDisplay()
    }

    // MARK: Layout

    private var frames: [ControlKind: Rect] = [:]
    private func places(_ kinds: [ControlKind], below top: Double = ControlOverview.top) -> [ControlKind: Rect] {
        let all = ControlGrid.frames(kinds.map(\.cells)), rtl = Theme.isRightToLeft
        return Dictionary(uniqueKeysWithValues: zip(kinds, all).map { kind, r in
            (kind, Rect(Self.inset + (rtl ? ControlGrid.width - r.x - r.width : r.x), top + r.y, r.width, r.height))
        })
    }
    private func bottom(_ frames: [ControlKind: Rect], _ top: Double) -> Double { frames.values.map { $0.y + $0.height }.max() ?? top }

    /// Where everything goes, and how far down it reaches.
    private func arrangement() -> (shown: [ControlKind: Rect], others: [ControlKind: Rect], edit: Double, heading: Double, height: Double) {
        let first = places(shown), end = bottom(first, Self.top), edit = end + 14
        // Nothing is left to add while all are in use.
        guard isArranging, !others.isEmpty else { return (first, [:], edit, 0, edit + 24 + 8) }
        let heading = edit + 24 + 12, second = places(others, below: heading + 32)
        return (first, second, edit, heading, bottom(second, heading + 32) + 10)
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(ControlGrid.width + 2 * Self.inset, arrangement().height) }
    override func layout() {
        let all = arrangement()
        frames = all.shown
        for (kind, tile) in tiles {
            let r = all.shown[kind] ?? all.others[kind]
            tile.isHidden = r == nil
            guard let r else { tile.isPlaced = false; continue }
            if let dragged, dragged.kind == kind { tile.place(Rect(dragged.at.x, dragged.at.y, r.width, r.height), animated: false) }
            else { tile.place(r, animated: isArranging) }
        }
        let size = edit.naturalSize()
        edit.frame = Rect(((bounds.width - size.width) / 2).rounded(), all.edit, size.width, size.height)
        // On glass, as anything may be behind it.
        moreGlass.isHidden = all.others.isEmpty
        let words = more.naturalSize()
        moreGlass.frame = Rect(Theme.isRightToLeft ? bounds.width - Self.inset - words.width - 22 : Self.inset, all.heading, words.width + 22, 24)
        moreGlass.cornerRadius = 12
        more.frame = Rect(11, ((24 - words.height) / 2).rounded(), words.width, words.height)
        veil.frame = Rect(-26, -30, bounds.width + 52, all.height + 54)
    }
}
