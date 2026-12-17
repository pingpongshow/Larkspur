import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Corrections of one photo: light and colours, filters, and which part of it is left.
final class Editor: View {
    let photo: Photo
    private(set) var look: Look { didSet { if look != oldValue { changed() } } }
    private let first: Look, owner: PhotoWindow, stage = Stage(), panel: Panel
    private var steps: [Look] = [], undone: [Look] = [], lastChange: (name: String, time: Double) = ("", 0)
    private var source: Raster?, full = Size(0, 0), isBusy = false, isWaiting = false, isSaving = false

    init(_ photo: Photo, _ owner: PhotoWindow) {
        (self.photo, self.owner) = (photo, owner)
        first = Library.shared.look(of: photo.path)
        look = first
        panel = Panel()
        super.init()
        panel.editor = self
        stage.editor = self
        addSubview(stage); addSubview(panel)
        panel.build()
        let path = Library.shared.source(photo.path)
        Application.shared.loop.inBackground({ try? PictureFile.read(path, fitting: 2048, 2048).get() }) { [weak self] found in
            guard let self else { return }
            guard let found, let r = found.frames.first, found.frames.count == 1 else {
                let name = photo.name, window = owner.window
                owner.endEditing()
                Alert(found == nil ? tr("“\(name)” can’t be read.") : tr("“\(name)” moves."), message: found == nil ? tr("Its original may be gone.") : tr("Only pictures that stand still can be changed."), style: .warning).show(on: window)
                return
            }
            source = r
            full = Size(Double(found.width), Double(found.height))
            panel.showFilters(r)
            changed()
        }
    }
    static let panelWidth = 264.0
    override func layout() {
        let w = min(Self.panelWidth, bounds.width * 0.45), rtl = Theme.isRightToLeft
        stage.frame = Rect(rtl ? w : 0, 0, bounds.width - w, bounds.height)
        panel.frame = Rect(rtl ? 0 : bounds.width - w, 0, w, bounds.height)
    }

    // MARK: Changing

    var isCropping: Bool { panel.page == 2 }
    var hasChanges: Bool { look != first }
    /// A change that goes on, such as of a slider, is one step.
    func change(_ name: String, _ edit: (inout Look) -> Void) {
        var new = look
        edit(&new)
        guard new != look, !isSaving else { return }
        let now = EventLoop.now
        if name.isEmpty || name != lastChange.name || now - lastChange.time > 1.2 { steps.append(look) }
        lastChange = (name, now)
        undone = []
        look = new
    }
    func undo() { if let last = steps.popLast() { undone.append(look); lastChange.name = ""; look = last } }
    func redo() { if let next = undone.popLast() { steps.append(look); lastChange.name = ""; look = next } }
    var canUndo: Bool { !steps.isEmpty }
    var canRedo: Bool { !undone.isEmpty }
    func pageChanged() { changed() }
    private func changed() {
        panel.update()
        stage.isCropping = isCropping
        stage.crop = look.crop
        owner.editingChanged()
        render()
    }
    /// Only the last state is made, however fast a slider moves.
    private func render() {
        guard let source else { return }
        guard !isBusy else { isWaiting = true; return }
        isBusy = true
        let look = look, cuts = !isCropping
        Application.shared.loop.inBackground({ () -> (Raster, Image?) in let r = Render.make(source, look, cuts: cuts); return (r, r.image) }) { [weak self] r, image in
            guard let self else { return }
            isBusy = false
            stage.show(image, Size(Double(r.width), Double(r.height)), cuts == !isCropping)
            if isWaiting { isWaiting = false; render() }
        }
    }
    /// The shape of the turned photo, width by height.
    var shape: Double { let s = source.map { Double($0.width) / Double(max(1, $0.height)) } ?? 1; return look.quarters % 2 == 1 ? 1 / s : s }
    /// How large it will be, in pixels.
    var size: (Int, Int) {
        let (w, h) = look.quarters % 2 == 1 ? (full.height, full.width) : (full.width, full.height), g = look.angle == 0 || w == 0 ? 1 : Look.growth(w, h, look.angle)
        return (Int((w * look.width / g).rounded()), Int((h * look.height / g).rounded()))
    }
    func improve() { if let source { let tone = Render.better(source); change("") { $0.tone = tone } } }
    /// The largest part with that shape around the middle of what is chosen now.
    func setShape(_ ratio: Double?) {
        guard let ratio else { return }
        change("") { l in
            let r = ratio / shape, c = l.crop, middle = Point(c.x + c.width / 2, c.y + c.height / 2)
            var (w, h) = r >= 1 ? (1.0, 1 / r) : (r, 1.0)
            // As much of it as was chosen before.
            let f = min(1, max(c.width / w, c.height / h)); (w, h) = (w * f, h * f)
            l.crop = Rect(min(max(middle.x - w / 2, 0), 1 - w), min(max(middle.y - h / 2, 0), 1 - h), w, h)
        }
    }

