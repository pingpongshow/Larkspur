import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// Photos one after the other, on the whole screen.
final class Slideshow: View {
    private static var current: (window: Window, view: Slideshow)?
    static func show(_ photos: [Photo], at i: Int) {
        guard current == nil else { return }
        let view = Slideshow(photos, i), window = Window(title: tr("Slideshow"), size: Size(960, 600), isFullHeight: true)
        (window.hasClearTitleBar, window.titleBarOpacity, window.keepsScreenOn) = (true, 0, true)
        window.content.addSubview(Filling(view))
        window.onClose = { view.next?.cancel(); current = nil }
        current = (window, view)
        window.activate()
        window.toggleFullscreen()
        window.focus(view)
    }
    private let photos: [Photo]
    private var index: Int, now: Pictures.Loaded?, before: Pictures.Loaded?, fade = Spring(1, response: 1.1, damping: 1), time = 0.0, isPaused = false
    private var next: EventLoop.Timer?
    private init(_ photos: [Photo], _ i: Int) {
        (self.photos, index) = (photos, i)
        super.init()
        Application.shared.loop.schedule(after: 0.1) { [weak self] in self?.load() }
    }
    private var most: Int { Int(max(bounds.width, bounds.height) * pixelScale) }
    private func load() {
        next?.cancel()
        let i = index
        Pictures.shared.load(photos[i], most) { [weak self] l in
            guard let self, i == index, window != nil else { return }
            // Those that can't be read are left out, unless it is all of them.
            guard let l else { misses += 1; if misses < photos.count { go(way) } else { window?.requestClose() }; return }
            misses = 0
            (before, now, time) = (now, l, 0)
            fade = Spring(0, response: 1.1, damping: 1)
            fade.target = 1
            setNeedsDisplay()
            accessibilityChanged()
            wait()
            if photos.count > 1 { Pictures.shared.load(photos[(i + 1) % photos.count], most) }
        }
    }
    private func wait() {
        next?.cancel()
        guard !isPaused, photos.count > 1 else { return }
        next = Application.shared.loop.schedule(after: PhotoSettings.now.slideSeconds) { [weak self] in self?.go(1) }
    }
    private var misses = 0, way = 1
    private func go(_ by: Int) { way = by; index = (index + by + photos.count) % photos.count; load() }
    override var acceptsMouse: Bool { true }
    override var acceptsFocus: Bool { true }
    override var cursor: CursorShape { .hidden }
    override func mouseDown(_ event: MouseEvent) { go(1) }
    override func keyDown(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .escape: window?.requestClose()
        case .right, .down: go(1)
        case .left, .up: go(-1)
        case .space: isPaused.toggle(); wait(); setNeedsDisplay()
        default: return false
        }
        return true
    }
    override var accessibility: Accessibility? { var a = Accessibility(.image, label: photos[index].name); a.description = tr("Slideshow, \(index + 1) of \(photos.count)"); a.isAnnounced = true; return a }
    override func animate(by dt: Double) -> Bool {
        guard now != nil else { return false }
        if !fade.isSettled { fade.advance(by: dt) } else if before != nil { before = nil }
        if !isPaused { time += dt }
        setNeedsDisplay()
        return !isPaused || !fade.isSettled
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, Color(0, 0, 0))
        func draw(_ l: Pictures.Loaded, _ opacity: Double, _ time: Double) {
            let i = l.frames[0], f = min(bounds.width / Double(i.width), bounds.height / Double(i.height), 2 * Double(l.width) / Double(i.width) / pixelScale)
            // It comes a little closer all the time.
            let g = f * (1 + min(time, 60) * 0.006), (w, h) = (Double(i.width) * g, Double(i.height) * g)
            canvas.draw(i, in: Rect((bounds.width - w) / 2, (bounds.height - h) / 2, w, h), opacity: opacity)
        }
        let f = min(max(fade.value, 0), 1)
        if let before, f < 1 { draw(before, 1 - f, PhotoSettings.now.slideSeconds) }
        if let now { draw(now, f, time) }
    }
}
