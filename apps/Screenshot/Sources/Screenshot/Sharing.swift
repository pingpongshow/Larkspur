import CSharing
import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Another app wants to show the screen to somebody. The shell hears that from the
/// desktop portal, and has the window server start us. Here the user chooses what
/// is shown, and that is passed on as long as it is needed. An app that also wants to
/// control the computer, such as RustDesk, is asked for that in the same place.
final class Sharing {
    static let name = "org.larkspur.Shell", path = "/org/larkspur/Sharing", interface = "org.larkspur.Sharing"
    struct Request {
        var id: UInt32, app: String, kinds: UInt32, showsPointer: Bool
        /// It may also use the keyboard and the pointer; the answer may be kept for the next time.
        var controls = false, mayRemember = false
        /// The screen it was let see before, without asking again.
        var screen = ""
    }
    private let connection: Connection
    private var pickers: [UInt32: SharePicker] = [:], streams: [UInt32: ShareStream] = [:], ending: Bus.Subscription?, asking = 0
    /// Something has begun or ended.
    var onChange: () -> Void = {}
    var isBusy: Bool { asking > 0 || !pickers.isEmpty || !streams.isEmpty }
    var isOn: Bool { !streams.isEmpty }

    init(_ connection: Connection) { self.connection = connection }

    func next() {
        if ending == nil {
            ending = Bus.session.subscribe(Self.name, Self.path, Self.interface, "Ended") { [unowned self] signal in // Names on the bus, never shown.
                guard case .uint32(let id)? = signal.arguments.first else { return }
                pickers.removeValue(forKey: id)?.close()
                streams.removeValue(forKey: id)?.stop()
                onChange()
            }
        }
        asking += 1
        Bus.session.call(Self.name, Self.path, Self.interface, "Next") { [self] result in
            asking -= 1
            defer { onChange() }
            guard case .success(let a) = result, a.count == 7, case .uint32(let id) = a[0], let app = a[1].string, case .uint32(let kinds) = a[2], let pointer = a[3].bool,
                  let controls = a[4].bool, let mayRemember = a[5].bool, let screen = a[6].string else { return }
            ask(Request(id: id, app: app, kinds: kinds, showsPointer: pointer, controls: controls, mayRemember: mayRemember, screen: screen))
        }
    }
    func stop() {
        for (id, stream) in streams { stream.stop(); tell("Stopped", id) } // never shown
        streams = [:]
        onChange()
    }
    func screensChanged() { for stream in streams.values { stream.screensChanged() } }

    private func tell(_ what: String, _ id: UInt32, _ more: [BusValue] = []) { Bus.session.call(Self.name, Self.path, Self.interface, what, [.uint32(id)] + more) { _ in } }
    private func ask(_ request: Request) {
        // Let before, with nobody there to ask: the same screen again, while it is there.
        if !request.screen.isEmpty, let screen = Application.shared.screens.first(where: { $0.name == request.screen }) {
            return begin(SharePicker.Choice(screen: screen, window: nil, title: ""), request, remember: true)
        }
        connection.listWindows { [self] windows in
            pickers[request.id] = SharePicker(connection, request, request.kinds & 2 == 0 ? [] : windows) { [self] choice, remember in
                pickers[request.id] = nil
                if let choice { begin(choice, request, remember: remember) } else { tell("Refused", request.id) } // never shown
                onChange()
            }
            onChange()
        }
    }
    private func begin(_ choice: SharePicker.Choice, _ request: Request, remember: Bool) {
        let stream = ShareStream(connection, choice, pointer: request.showsPointer)
        streams[request.id] = stream
        let screen = choice.window == nil ? choice.screen.name : ""
        stream.onStart = { [unowned self, unowned stream] node in
            tell("Shared", request.id, [.uint32(node), .int32(Int32(stream.width)), .int32(Int32(stream.height)), .uint32(choice.window == nil ? 1 : 2), .string(screen), .bool(remember)]) // never shown
        }
        stream.onEnd = { [unowned self, unowned stream] in
            guard streams[request.id] === stream else { return }
            streams[request.id] = nil
            tell(stream.hasStarted ? "Stopped" : "Refused", request.id) // never shown
            onChange()
        }
        stream.start()
    }
}

