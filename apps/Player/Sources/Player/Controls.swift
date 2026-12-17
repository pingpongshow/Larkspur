import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// The glass at the bottom of a film.
final class ControlBar: FilmGlass {
    let line = TimeLine(isOnFilm: true), volume: VolumeLine
    let mute: GlyphButton, back: GlyphButton, play: GlyphButton, forward: GlyphButton, texts: GlyphButton, more: GlyphButton, large: GlyphButton
    static let size = Size(480, 78)

    init(_ window: PlayerWindow) {
        mute = GlyphButton(.symbol(.speaker), tr("Mute"), size: 18, isOnFilm: true) { [unowned window] in window.toggleMute() }
        volume = VolumeLine(PlayerSettings.now.volume, isOnFilm: true) { [unowned window] in window.setVolume($0) }
        back = GlyphButton(.symbol(.back10), tr("Back 10 Seconds"), size: 24, isOnFilm: true) { [unowned window] in window.skip(-10) }
        play = GlyphButton(.play, tr("Play"), size: 28, isOnFilm: true) { [unowned window] in window.toggle() }
        forward = GlyphButton(.symbol(.forward10), tr("Forward 10 Seconds"), size: 24, isOnFilm: true) { [unowned window] in window.skip(10) }
        texts = GlyphButton(.symbol(.captions), tr("Subtitles"), size: 20, isOnFilm: true)
        more = GlyphButton(.symbol(.more), tr("More"), size: 20, isOnFilm: true)
        large = GlyphButton(.symbol(.enlarge), tr("Full Screen"), size: 18, isOnFilm: true) { [unowned window] in window.window.toggleFullscreen() }
        super.init()
        texts.menu = { [unowned window] in window.textsMenu() }
        more.menu = { [unowned window] in window.moreMenu() }
        for v in [mute, volume, back, play, forward, texts, more, large, line] as [View] { addSubview(v) }
    }
    override func layout() {
        let y = 10.0, h = 38.0, middle = bounds.width / 2
        func put(_ b: GlyphButton, _ x: Double) { let s = b.naturalSize(); b.frame = Rect(x, y + (h - s.height) / 2, s.width, s.height) }
        // The volume line shortens, then goes, before it would touch the buttons in the middle.
        let room = middle - 69 - 8 - 42
        put(mute, 12); volume.frame = Rect(42, y + 9, min(84, room), 20)
        volume.isHidden = room < 40
        put(play, middle - 19); put(back, middle - 69); put(forward, middle + 35)
        put(large, bounds.width - 40); put(more, bounds.width - 74); put(texts, bounds.width - 108)
        line.frame = Rect(14, 50, bounds.width - 28, 20)
    }
}

/// The name of the film on its upper edge.
final class NameBar: View {
    var name = "" { didSet { setNeedsDisplay() } }
    private var cache = CachedText()
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, from: Color(0, 0, 0, 0.55), to: Color(0, 0, 0, 0))
        cache.draw(name, in: Rect(90, 6, max(0, bounds.width - 180), 30), font: Font(size: 13, weight: 600), color: Color(1, 1, 1), alignment: .center, on: canvas)
    }
}

/// The picture at the moment under the mouse, above the line of time.
final class Glimpse: View {
    private var image: Image?, time = 0.0, cache = CachedText()
    private let shape: Double
    init(shape: Double) { self.shape = shape; super.init(); opacity = 0 }
    /// With the time below.
    var size: Size { let w = shape >= 1 ? 160 : 160 * shape; return Size(w.rounded(), (w / shape).rounded() + 20) }
    func show(_ image: Image?, _ time: Double) {
        if let image { self.image = image }
        self.time = time
        setNeedsDisplay()
    }
    override func draw(_ canvas: Canvas) {
        let picture = Rect(0, 0, bounds.width, bounds.height - 20)
        canvas.shadow(picture, radius: 6, blur: 8, Color(0, 0, 0, 0.5))
        canvas.fill(picture, radius: 6, Color(0, 0, 0))
        if let image { canvas.draw(image, in: picture, radius: 6) }
        canvas.stroke(picture.insetBy(0.5), radius: 5.5, width: 1, Color(1, 1, 1, 0.35))
        canvas.shadowed(blur: 3, Color(0, 0, 0, 0.9)) {
            cache.draw(clockTime(time), in: Rect(0, bounds.height - 18, bounds.width, 18), font: Font(size: 11, weight: 600), color: Color(1, 1, 1), alignment: .center, on: canvas)
        }
    }
}
/// Gets those pictures, one after the other, and only the one wanted last.
final class Glimpses {
    private let path: String, most: Int
    private var stills: FilmStills??, wanted: Double?, isBusy = false
    var onPicture: (Image, Double) -> Void = { _, _ in }
    init(_ path: String, most: Int) { (self.path, self.most) = (path, most) }
    func want(_ time: Double) { wanted = time; next() }
    private func next() {
        guard !isBusy, let time = wanted else { return }
        (isBusy, wanted) = (true, nil)
        let (path, most, known) = (path, most, stills)
        Application.shared.loop.inBackground({ () -> (FilmStills?, Image?) in
            let stills = known ?? FilmStills(path)
            return (stills, stills?.picture(at: time, most: most))
        }) { [weak self] stills, image in
            guard let self else { return }
            (self.stills, isBusy) = (.some(stills), false)
            if let image { onPicture(image, time) }
            next()
        }
    }
}

