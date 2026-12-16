import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// Chooses a part of a film or of music: all of it as a strip, with a handle at
/// each end of what is kept.
final class TrimBar: FilmGlass {
    static let height = 108.0
    let play: GlyphButton
    private unowned let owner: PlayerWindow
    private let isOnFilm: Bool, begin: Handle, end: Handle, cancel: Button, label = CachedTexts()
    private var images: [Image?], waves: [Float] = []
    private static let count = 14
    var position = 0.0 { didSet { if position != oldValue { heard() } } }

    init(_ owner: PlayerWindow) {
        (self.owner, isOnFilm) = (owner, owner.isFilm)
        images = Array(repeating: nil, count: Self.count)
        play = GlyphButton(.play, tr("Play"), size: 22, isOnFilm: owner.isFilm) { [unowned owner] in owner.toggle() }
        begin = Handle(tr("Start", context: "trim"), 0); end = Handle(tr("End", context: "trim"), owner.duration)
        cancel = Button(tr("Cancel")) { [unowned owner] in owner.endTrimming() }
        super.init()
        let save = Button(tr("Save…"), style: .prominent) { [unowned self] in self.saveIt() }
        self.saveButton = save
        for v in [play, cancel, save, begin, end] as [View] { addSubview(v) }
        for handle in [begin, end] {
            handle.onMove = { [unowned self] time, isDone in moved(handle, time, isDone) }
            handle.timeAt = { [unowned self] x in time(x) }
            handle.limits = { [unowned self] in handle === begin ? 0...max(0, end.time - 0.1) : min(begin.time + 0.1, owner.duration)...owner.duration }
        }
        begin.isFirst = true
        fill()
    }
    private var saveButton: Button!

    /// Reads the pictures, or how loud it is.
    private func fill() {
        let path = owner.file.path, duration = owner.duration, count = Self.count, loop = Application.shared.loop
        if isOnFilm {
            let stopped = Flag()
            onGone = { stopped.isSet = true }
            loop.inBackground({
                guard let stills = FilmStills(path) else { return }
                for i in 0..<count where !stopped.isSet {
                    let image = stills.picture(at: duration * (Double(i) + 0.5) / Double(count), most: 220)
                    loop.post { [weak self] in self?.images[i] = image; self?.setNeedsDisplay() }
                }
            }) {}
        } else {
            loop.inBackground({ loudness(of: path, parts: 260) }) { [weak self] in self?.waves = $0 ?? []; self?.setNeedsDisplay() }
        }
    }
    private final class Flag: @unchecked Sendable { var isSet = false }
    private var onGone: () -> Void = {}
    deinit { onGone() }

    private var area: Rect { Rect(30, 14, bounds.width - 60, 50) }
    private func x(_ time: Double) -> Double { area.x + area.width * time / max(owner.duration, 0.001) }
    private func time(_ x: Double) -> Double { min(max((x - area.x) / area.width, 0), 1) * owner.duration }
    override func layout() {
        let r = area
        begin.frame = Rect(x(begin.time) - 14, r.y - 3, 14, r.height + 6)
        end.frame = Rect(x(end.time), r.y - 3, 14, r.height + 6)
        play.frame = Rect(16, 71, 32, 32)
        let s = saveButton.naturalSize(), c = cancel.naturalSize()
        saveButton.frame = Rect(bounds.width - 18 - s.width, 73, s.width, s.height)
        cancel.frame = Rect(saveButton.frame.x - 8 - c.width, 73, c.width, c.height)
    }
    private func moved(_ handle: Handle, _ time: Double, _ isDone: Bool) {
        handle.time = time
        owner.player.pause()
        owner.seek(handle === end ? max(0, time - 0.04) : time)
        setNeedsLayout(); setNeedsDisplay()
    }
    /// It plays only what is kept.
    private func heard() {
        setNeedsDisplay()
        if owner.player.isPlaying, position >= end.time - 0.01 || position < begin.time - 0.2 { let over = position >= end.time - 0.01; owner.seek(begin.time); if over { owner.player.pause() } }
    }
    override func mouseDown(_ event: MouseEvent) { if area.insetBy(-4).contains(event.location) { owner.seek(min(max(time(event.location.x), begin.time), end.time)) } }
    override func mouseDragged(_ event: MouseEvent) { if area.insetBy(-30).contains(event.location) { owner.seek(min(max(time(event.location.x), begin.time), end.time)) } }
    override func animate(by dt: Double) -> Bool {
        guard !isOnFilm else { return false }
        position = owner.player.position
        return owner.player.isPlaying
    }