/// One screen or window, as it is now and whenever it changes.
final class ShareStream {
    private let connection: Connection, choice: SharePicker.Choice, pointer: Bool
    private var share: OpaquePointer?, frames: [Pixels] = [], timer: EventLoop.Timer?, isOver = false, lastTime = 0.0, window: Connection.Window?, isLooking = true
    private(set) var width = 0, height = 0, hasStarted = false
    var onStart: (UInt32) -> Void = { _ in }, onEnd: () -> Void = {}
    /// What the C side gets hold of. It may outlive us by a moment.
    private final class Ear { weak var stream: ShareStream?; init(_ stream: ShareStream) { self.stream = stream } }
    private var ear: Unmanaged<Ear>?

    init(_ connection: Connection, _ choice: SharePicker.Choice, pointer: Bool) { (self.connection, self.choice, self.pointer, window) = (connection, choice, pointer, choice.window) }

    func start() { next(isFirst: true) }
    func stop() {
        guard !isOver else { return }
        isOver = true
        timer?.cancel()
        if let share { share_stop(share) }
        share = nil
        ear?.release()
        ear = nil
    }
    private func end() { guard !isOver else { return }; stop(); onEnd() }
    func screensChanged() { if window == nil, !Application.shared.screens.contains(where: { $0 === choice.screen }) { end() } }

    private func next(isFirst: Bool = false) {
        guard !isOver else { return }
        if let window {
            connection.take(window, shadow: false) { [weak self] picture, _ in
                guard let self, !isOver else { return }
                guard let picture else { return end() }
                got(UnsafeRawPointer(picture.pixels), picture.width, picture.height)
                wait()
            }
        } else {
            connection.take(choice.screen, pointer: pointer, onChange: !isFirst, reusing: frames.popLast()) { [weak self] pixels in
                guard let self, !isOver else { return }
                guard let pixels else { return end() }
                got(UnsafeRawPointer(pixels.memory), pixels.width, pixels.height)
                frames = [pixels]
                wait()
            }
        }
    }
    /// Thirty in a second are as many as a call sends. A window has to be looked at again to see whether it changed.
    private func wait() {
        let pace = isLooking ? window == nil ? 1.0 / 30 : 1.0 / 15 : 0.5, pause = max(0.001, lastTime + pace - EventLoop.now)
        Application.shared.loop.schedule(after: pause) { [weak self] in self?.lastTime = EventLoop.now; self?.next() }
    }
    private func got(_ pixels: UnsafeRawPointer, _ w: Int, _ h: Int) {
        if share == nil {
            (width, height) = (w, h)
            let ear = Unmanaged.passRetained(Ear(self)), loop = Application.shared.loop
            self.ear = ear
            share = share_start("Larkspur Screen", Int32(w), Int32(h), { data, state in // The name of the stream, never shown.
                let ear = Unmanaged<Ear>.fromOpaque(data!).takeUnretainedValue()
                Application.shared.loop.post { [weak ear] in if state < 0 { ear?.stream?.end() } else { ear?.stream?.isLooking = state == 1 } }
            }, ear.toOpaque())
            guard let share else { return end() }
            share_frame(share, pixels, Int32(w), Int32(h))
            let handle = UInt(bitPattern: share)
            loop.inBackground({ share_node(OpaquePointer(bitPattern: handle)!) }) { [weak self] node in
                guard let self, !isOver else { return }
                guard node != 0 else { return end() }
                hasStarted = true
                onStart(node)
            }
            // Who comes later, or lost one on the way, gets the same again.
            timer = loop.schedule(after: 1, every: 1) { [weak self] in if let share = self?.share { share_again(share) } }
        } else if let share { share_frame(share, pixels, Int32(w), Int32(h)) }
    }
}

