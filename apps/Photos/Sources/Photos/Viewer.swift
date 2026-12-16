import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// One photo, as large as fits, and the others to both sides of it.
final class Viewer: View {
    private(set) var photos: [Photo] = [], index = 0
    var photo: Photo? { photos.indices.contains(index) ? photos[index] : nil }
    var onMove: () -> Void = {}, onClose: () -> Void = {}, menuOf: (Photo) -> Menu? = { _ in nil }
    private let before: Arrow, after: Arrow
    private var film: FilmPane?

    override init(frame: Rect = Rect(0, 0, 0, 0)) {
        before = Arrow(isNext: false)
        after = Arrow(isNext: true)
        super.init(frame: frame)
        clipsToBounds = true
        before.action = { [unowned self] in go(-1) }
        after.action = { [unowned self] in go(1) }
        for b in [before, after] { addSubview(b); b.opacity = 0 }
    }
    override func layout() {
        film?.frame = bounds
        let rtl = Theme.isRightToLeft, y = (bounds.height / 2 - 18).rounded()
        before.frame = Rect(rtl ? bounds.width - 48 : 12, y, 36, 36)
        after.frame = Rect(rtl ? 12 : bounds.width - 48, y, 36, 36)
        if bounds.size != lastSize { lastSize = bounds.size; place() }
    }
    private var lastSize = Size(0, 0)

    // MARK: Which one

    func show(_ all: [Photo], at i: Int) {
        let last = photo
        (photos, index) = (all, min(max(0, i), max(0, all.count - 1)))
        shift = Spring(0)
        if last?.path != photo?.path || last?.modified != photo?.modified { changed() } else { updateButtons() }
    }
    /// The library changed: the same one stays, or the one that took its place.
    func refresh(_ all: [Photo]) {
        guard let p = photo else { return }
        show(all, at: all.firstIndex { $0.path == p.path } ?? index)
    }
    func go(_ by: Int, slides: Bool = false) {
        guard photos.indices.contains(index + by) else { return }
        index += by
        if slides {
            var s = Spring(shift.value + Double(by) * direction * page, response: 0.36, damping: 1)
            s.target = 0
            shift = s
        }
        changed()
        onMove()
    }
    private var direction: Double { Theme.isRightToLeft ? -1 : 1 }
    private var page: Double { bounds.width + 24 }
    private func changed() {
        (zoom, offset, sharp, frameIndex, frameTime) = (Spring(1), Point(0, 0), nil, 0, 0)
        raster = nil
        film?.close(); film = nil
        place()
        updateButtons()
        if let p = photo, p.isFilm {
            let pane = FilmPane(p)
            film = pane
            addSubview(pane)
            arrangeSubviews([pane, before, after])
        }
        accessibilityChanged()
        cursorChanged()
    }
    private func updateButtons() { before.isEnabled = index > 0; after.isEnabled = index + 1 < photos.count }
    func stop() { film?.close(); film = nil; photos = []; raster = nil; sharp = nil }
    func togglePlaying() { film?.toggle() }

    // MARK: Its pixels