    override func draw(_ canvas: Canvas) {
        if isOnFilm { super.draw(canvas) }
        let r = area, ink = isOnFilm ? Color(1, 1, 1) : theme.text
        canvas.clipped(to: r, radius: 5) {
            canvas.fill(r, isOnFilm ? Color(0, 0, 0, 0.5) : theme.track)
            if isOnFilm {
                let w = r.width / Double(images.count)
                for (i, image) in images.enumerated() {
                    guard let image else { continue }
                    let f = max(w / Double(image.width), r.height / Double(image.height)), s = Size(Double(image.width) * f, Double(image.height) * f), at = r.x + w * Double(i)
                    canvas.clipped(to: Rect(at, r.y, w + 0.5, r.height)) { canvas.draw(image, in: Rect(at + (w - s.width) / 2, r.y + (r.height - s.height) / 2, s.width, s.height)) }
                }
            } else {
                let w = r.width / Double(max(1, waves.count))
                for (i, v) in waves.enumerated() { let h = max(1.5, Double(v) * (r.height - 8)); canvas.fill(Rect(r.x + w * (Double(i) + 0.2), r.y + (r.height - h) / 2, w * 0.6, h), radius: w * 0.3, theme.accent) }
            }
            for cut in [Rect(r.x, r.y, x(begin.time) - r.x, r.height), Rect(x(end.time), r.y, r.x + r.width - x(end.time), r.height)] where cut.width > 0 { canvas.fill(cut, isOnFilm ? Color(0, 0, 0, 0.62) : theme.windowBackground.opacity(0.7)) }
        }
        // The frame around what is kept, whose sides are the handles.
        let left = x(begin.time), width = x(end.time) - left
        canvas.fill(Rect(left - 1, r.y - 3, width + 2, 3), Handle.color)
        canvas.fill(Rect(left - 1, r.y + r.height, width + 2, 3), Handle.color)
        if position >= begin.time, position <= end.time {
            let at = x(position)
            canvas.shadow(Rect(at - 1.5, r.y - 2, 3, r.height + 4), radius: 1.5, blur: 3, Color(0, 0, 0, 0.6))
            canvas.fill(Rect(at - 1.5, r.y - 2, 3, r.height + 4), radius: 1.5, Color(1, 1, 1))
        }
        let words = tr("\(Self.exact(begin.time)) – \(Self.exact(end.time))  ·  \(Self.exact(end.time - begin.time)) kept")
        label.cache.draw(words, in: Rect(58, 73, max(0, cancel.frame.x - 66), 28), font: Font(size: 12, weight: 500), color: ink.opacity(0.85), on: canvas)
    }
    static func exact(_ time: Double) -> String { clockTime(time) + String(format: ".%d", Int((time * 10).rounded(.down)) % 10) }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Trim")) }

    private func saveIt() {
        let path = owner.file.path, from = begin.time, to = end.time, name = ((path as NSString).lastPathComponent as NSString), owner = owner
        owner.player.pause()
        FileDialog.save(tr("Save"), name: name.deletingPathExtension + " (trimmed)." + name.pathExtension, in: (path as NSString).deletingLastPathComponent, on: owner.window) { [weak self] answer in
            guard let self, let out = answer?.files.first else { return }
            if FilmWriter.isSame(out, path) {
                Alert(tr("The film can’t replace itself."), message: tr("Choose another name."), style: .warning).show(on: owner.window)
                return
            }
            saveButton.isEnabled = false
            FilmWriter().write(into: out, { Trimmer.arguments(path, from: from, to: to, into: $0) }) { [weak self] problem in
                self?.saveButton.isEnabled = true
                if let problem { Alert(tr("“\((out as NSString).lastPathComponent)” could not be saved."), message: problem, style: .warning).show(on: owner.window); return }
                owner.endTrimming()
                PlayerWindow.open([out], plays: false)
            }
        }
    }