    func done() {
        guard !isSaving else { return }
        guard hasChanges else { return owner.endEditing() }
        isSaving = true
        panel.isBusy = true
        Library.shared.apply(look, to: photo) { [self] path, problem in
            isSaving = false
            panel.isBusy = false
            if let problem { Alert(problem.title, message: problem.message, style: .warning).show(on: owner.window); return }
            owner.endEditing(path)
        }
    }
    func cancel() { if !isSaving { owner.endEditing() } }

    override func keyDown(_ event: KeyEvent) -> Bool {
        if event.key == .escape, event.modifiers.isEmpty { cancel(); return true }
        if event.key == .returnKey, event.modifiers.isEmpty { done(); return true }
        return false
    }
    override var acceptsFocus: Bool { true }
}

/// The photo as it will be, and the frame around what is left of it.
private final class Stage: View {
    weak var editor: Editor?
    private var image: Image?, size = Size(1, 1)
    var isCropping = false { didSet { if isCropping != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    var crop = Rect(0, 0, 1, 1) { didSet { if crop != oldValue { setNeedsDisplay() } } }
    private var isRight = true
    func show(_ new: Image?, _ s: Size, _ isRight: Bool) { (image, size, self.isRight) = (new, s, isRight); setNeedsDisplay() }
    private var area: Rect {
        let room = bounds.insetBy(28), f = min(room.width / size.width, room.height / size.height, 2)
        return Rect(room.x + (room.width - size.width * f) / 2, room.y + (room.height - size.height * f) / 2, size.width * f, size.height * f)
    }
    private var frameNow: Rect { let a = area; return Rect(a.x + crop.x * a.width, a.y + crop.y * a.height, crop.width * a.width, crop.height * a.height) }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, Color(hex: 0x17181B))
        guard let image else { return }
        let a = area
        canvas.draw(image, in: a)
        guard isCropping, isRight else { return }
        let c = frameNow, dark = Color(0.05, 0.05, 0.06, 0.62), white = Color(1, 1, 1)
        canvas.fill(Rect(a.x, a.y, a.width, c.y - a.y), dark)
        canvas.fill(Rect(a.x, c.y + c.height, a.width, a.y + a.height - c.y - c.height), dark)
        canvas.fill(Rect(a.x, c.y, c.x - a.x, c.height), dark)
        canvas.fill(Rect(c.x + c.width, c.y, a.x + a.width - c.x - c.width, c.height), dark)
        // Lines through the thirds, and finer ones to see what is level.
        let isTurning = editor?.look.angle != 0 && grip == nil, parts = isTurning ? 9 : 3
        for i in 1..<parts {
            let o = i % (parts / 3) == 0 ? 0.5 : 0.2, f = Double(i) / Double(parts)
            canvas.fill(Rect(c.x + c.width * f - 0.5, c.y, 1, c.height), Color(1, 1, 1, o))
            canvas.fill(Rect(c.x, c.y + c.height * f - 0.5, c.width, 1), Color(1, 1, 1, o))
        }
        canvas.stroke(c, width: 1.5, white)
        let l = min(20, c.width / 3, c.height / 3), t = 4.0
        for (x, y, dx, dy) in [(c.x, c.y, 1.0, 1.0), (c.x + c.width, c.y, -1, 1), (c.x, c.y + c.height, 1, -1), (c.x + c.width, c.y + c.height, -1, -1)] {
            canvas.fill(Rect(min(x - dx * t / 2, x + dx * l), min(y - dy * t, y), l + t / 2, t), white)
            canvas.fill(Rect(min(x - dx * t, x), min(y - dy * t / 2, y + dy * l), t, l + t / 2), white)
        }
        if isFocused { canvas.stroke(c.insetBy(-5), width: 2, theme.accent) }
    }