    private var most: Int { Int(max(bounds.width, bounds.height) * pixelScale) }
    private func place() {
        guard bounds.width > 0, let p = photo else { return setNeedsDisplay() }
        let path = p.path
        Pictures.shared.load(p, most) { [weak self] _ in
            guard let self, photo?.path == path else { return }
            setNeedsDisplay()
            // Those that probably come next.
            for i in [index + 1, index - 1] where photos.indices.contains(i) { Pictures.shared.load(photos[i], most) { [weak self] _ in self?.setNeedsDisplay() } }
        }
        setNeedsDisplay()
    }
    /// The whole picture as it is in the file, once it is enlarged.
    private var raster: Raster?, isLoading = false, sharp: (image: Image, part: Rect)?, settling: EventLoop.Timer?, frameIndex = 0, frameTime = 0.0
    private func size(_ p: Photo) -> Size? {
        if case .some(.some(let l)) = Pictures.shared.loaded(p, most) { return Size(Double(l.width), Double(l.height)) }
        return Thumbs.shared.image(p, 512).map { Size(Double($0.width), Double($0.height)) }
    }
    /// Points for one pixel when all of it is seen. Small ones are not blown up without end.
    private func fit(_ p: Photo, _ s: Size) -> Double {
        let all = min(bounds.width / s.width, bounds.height / s.height)
        if case .some(.some) = Pictures.shared.loaded(p, most), !p.isFilm { return min(all, 2 / pixelScale) }
        return all
    }
    private func area(_ p: Photo, isCurrent: Bool) -> Rect? {
        guard let s = size(p), s.width > 0, s.height > 0, bounds.width > 0 else { return nil }
        let f = fit(p, s) * (isCurrent ? zoom.value : 1), (w, h) = (s.width * f, s.height * f), o = isCurrent ? offset : Point(0, 0)
        return Rect((bounds.width - w) / 2 + o.x, (bounds.height - h) / 2 + o.y, w, h)
    }

    // MARK: Zooming and moving