    // MARK: For music, on its window

    private static var sheets: [(PlayerWindow, Window)] = []
    static func show(_ owner: PlayerWindow) {
        guard !sheets.contains(where: { $0.0 === owner }) else { return }
        let bar = TrimBar(owner), sheet = Window(title: tr("Trim"), size: Size(560, height), minimumSize: Size(560, height), kind: .sheet(on: owner.window))
        sheet.content.addSubview(Filling(bar))
        sheet.onClose = { sheets.removeAll { $0.1 === sheet } }
        sheets.append((owner, sheet))
    }
    static func close(_ owner: PlayerWindow) { sheets.first { $0.0 === owner }?.1.close() }
    static func bar(of owner: PlayerWindow) -> Window? { sheets.first { $0.0 === owner }?.1 }
}
final class CachedTexts { var cache = CachedText() }

/// One end of what is kept.
final class Handle: Control {
    static let color = Color(hex: 0xFFC32B)
    var time: Double { didSet { if time != oldValue { accessibilityChanged() } } }
    var isFirst = false
    var onMove: (Double, Bool) -> Void = { _, _ in }, timeAt: (Double) -> Double = { _ in 0 }, limits: () -> ClosedRange<Double> = { 0...1 }
    private let name: String
    private var grip: Double?
    init(_ name: String, _ time: Double) { (self.name, self.time) = (name, time); super.init() }
    override var cursor: CursorShape { .resizeHorizontal }
    override var ringRadius: Double { 4 }
    private func move(_ new: Double, _ isDone: Bool) { let l = limits(); onMove(min(max(new, l.lowerBound), l.upperBound), isDone) }
    private func edge(_ event: MouseEvent) -> Double { frame.x + event.location.x - (grip ?? 0) }
    override func mouseDown(_ event: MouseEvent) { grip = event.location.x - (isFirst ? frame.width : 0); onMove(time, false) }
    override func mouseDragged(_ event: MouseEvent) { if grip != nil { move(timeAt(edge(event)), false) } }
    override func mouseUp(_ event: MouseEvent) { if grip != nil { move(timeAt(edge(event)), true); grip = nil } }
    override func keyDown(_ event: KeyEvent) -> Bool {
        let by = event.modifiers == .shift ? 1 : 0.1
        guard event.modifiers.isSubset(of: .shift) else { return false }
        switch event.key {
        case .left: move(time - by, true)
        case .right: move(time + by, true)
        default: return false
        }
        return true
    }
    override func accessibilityAdjust(up: Bool) { move(time + (up ? 0.1 : -0.1), true) }
    override func accessibilitySet(_ value: Double) { if value.isFinite { move(value, true) } }
    override var accessibility: Accessibility? {
        var element = Accessibility(.slider, label: name)
        let l = limits()
        (element.number, element.description, element.actions) = (.init(time, l, step: 0.1), TrimBar.exact(time), [.adjust])
        return element
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, radius: 4, Self.color)
        canvas.fill(Rect(isFirst ? bounds.width - 4 : 0, 0, 4, bounds.height), Self.color)
        canvas.line(from: Point(bounds.width / 2, bounds.height / 2 - 7), to: Point(bounds.width / 2, bounds.height / 2 + 7), width: 2, Color(0, 0, 0, 0.55))
        drawFocusRing(canvas)
    }
}

/// Writes a part of a file into another one, without changing its quality.
enum Trimmer {
    static func arguments(_ path: String, from: Double, to: Double, into out: String) -> [String] {
        // A name could look like an option or an address.
        ["-y", "-nostdin", "-loglevel", "error", "-ss", String(format: "%.3f", from), "-i", "file:" + path, "-t", String(format: "%.3f", max(0.01, to - from)),
         "-map", "0:v?", "-map", "0:a?", "-map", "0:s?", "-c", "copy", "-map_metadata", "0", "-movflags", "+faststart", "file:" + out]
    }
}