    // MARK: Moving the frame

    /// Which edges are moved: -1 for left or top, 1 for right or bottom. Both 0 moves all of it.
    private var grip: (x: Int, y: Int, at: Point, from: Rect)?
    private func edges(_ p: Point) -> (Int, Int)? {
        let c = frameNow, reach = 12.0
        guard c.insetBy(-reach).contains(p) else { return nil }
        let x = abs(p.x - c.x) < reach ? -1 : abs(p.x - c.x - c.width) < reach ? 1 : 0, y = abs(p.y - c.y) < reach ? -1 : abs(p.y - c.y - c.height) < reach ? 1 : 0
        return (x, y)
    }
    private var pointed: (Int, Int)?
    override var acceptsMouse: Bool { isCropping }
    override var acceptsFocus: Bool { isCropping }
    override func focusChanged() { setNeedsDisplay() }
    override var cursor: CursorShape {
        guard isCropping, let (x, y) = pointed else { return .arrow }
        return x == 0 && y == 0 ? .openHand : x == 0 ? .resizeVertical : y == 0 ? .resizeHorizontal : x == y ? .resizeDiagonalDown : .resizeDiagonalUp
    }
    override func mouseMoved(_ event: MouseEvent) { pointed = edges(event.location); cursorChanged() }
    override func mouseDown(_ event: MouseEvent) { if isCropping, let (x, y) = edges(event.location) { grip = (x, y, event.location, crop) } }
    override func mouseUp(_ event: MouseEvent) { grip = nil; setNeedsDisplay() }
    override func mouseDragged(_ event: MouseEvent) {
        guard let g = grip else { return }
        let a = area
        editor?.change("frame") { $0.crop = Self.moved(g.from, g.x, g.y, (event.location.x - g.at.x) / a.width, (event.location.y - g.at.y) / a.height, ratio: editor?.ratio, least: 24 / max(a.width, 1), 24 / max(a.height, 1)) }
    }
    /// The frame after some of its edges were moved. `ratio` is its width by its height, in parts of the photo.
    static func moved(_ r: Rect, _ x: Int, _ y: Int, _ dx: Double, _ dy: Double, ratio: Double?, least w0: Double, _ h0: Double) -> Rect {
        if x == 0, y == 0 { return Rect(min(max(r.x + dx, 0), 1 - r.width), min(max(r.y + dy, 0), 1 - r.height), r.width, r.height) }
        var (l, t, e, b) = (r.x, r.y, r.x + r.width, r.y + r.height)
        if x < 0 { l = min(max(l + dx, 0), e - w0) } else if x > 0 { e = max(min(e + dx, 1), l + w0) }
        if y < 0 { t = min(max(t + dy, 0), b - h0) } else if y > 0 { b = max(min(b + dy, 1), t + h0) }
        guard let ratio else { return Rect(l, t, e - l, b - t) }
        // The other side follows, from the corner or the middle that stays.
        var w = e - l, h = b - t
        if x != 0, y == 0 { h = w / ratio } else if y != 0, x == 0 { w = h * ratio } else if w / h > ratio { w = h * ratio } else { h = w / ratio }
        let mx = r.x + r.width / 2, my = r.y + r.height / 2
        let roomW = x < 0 ? r.x + r.width : x > 0 ? 1 - r.x : 2 * min(mx, 1 - mx), roomH = y < 0 ? r.y + r.height : y > 0 ? 1 - r.y : 2 * min(my, 1 - my)
        let f = min(1, roomW / w, roomH / h); (w, h) = (w * f, h * f)
        return Rect(x < 0 ? r.x + r.width - w : x > 0 ? r.x : mx - w / 2, y < 0 ? r.y + r.height - h : y > 0 ? r.y : my - h / 2, w, h)
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard isCropping, let editor else { return false }
        let (dx, dy): (Double, Double)
        switch event.key { case .left: (dx, dy) = (-0.01, 0); case .right: (dx, dy) = (0.01, 0); case .up: (dx, dy) = (0, -0.01); case .down: (dx, dy) = (0, 0.01); default: return false }
        let sizes = event.modifiers == .shift
        guard sizes || event.modifiers.isEmpty else { return false }
        editor.change("frame") { $0.crop = Self.moved($0.crop, sizes && dx != 0 ? 1 : 0, sizes && dy != 0 ? 1 : 0, dx, dy, ratio: editor.ratio, least: 0.05, 0.05) }
        return true
    }
    override var accessibility: Accessibility? {
        guard isCropping else { return Accessibility(.image, label: tr("Photo")) }
        var a = Accessibility(.image, label: tr("Frame"))
        a.description = tr("The arrow keys move it, and with Shift they change its size.")
        return a
    }
}