    /// Compared with how it fits.
    private var zoom = Spring(1), offset = Point(0, 0), anchor = Point(0, 0), shift = Spring(0)
    private var largest: Double {
        guard let p = photo, let s = size(p) else { return 1 }
        return max(4, 4 / (fit(p, s) * pixelScale))
    }
    var isZoomed: Bool { zoom.target > 1.001 }
    var canZoom: Bool { photo.map { !$0.isFilm } ?? false }
    private func clamp() {
        guard let p = photo, let s = size(p) else { return }
        let f = fit(p, s) * zoom.value, (x, y) = (max(0, (s.width * f - bounds.width) / 2), max(0, (s.height * f - bounds.height) / 2))
        offset = Point(min(max(offset.x, -x), x), min(max(offset.y, -y), y))
    }
    private func scale(to new: Double, around p: Point) {
        let old = zoom.value, middle = Point(bounds.width / 2, bounds.height / 2)
        // What is under the point stays there.
        offset = Point((offset.x + middle.x - p.x) * new / old + p.x - middle.x, (offset.y + middle.y - p.y) * new / old + p.y - middle.y)
        let target = zoom.target, v = zoom
        zoom = Spring(new, response: 0.3, damping: 1)
        zoom.target = v.value == target ? new : target
        clamp()
        sharpen()
        setNeedsDisplay()
    }
    func zoom(to new: Double, around p: Point? = nil) {
        guard canZoom else { return }
        anchor = p ?? Point(bounds.width / 2, bounds.height / 2)
        zoom.target = min(max(new, 1), largest)
        setNeedsDisplay()
    }
    func zoom(in isIn: Bool) { zoom(to: zoom.target * (isIn ? 1.5 : 1 / 1.5)) }
    /// One pixel of the photo on one of the screen.
    func actualSize() { if let p = photo, let s = size(p) { zoom(to: 1 / (fit(p, s) * pixelScale)) } }
    private var start = 1.0
    override func magnify(_ event: MagnifyEvent) -> Bool {
        guard canZoom else { return false }
        switch event.phase {
        case .began: start = zoom.value
        case .changed:
            let new = min(max(start * event.scale, 0.6), largest * 1.2), old = zoom.value
            zoom = Spring(old); zoom.target = old
            scale(to: new, around: event.location)
        case .ended, .cancelled:
            if zoom.value < 0.8 { onClose(); return true }
            anchor = event.location
            zoom.target = min(max(zoom.value, 1), largest)
            setNeedsDisplay()
        }
        return true
    }
    private var swipe: Double?, speed = 0.0, last = 0.0
    override func scroll(_ event: ScrollEvent) -> Bool {
        if event.modifiers.contains(.command) || event.modifiers.contains(.control) {
            guard canZoom, event.delta.y != 0 else { return canZoom }
            let new = min(max(zoom.value * pow(event.phase == .wheel ? 1.15 : 1.006, -event.delta.y), 1), largest)
            zoom = Spring(zoom.value); zoom.target = zoom.value
            scale(to: new, around: event.location)
            return true
        }
        if isZoomed {
            let f = event.phase == .wheel ? 40.0 : 1
            offset = Point(offset.x - event.delta.x * f, offset.y - event.delta.y * f)
            clamp(); sharpen(); setNeedsDisplay()
            return true
        }
        switch event.phase {
        case .wheel:
            let now = EventLoop.now
            let d = event.delta.x != 0 ? event.delta.x : event.delta.y
            if d != 0, now - last > 0.16 { last = now; go(d > 0 ? 1 : -1) }
        case .began: swipe = 0; speed = 0; last = event.time
        case .changed:
            guard let s = swipe else { return true }
            let x = s - event.delta.x, isEnd = !photos.indices.contains(index + (x * direction > 0 ? -1 : 1))
            swipe = x
            let dt = max(event.time - last, 0.001)
            speed = speed * 0.6 + (-event.delta.x / dt) * 0.4
            last = event.time
            let shown = isEnd ? x / 3 : x
            shift = Spring(shown); shift.target = shown
            setNeedsDisplay()
        case .ended, .rested:
            guard let x = swipe, event.phase == .ended else { return true }
            swipe = nil
            let by = (x * direction > 0 ? -1 : 1), isFar = abs(x) > page * 0.35 || (abs(speed) > 350 && speed * x > 0)
            if abs(x) > 8, isFar, photos.indices.contains(index + by) { go(by, slides: true) }
            else { shift = Spring(shift.value, response: 0.36, damping: 1); shift.target = 0; setNeedsDisplay() }
        }
        return true
    }
    /// Draws the part in view from all of its pixels, when those that are there are too few.
    private func sharpen() {
        settling?.cancel()
        settling = Application.shared.loop.schedule(after: 0.1) { [weak self] in self?.sharpenNow() }
    }
    private func sharpenNow() {
        guard let p = photo, !p.isFilm, let a = area(p, isCurrent: true), case .some(.some(let l)) = Pictures.shared.loaded(p, most), l.frames.count == 1, l.frames[0].width < l.width,
              a.width * pixelScale > Double(l.frames[0].width) * 1.05 else { sharp = nil; return }
        guard let raster else {
            guard !isLoading else { return }
            isLoading = true
            let path = p.path
            return Application.shared.loop.inBackground({ try? PictureFile.read(path).get().frames.first }) { [weak self] found in
                guard let self else { return }
                isLoading = false
                guard photo?.path == path else { return }
                raster = found
                if found != nil { sharpen() }
            }
        }
        let f = Double(raster.width) / a.width, seen = bounds.intersection(a)
        let x = max(0, Int(((seen.x - a.x) * f).rounded(.down)) - 2), y = max(0, Int(((seen.y - a.y) * f).rounded(.down)) - 2), w = min(raster.width - x, Int(seen.width * f) + 6), h = min(raster.height - y, Int(seen.height * f) + 6)
        guard w > 0, h > 0 else { return }
        let path = p.path, isHalf = f / pixelScale >= 2
        Application.shared.loop.inBackground({ isHalf ? raster.cropped(x: x, y: y, width: w, height: h)?.halved.image : raster.image(x: x, y: y, width: w, height: h) }) { [weak self] image in
            guard let self, photo?.path == path, let image else { return }
            let (rw, rh) = (Double(raster.width), Double(raster.height))
            sharp = (image, Rect(Double(x) / rw, Double(y) / rh, Double(w) / rw, Double(h) / rh))
            setNeedsDisplay()
        }
    }