/// Everything in the window of a film: the mouse shows the controls, and rest hides them.
final class Stage: View {
    let film: FilmView, name = NameBar(), bar: ControlBar, glimpse: Glimpse
    var trim: TrimBar? { didSet { oldValue?.removeFromSuperview(); if let trim { addSubview(trim) }; bar.isHidden = trim != nil; show(); setNeedsLayout() } }
    private unowned let owner: PlayerWindow
    private var shown = Spring(1, response: 0.35, damping: 1), glimpsed = Spring(0, response: 0.2, damping: 1), rest: EventLoop.Timer?, pressed: Point?, glimpseAt = 0.0
    private let glimpses: Glimpses

    init(_ owner: PlayerWindow, _ film: FilmView, _ file: MediaFile) {
        (self.owner, self.film) = (owner, film)
        bar = ControlBar(owner)
        glimpse = Glimpse(shape: Double(max(1, file.width)) / Double(max(1, file.height)))
        glimpses = Glimpses(file.path, most: 320)
        super.init()
        for v in [film, name, bar, glimpse] as [View] { addSubview(v) }
        glimpses.onPicture = { [weak self] image, time in self?.glimpse.show(image, self?.wanted ?? time) }
        if file.duration > 0 {
            bar.line.onPoint = { [weak self] time, x in self?.point(time, x) }
        }
    }
    /// Copy takes the picture that is shown.
    override func canPerform(_ command: EditCommand) -> Bool { command == .copy && owner.canTrim && owner.isFilm }
    override func perform(_ command: EditCommand) { if command == .copy { owner.copyPicture() } }
    private var wanted: Double?
    private func point(_ time: Double?, _ x: Double) {
        wanted = time
        glimpsed.target = time == nil ? 0 : 1
        if let time { glimpse.show(nil, time); glimpses.want(time); glimpseAt = x; setNeedsLayout() }
        setNeedsDisplay(Rect(0, 0, 1, 1))
    }
    override func layout() {
        film.frame = bounds
        name.frame = Rect(0, 0, bounds.width, 60)
        let width = min(ControlBar.size.width, bounds.width - 20), y = bounds.height - ControlBar.size.height - (bounds.height > 500 ? 28 : 12)
        bar.frame = Rect(((bounds.width - width) / 2).rounded(), y, width, ControlBar.size.height)
        if let trim { let w = min(720, bounds.width - 20); trim.frame = Rect(((bounds.width - w) / 2).rounded(), bounds.height - TrimBar.height - 14, w, TrimBar.height) }
        let s = glimpse.size, at = bar.frame.x + bar.line.frame.x + glimpseAt
        glimpse.frame = Rect(min(max(at - s.width / 2, 8), bounds.width - s.width - 8).rounded(), y - s.height - 8, s.width, s.height)
        film.covered = shown.target > 0 ? bounds.height - (trim?.frame.y ?? y) : 0
    }
    /// Shows the controls, for a while if the film plays.
    func show() {
        if shown.target != 1 { shown.target = 1; cursorChanged(); setNeedsLayout() }
        setNeedsDisplay(Rect(0, 0, 1, 1))
        rest?.cancel()
        rest = Application.shared.loop.schedule(after: 2.6) { [weak self] in self?.hide() }
    }
    private var isOverBar = false
    func hide() {
        guard owner.player.isPlaying, trim == nil, !isOverBar, wanted == nil, !Menu.isOpen else {
            if owner.player.isPlaying { rest?.cancel(); rest = Application.shared.loop.schedule(after: 1) { [weak self] in self?.hide() } }
            return
        }
        shown.target = 0
        cursorChanged()
        setNeedsLayout()
        setNeedsDisplay(Rect(0, 0, 1, 1))
    }
    var areControlsShown: Bool { shown.target > 0 }

    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }
    override var cursor: CursorShape { areControlsShown ? .arrow : .hidden }
    override func mouseMoved(_ event: MouseEvent) {
        isOverBar = bar.frame.contains(event.location) && !bar.isHidden
        show()
    }
    override func mouseInside(_ isInside: Bool) { if !isInside { isOverBar = false; if owner.player.isPlaying { hide() } } }
    // The film can be dragged like a title bar, and fills the screen after a double click.
    override func mouseDown(_ event: MouseEvent) {
        if event.clickCount == 2 { owner.window.toggleFullscreen(); pressed = nil } else { pressed = event.location }
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let p = pressed, abs(event.location.x - p.x) + abs(event.location.y - p.y) > 3, !owner.window.isFullscreen else { return }
        pressed = nil
        owner.window.beginMove()
    }
    override func mouseUp(_ event: MouseEvent) { pressed = nil }
    override func keyDown(_ event: KeyEvent) -> Bool { owner.key(event) }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { owner.dropped(files) }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Film")) }

    override func animate(by dt: Double) -> Bool {
        // While nobody sees them, only the film is drawn, as often as it has pictures.
        let areSeen = shown.target > 0 || !shown.isSettled || trim != nil
        if areSeen {
            let time = owner.player.position
            if bar.line.slidingTo == nil { bar.line.position = time }
            trim?.position = time
        }
        var isMoving = false
        if !shown.isSettled {
            shown.advance(by: dt)
            (bar.opacity, name.opacity, owner.window.titleBarOpacity) = (shown.value, shown.value, shown.value)
            isMoving = true
        }
        if !glimpsed.isSettled { glimpsed.advance(by: dt); glimpse.opacity = glimpsed.value; isMoving = true }
        return isMoving || areSeen && owner.player.isPlaying
    }
}