extension Editor {
    static let shapes: [(String, Double?)] = [(tr("Free"), nil), (tr("Original"), 0), (tr("Square"), 1), ("3 : 2", 1.5), ("4 : 3", 4 / 3.0), ("16 : 9", 16 / 9.0), ("2 : 3", 2 / 3.0), ("3 : 4", 0.75), ("9 : 16", 9 / 16.0)]
    /// Of the frame, in parts of the photo; nil if it is free.
    var ratio: Double? {
        guard let r = Self.shapes[panel.shapeIndex].1 else { return nil }
        return r == 0 ? 1 : r / shape
    }
}

/// The controls at the side.
private final class Panel: View {
    weak var editor: Editor!
    private let tabs: SegmentedControl, done = Button(tr("Done"), style: .prominent) {}, cancel = Button(tr("Cancel")) {}, spinner = Spinner()
    private let pages = View(), light: ScrollView, filters: ScrollView, frame_: ScrollView
    private let lightStack = Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill), filterGrid = FilterGrid(), frameStack = Stack(.vertical, spacing: 12, insets: Insets(16), alignment: .fill)
    private var sliders: [(WritableKeyPath<Tone, Double>, ToneRow)] = [], details: [(WritableKeyPath<Detail, Double>, ToneRow)] = []
    private let turn = Slider(0, in: -45...45), angle = Label("0°", isSecondary: true), size = Label("", isSecondary: true), reset = Button(tr("Back to the Original")) {}
    private(set) var page = 0, shapeIndex = 0
    var isBusy = false { didSet { done.isEnabled = !isBusy; cancel.isEnabled = !isBusy; spinner.isHidden = !isBusy } }
    init() {
        var chosen: (Int) -> Void = { _ in }
        tabs = SegmentedControl([tr("Adjust"), tr("Filters"), tr("Crop")]) { chosen($0) }
        (light, filters, frame_) = (ScrollView(lightStack), ScrollView(filterGrid), ScrollView(frameStack))
        super.init()
        chosen = { [unowned self] in show($0) }
    }
    func build() {
        unowned let editor = editor!
        let better = Button(tr("Improve by Itself"), symbol: .wand) { editor.improve() }
        lightStack.addSubview(better)
        for (i, (name, symbol, key)) in Tone.keys.enumerated() {
            if i == 0 { lightStack.addSubview(Heading(tr("Light"))) } else if i == 4 { lightStack.addSubview(Heading(tr("Color"))) }
            let row = ToneRow(name, Symbol.of(symbol)) { v in editor.change(name) { $0.tone[keyPath: key] = v } }
            sliders.append((key, row))
            lightStack.addSubview(row)
        }
        lightStack.addSubview(Heading(tr("Detail")))
        for (name, symbol, key, range) in Detail.keys {
            let row = ToneRow(name, Symbol.of(symbol), range: range) { v in editor.change(name) { $0.detail[keyPath: key] = v } }
            details.append((key, row))
            lightStack.addSubview(row)
        }
        filterGrid.onPick = { f in editor.change("") { $0.filter = f } }
        let left = ButtonGroup.Item(.rotateLeft, tr("Rotate Left")) { editor.change("") { $0.turn(.left) } }
        let right = ButtonGroup.Item(.rotateRight, tr("Rotate Right")) { editor.change("") { $0.turn(.right) } }
        let flip = ButtonGroup.Item(.flip, tr("Flip")) { editor.change("") { $0.turn(.mirrored) } }
        let shape = PopUpButton(Editor.shapes.map(\.0)) { [unowned self] i in shapeIndex = i; editor.setShape(Editor.shapes[i].1.map { $0 == 0 ? editor.shape : $0 }) }
        shape.accessibilityLabel = tr("Shape")
        turn.onChange = { v in editor.change("angle") { $0.angle = abs(v) < 0.4 ? 0 : (v * 10).rounded() / 10 } }
        turn.accessibilityLabel = tr("Straighten")
        turn.origin = 0
        for v in [Stack(.horizontal, alignment: .center, [Label(tr("Turn")), Spacer(), ButtonGroup([left, right, flip])]), Stack(.horizontal, alignment: .center, [Label(tr("Shape")), Spacer(), shape]),
                  Stack(.vertical, spacing: 4, alignment: .fill, [Stack(.horizontal, [Label(tr("Straighten")), Spacer(), angle]), turn]), size] as [View] { frameStack.addSubview(v) }
        for s in [light, filters, frame_] { pages.addSubview(s) }
        done.action = { editor.done() }
        cancel.action = { editor.cancel() }
        reset.action = { editor.change("") { $0 = Look() } }
        spinner.isHidden = true
        for v in [tabs, pages, reset, cancel, done, spinner] as [View] { addSubview(v) }
        show(0)
    }
    private func show(_ i: Int) {
        page = i
        for (n, s) in [light, filters, frame_].enumerated() { s.isHidden = n != i }
        editor.pageChanged()
    }
    func showFilters(_ r: Raster) { filterGrid.show(r) }
    func update() {
        let look = editor.look
        for (key, row) in sliders { row.set(look.tone[keyPath: key]) }
        for (key, row) in details { row.set(look.detail[keyPath: key]) }
        filterGrid.chosen = look.filter
        if turn.value != look.angle { turn.set(look.angle) }
        angle.text = look.angle.formatted(.number.precision(.fractionLength(0...1))) + "°"
        let (w, h) = editor.size
        size.text = w > 0 ? tr("\(w) × \(h) pixels") : ""
        reset.isEnabled = !look.isNothing
    }
    override func layout() {
        let w = bounds.width, h = bounds.height
        tabs.frame = Rect(14, 14, w - 28, 26)
        pages.frame = Rect(0, 48, w, max(0, h - 48 - 92))
        for s in [light, filters, frame_] { s.frame = pages.bounds }
        reset.frame = Rect(14, h - 82, w - 28, 28)
        let half = (w - 36) / 2
        cancel.frame = Rect(14, h - 44, half, 28)
        done.frame = Rect(22 + half, h - 44, half, 28)
        spinner.frame = Rect(w / 2 - 8, h - 112, 16, 16)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        canvas.fill(Rect(Theme.isRightToLeft ? bounds.width - 1 : 0, 0, 1, bounds.height), theme.separator)
    }
}