    // MARK: Mouse and keys

    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var takesFocusOnClick: Bool { true }
    override var cursor: CursorShape { isZoomed ? .openHand : .arrow }
    private var grip: Point?
    override func mouseDown(_ event: MouseEvent) {
        if event.clickCount == 2 { isZoomed ? zoom(to: 1) : zoomToPixels(event.location); cursorChanged(); grip = nil; return }
        grip = event.location
    }
    private func zoomToPixels(_ p: Point) {
        guard let photo, let s = size(photo) else { return }
        zoom(to: max(2, 1 / (fit(photo, s) * pixelScale)), around: p)
    }
    override func mouseDragged(_ event: MouseEvent) {
        guard let g = grip, isZoomed else { return }
        offset = Point(offset.x + event.location.x - g.x, offset.y + event.location.y - g.y)
        grip = event.location
        clamp(); sharpen(); setNeedsDisplay()
    }
    override func mouseUp(_ event: MouseEvent) { grip = nil }
    private var shown = Spring(0)
    override func mouseInside(_ isInside: Bool) { shown.target = isInside ? 1 : 0; setNeedsDisplay() }
    override func menu(for event: MouseEvent) -> Menu? { photo.flatMap(menuOf) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .left: go(-Int(direction))
        case .right: go(Int(direction))
        case .up, .pageUp: go(-1)
        case .down, .pageDown: go(1)
        case .home: go(-index)
        case .end: go(photos.count - 1 - index)
        case .space: if photo?.isFilm == true { togglePlaying() } else { onClose() }
        case .escape: isZoomed ? zoom(to: 1) : onClose()
        default: return false
        }
        return true
    }
    override var accessibility: Accessibility? {
        var a = Accessibility(.image, label: photo?.name ?? tr("Photo"))
        a.description = photo.map { tr("\($0.day), \(index + 1) of \(photos.count)") } ?? ""
        return a
    }

    override func animate(by dt: Double) -> Bool {
        var moves = false
        if !zoom.isSettled {
            let target = zoom.target, old = zoom.value
            zoom.advance(by: dt)
            let new = zoom.isSettled ? target : zoom.value, kept = zoom, middle = Point(bounds.width / 2, bounds.height / 2)
            offset = Point((offset.x + middle.x - anchor.x) * new / old + anchor.x - middle.x, (offset.y + middle.y - anchor.y) * new / old + anchor.y - middle.y)
            if zoom.isSettled { zoom = Spring(target); cursorChanged() } else { zoom = kept }
            clamp(); sharpen(); setNeedsDisplay()
            moves = true
        }
        if swipe == nil, !shift.isSettled { shift.advance(by: dt); if abs(shift.value) < 0.3, abs(shift.velocity) < 5 { shift = Spring(0) }; setNeedsDisplay(); moves = true }
        if !shown.isSettled { shown.advance(by: dt); (before.opacity, after.opacity) = (min(1, shown.value), min(1, shown.value)); moves = true }
        if let p = photo, case .some(.some(let l)) = Pictures.shared.loaded(p, most), l.frames.count > 1 {
            frameTime += dt
            let time = Double(l.milliseconds.indices.contains(frameIndex) ? l.milliseconds[frameIndex] : 100) / 1000
            if frameTime >= (time < 0.02 ? 0.1 : time) { frameTime = 0; frameIndex = (frameIndex + 1) % l.frames.count; setNeedsDisplay() }
            moves = true
        }
        return moves
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        guard !photos.isEmpty else { return }
        func draw(_ i: Int, at x: Double) {
            guard photos.indices.contains(i), abs(x) < page, let a = area(photos[i], isCurrent: i == index) else { return }
            let p = photos[i], r = a.offsetBy(x, 0)
            if case .some(.some(let l)) = Pictures.shared.loaded(p, most) { canvas.draw(l.frames[i == index ? min(frameIndex, l.frames.count - 1) : 0], in: r) }
            else if let image = Thumbs.shared.image(p, 512) { canvas.draw(image, in: r) }
            if i == index, let sharp { canvas.clipped(to: r) { canvas.draw(sharp.image, in: Rect(r.x + sharp.part.x * r.width, r.y + sharp.part.y * r.height, sharp.part.width * r.width, sharp.part.height * r.height)) } }
        }
        draw(index, at: shift.value)
        if shift.value != 0 { draw(index - 1, at: shift.value - page * direction); draw(index + 1, at: shift.value + page * direction) }
        if let p = photo, case .some(.none) = Pictures.shared.loaded(p, most) {
            canvas.draw(TextLayout(tr("This file can’t be shown."), font: Font(size: 15), color: theme.secondaryText, alignment: .center, maxWidth: bounds.width), at: Point(0, bounds.height / 2 - 10))
        }
    }
}