/// "Firefox wants to share your screen", with all there is as small pictures.
final class SharePicker {
    struct Choice { var screen: Screen, window: Connection.Window?, title: String }
    private let window: Window, done: (Choice?, Bool) -> Void, tiles: [ShareTile], share: Button
    private var isOver = false, chosen: Int?, remember: Checkbox?

    init(_ connection: Connection, _ request: Sharing.Request, _ windows: [Connection.Window], _ done: @escaping (Choice?, Bool) -> Void) {
        self.done = done
        let screens = Application.shared.screens
        var choices = request.kinds & 1 == 0 ? [] : screens.enumerated().map { Choice(screen: $1, window: nil, title: screens.count == 1 ? tr("Entire Screen") : tr("Screen \($0 + 1)")) }
        for w in windows { if let screen = screens.first(where: { $0.name == w.screen }) { choices.append(Choice(screen: screen, window: w, title: w.title.isEmpty ? tr("Window") : w.title)) } }
        tiles = choices.map(ShareTile.init)
        share = Button(request.controls ? tr("Allow") : tr("Share"), style: .prominent) {}
        window = Window(title: request.controls ? tr("Control This Computer") : tr("Share Your Screen"), size: Size(660, 480), minimumSize: Size(480, 360))
        let cancel = Button(tr("Don’t Allow")) {}
        let title = Label(request.controls ? tr("“\(request.app)” wants to see and control this computer.") : tr("“\(request.app)” wants to show your screen to others."), font: Font(size: 15, weight: 650), maxLines: 2)
        title.isHeading = true
        let text = Label(request.controls ? tr("Whoever uses it from afar can type and use the pointer as you can. Choose the screen. The menu bar shows it as long as it goes on, and ends it.")
                                          : tr("Choose what they can see. The menu bar shows it as long as it goes on, and ends it."), font: Font(size: 12.5), isSecondary: true, maxLines: 3)
        if request.mayRemember { remember = Checkbox(tr("Allow without asking again"), state: .on) }
        window.content.addSubview(Filling(PickerBody(title, text, tiles, [cancel, share], remember)))
        share.isEnabled = false
        for (i, tile) in tiles.enumerated() {
            tile.onPress = { [unowned self] in choose(i) }
            tile.onOpen = { [unowned self] in choose(i); finish(choices[i]) }
        }
        // One screen to control is the answer already; only Allow is left.
        if request.controls, tiles.count == 1 { choose(0) }
        cancel.action = { [unowned self] in finish(nil) }
        share.action = { [unowned self] in if let chosen { finish(choices[chosen]) } }
        window.onClose = { [unowned self] in finish(nil) }
        // Their pictures, taken before our window is in them.
        for (tile, choice) in zip(tiles, choices) {
            func show(_ picture: Raster?) {
                guard let picture else { return }
                let scale = min(1, 400 / Double(max(picture.width, picture.height)))
                tile.image = picture.scaled(to: max(1, Int(Double(picture.width) * scale)), max(1, Int(Double(picture.height) * scale)))?.image
            }
            if let w = choice.window { connection.take(w, shadow: false) { picture, _ in show(picture) } } else { connection.take(choice.screen, pointer: false) { show($0?.raster(isOpaque: true)) } }
        }
        window.activate()
    }
    func close() { guard !isOver else { return }; isOver = true; window.close() }
    private var remembers: Bool { remember?.state == .on }
    private func choose(_ i: Int) {
        chosen = i
        for (n, tile) in tiles.enumerated() { tile.isChosen = n == i }
        share.isEnabled = true
        window.accessibilityNeedsUpdate()
    }
    private func finish(_ choice: Choice?) {
        guard !isOver else { return }
        isOver = true
        window.close()
        // Its button is still at work.
        let remembers = remembers
        Application.shared.loop.post { [done] in withExtendedLifetime(self) { done(choice, remembers) } }
    }
}