/// A name, how much, and its slider. A double click on the name takes it back.
private final class ToneRow: View {
    private let name: Label, value = Label("0", isSecondary: true), slider: Slider, symbol: Symbol, onChange: (Double) -> Void
    init(_ title: String, _ symbol: Symbol, range: ClosedRange<Double> = -1...1, _ onChange: @escaping (Double) -> Void) {
        name = Label(title)
        slider = Slider(0, in: range, onChange: { onChange(abs($0) < 0.02 ? 0 : ($0 * 100).rounded() / 100) })
        (self.symbol, self.onChange) = (symbol, onChange)
        super.init()
        slider.accessibilityLabel = title
        slider.origin = 0
        value.alignment = .trailing
        for v in [name, value, slider] as [View] { addSubview(v) }
    }
    func set(_ v: Double) { if slider.value != v { slider.set(v) }; value.text = (v * 100).rounded().formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false))) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 220, 42) }
    override func layout() {
        let rtl = Theme.isRightToLeft, w = bounds.width
        name.frame = Rect(rtl ? 60 : 24, 0, w - 84, 18)
        value.frame = Rect(rtl ? 0 : w - 50, 0, 50, 18)
        slider.frame = Rect(0, 20, w, 20)
    }
    override func draw(_ canvas: Canvas) { canvas.draw(symbol, in: Rect(Theme.isRightToLeft ? bounds.width - 18 : 0, 0, 18, 18), size: 17, theme.secondaryText) }
    override var acceptsMouse: Bool { true }
    override func mouseDown(_ event: MouseEvent) { if event.clickCount == 2, event.location.y < 20 { onChange(0) } }
}