/// Leads to the next photo. It can be seen on light and dark ones.
private final class Arrow: PressControl {
    let isNext: Bool
    var action: () -> Void = {}
    private var isPointedAt = false
    init(isNext: Bool) { self.isNext = isNext; super.init() }
    override func press() { action() }
    override func mouseInside(_ isInside: Bool) { isPointedAt = isInside; setNeedsDisplay() }
    override var ringRadius: Double { bounds.height / 2 }
    override func draw(_ canvas: Canvas) {
        guard isEnabled else { return }
        canvas.fill(bounds, radius: bounds.height / 2, Color(0.1, 0.1, 0.12, isPointedAt ? 0.62 : 0.4))
        canvas.draw(isNext != Theme.isRightToLeft ? .chevronRight : .chevronLeft, in: bounds, size: 21, weight: 1.9, Color(1, 1, 1))
        drawFocusRing(canvas)
    }
    override var accessibility: Accessibility? { var a = Accessibility(.button, label: isNext ? tr("Next Photo") : tr("Previous Photo")); (a.isEnabled, a.actions) = (isEnabled, [.press]); return a }
}

/// A film among the photos, with its controls on glass.
final class FilmPane: View {
    private let player = MediaPlayer(tr("Photos")), film: FilmView, glass = FilmGlass(), play: GlyphButton, line = TimeLine(isOnFilm: true), volume: VolumeLine
    private static var loudness = 1.0
    init(_ photo: Photo) {
        film = FilmView(player)
        film.background = nil
        play = GlyphButton(.play, tr("Play"), size: 24, isOnFilm: true)
        let player = player
        volume = VolumeLine(Self.loudness, isOnFilm: true) { Self.loudness = $0; player.volume = $0 }
        super.init()
        player.volume = Self.loudness
        glass.cornerRadius = 16
        addSubview(film); addSubview(glass)
        for v in [play, line, volume] as [View] { glass.addSubview(v) }
        play.action = { [unowned self] in toggle() }
        line.duration = photo.duration
        line.onSeek = { [unowned self] time, _ in player.seek(to: time) }
        player.onChange = { [unowned self] in
            let isPlaying = player.isPlaying
            (play.glyph, play.label) = (isPlaying ? .pause : .play, isPlaying ? tr("Pause") : tr("Play"))
            window?.keepsScreenOn = isPlaying
            setNeedsDisplay(Rect(0, 0, 1, 1))
        }
        let path = photo.path
        Application.shared.loop.inBackground({ try? MediaFile(path) }) { [weak self] file in
            guard let self, let file else { return }
            player.load(file, play: false)
        }
    }
    deinit { player.onChange = {}; player.load(nil) }
    func close() { window?.keepsScreenOn = false; player.onChange = {}; player.load(nil); removeFromSuperview() }
    func toggle() { if player.state.hasEnded { player.seek(to: 0); player.play() } else { player.toggle() } }
    override func layout() {
        film.frame = bounds
        let w = min(520, bounds.width - 24)
        glass.frame = Rect(((bounds.width - w) / 2).rounded(), bounds.height - 62, w, 46)
        play.frame = Rect(10, 6, 34, 34)
        volume.frame = Rect(w - 96, 13, 80, 20)
        line.frame = Rect(52, 13, w - 160, 20)
    }
    override func animate(by dt: Double) -> Bool { 
        if line.slidingTo == nil { line.position = player.position }
        // Glass shows what is around it, so it is drawn in one piece with that.
        if player.isPlaying { setNeedsDisplay() }
        return player.isPlaying
    }
}