/// Music without a picture: its cover and what it is.
final class SoundPane: View {
    let play: GlyphButton, back: GlyphButton, forward: GlyphButton, more: GlyphButton, line = TimeLine(), volume: VolumeLine
    private unowned let owner: PlayerWindow
    private let title: String, artist: String, cover: Image?, label: Label, second: Label
    static let size = Size(460, 158)
    init(_ owner: PlayerWindow, title: String, artist: String, cover: Image?) {
        (self.owner, self.title, self.artist, self.cover) = (owner, title, artist, cover)
        label = Label(title, font: Font(size: 15, weight: 600))
        second = Label(artist, isSecondary: true)
        play = GlyphButton(.play, tr("Play"), size: 26) { [unowned owner] in owner.toggle() }
        back = GlyphButton(.symbol(.back10), tr("Back 10 Seconds"), size: 21) { [unowned owner] in owner.skip(-10) }
        forward = GlyphButton(.symbol(.forward10), tr("Forward 10 Seconds"), size: 21) { [unowned owner] in owner.skip(10) }
        more = GlyphButton(.symbol(.more), tr("More"), size: 18)
        volume = VolumeLine(PlayerSettings.now.volume) { [unowned owner] in owner.setVolume($0) }
        super.init()
        more.menu = { [unowned owner] in owner.moreMenu() }
        for v in [label, second, play, back, forward, more, line, volume] as [View] { addSubview(v) }
    }
    override func layout() {
        let x = 146.0, w = bounds.width - x - 16
        label.frame = Rect(x, 18, w, 20); second.frame = Rect(x, 40, w, 18)
        line.frame = Rect(x - 2, 68, w + 4, 20)
        let middle = x + w / 2 - 14
        play.frame = Rect(middle - 18, 98, 36, 36); back.frame = Rect(middle - 62, 100, 31, 31); forward.frame = Rect(middle + 31, 100, 31, 31)
        volume.frame = Rect(bounds.width - 96, 106, 80, 20); more.frame = Rect(x - 6, 102, 28, 28)
    }
    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }
    override func keyDown(_ event: KeyEvent) -> Bool { owner.key(event) }
    override func dropMoved(_ drop: Drop) -> Drop.Operation { drop.hasFiles ? .copy : .none }
    override func dropped(_ files: [String], _ drop: Drop) { owner.dropped(files) }
    override var accessibility: Accessibility? { Accessibility(.group, label: title) }
    override func animate(by dt: Double) -> Bool {
        if line.slidingTo == nil { line.position = owner.player.position }
        return owner.player.isPlaying
    }
    override func draw(_ canvas: Canvas) {
        let area = Rect(16, 16, 114, 114)
        canvas.shadow(area, radius: 8, blur: 8, Color(0, 0, 0, 0.25))
        if let cover {
            let f = max(area.width / Double(cover.width), area.height / Double(cover.height)), s = Size(Double(cover.width) * f, Double(cover.height) * f)
            canvas.clipped(to: area, radius: 8) { canvas.draw(cover, in: Rect(area.x + (area.width - s.width) / 2, area.y + (area.height - s.height) / 2, s.width, s.height)) }
        } else {
            canvas.fill(area, radius: 8, from: Color(hex: 0x8A7CF0), to: Color(hex: 0x5A4AC8))
            canvas.draw(.note, in: area, size: 56, weight: 3, Color(1, 1, 1, 0.92))
        }
    }
}