private final class ShareTile: PressControl {
    let choice: SharePicker.Choice
    var onPress: () -> Void = {}, onOpen: () -> Void = {}
    var image: Image? { didSet { setNeedsDisplay() } }
    var isChosen = false { didSet { if isChosen != oldValue { setNeedsDisplay() } } }
    private let name: Label
    init(_ choice: SharePicker.Choice) {
        self.choice = choice
        name = Label(choice.title, font: Font(size: 12), alignment: .center)
        super.init()
        name.isAccessibilityHidden = true
        addSubview(name)
    }
    override func press() { onPress() }
    override func keyDown(_ event: KeyEvent) -> Bool { if event.key == .returnKey { onOpen(); return true }; return super.keyDown(event) }
    override var ringRadius: Double { 12 }
    override func layout() { name.frame = Rect(8, bounds.height - 26, bounds.width - 16, 18) }
    override func draw(_ canvas: Canvas) {
        let place = Rect(8, 8, bounds.width - 16, bounds.height - 40)
        canvas.fill(bounds, radius: 12, isChosen ? theme.accent.opacity(0.18) : theme.text.opacity(isPressed ? 0.09 : 0.04))
        if isChosen { canvas.stroke(bounds.insetBy(1), radius: 11, width: 2, theme.accent) }
        if let image {
            let scale = min(place.width / Double(image.width), place.height / Double(image.height)), w = Double(image.width) * scale, h = Double(image.height) * scale
            canvas.draw(image, in: Rect(place.x + (place.width - w) / 2, place.y + (place.height - h) / 2, w, h))
        }
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? {
        var out = Accessibility(.radioButton, label: choice.title)
        (out.isSelected, out.actions) = (isChosen, [.press])
        return out
    }
}
private final class PickerBody: View {
    private let title: Label, text: Label, grid: Grid, scroller: ScrollView, buttons: [Button], option: Checkbox?
    private final class Grid: View {
        let tiles: [ShareTile]
        init(_ tiles: [ShareTile]) { self.tiles = tiles; super.init(); tiles.forEach(addSubview) }
        private func across(_ w: Double) -> Int { max(2, Int((w + 12) / 200)) }
        override func naturalSize(forWidth width: Double? = nil) -> Size { let w = width ?? 620, n = across(w), rows = (tiles.count + n - 1) / n; return Size(w, Double(rows) * 162 - 12 + 8) }
        override func layout() {
            let n = across(bounds.width), w = (bounds.width - Double(n - 1) * 12) / Double(n)
            for (i, tile) in tiles.enumerated() { let col = Theme.isRightToLeft ? n - 1 - i % n : i % n; tile.frame = Rect(Double(col) * (w + 12), 4 + Double(i / n) * 162, w, 150) }
        }
    }
    init(_ title: Label, _ text: Label, _ tiles: [ShareTile], _ buttons: [Button], _ option: Checkbox? = nil) {
        (self.title, self.text, self.buttons, self.option, grid) = (title, text, buttons, option, Grid(tiles))
        scroller = ScrollView(grid)
        super.init()
        for view in [title, text, scroller] + buttons + [option].compactMap { $0 } as [View] { addSubview(view) }
    }
    override func layout() {
        let w = bounds.width - 40, top = text.naturalSize(forWidth: w).height > 36 ? 100.0 : 84.0
        title.frame = Rect(20, 16, w, 22)
        text.frame = Rect(20, 42, w, top - 50)
        scroller.frame = Rect(20, top, w, max(0, bounds.height - top - 60))
        if let option {
            let size = option.naturalSize()
            option.frame = Rect(Theme.isRightToLeft ? bounds.width - 20 - size.width : 20, bounds.height - 18 - 28 + (28 - size.height) / 2, size.width, size.height)
        }
        var x = bounds.width - 20
        for button in buttons.reversed() {
            let size = button.naturalSize()
            x -= size.width
            button.frame = Rect(Theme.isRightToLeft ? bounds.width - x - size.width : x, bounds.height - 18 - size.height, size.width, size.height)
            x -= 10
        }
    }
}