/// The photo with each filter.
private final class FilterGrid: View {
    var onPick: (Filter) -> Void = { _ in }
    var chosen = Filter.none { didSet { if chosen != oldValue { tiles.forEach { $0.setNeedsDisplay() } } } }
    private var tiles: [Tile] = []
    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        super.init(frame: frame)
        tiles = Filter.shown.map { Tile($0, self) }
        tiles.forEach { addSubview($0) }
    }
    func show(_ r: Raster) {
        Application.shared.loop.inBackground({ () -> [Image?] in
            let f = 220 / Double(min(r.width, r.height)), small = f < 1 ? r.scaled(to: max(1, Int(Double(r.width) * f)), max(1, Int(Double(r.height) * f))) ?? r : r
            return Filter.shown.map { Render.coloured(small, [$0.tone]).image }
        }) { [weak self] images in for (t, i) in zip(self?.tiles ?? [], images) { t.image = i; t.setNeedsDisplay() } }
    }
    private func tile(_ width: Double) -> Double { ((width - 32 - 12) / 2).rounded(.down) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { let w = width ?? Editor.panelWidth; return Size(w, 12 + Double((tiles.count + 1) / 2) * (tile(w) + 30)) }
    override func layout() {
        let t = tile(bounds.width)
        for (i, v) in tiles.enumerated() { let c = Theme.isRightToLeft ? 1 - i % 2 : i % 2; v.frame = Rect(16 + Double(c) * (t + 12), 8 + Double(i / 2) * (t + 30), t, t + 24) }
    }
    private final class Tile: PressControl {
        let filter: Filter
        var image: Image?
        private unowned let grid: FilterGrid
        private var text = CachedText()
        init(_ f: Filter, _ grid: FilterGrid) { (filter, self.grid) = (f, grid); super.init() }
        override func press() { grid.onPick(filter) }
        override var ringRect: Rect { Rect(0, 0, bounds.width, bounds.width) }
        override func draw(_ canvas: Canvas) {
            let w = bounds.width, a = Rect(0, 0, w, w), isChosen = grid.chosen == filter
            if let image { canvas.fill(a, with: image, radius: 8) } else { canvas.fill(a, radius: 8, theme.controlBackground) }
            if isChosen { canvas.stroke(a.insetBy(1.5), radius: 7, width: 3, theme.accent) }
            text.draw(filter.title, in: Rect(0, w + 4, w, 18), font: Font(size: 12, weight: isChosen ? 600 : 400), color: theme.text, alignment: .center, on: canvas)
            drawFocusRing(canvas)
        }
        override var accessibility: Accessibility? {
            var a = Accessibility(.radioButton, label: filter.title)
            (a.isSelected, a.actions) = (grid.chosen == filter, [.press])
            a.toggle = grid.chosen == filter ? .on : .off
            return a
        }
    }
}
