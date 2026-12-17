import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// A small window with only what plays: the cover, its names and the buttons.
final class MiniPlayer: View {
    private static var window: Window?
    static var isOpen: Bool { window != nil }
    static func toggle() {
        if let window { window.close(); return }
        let size = Size(340, 112)
        let new = Window(title: tr("MiniPlayer"), size: size, minimumSize: size)
        new.content.addSubview(Filling(MiniPlayer()))
        new.onClose = { window = nil; MusicSettings.change { $0.showsMiniPlayer = false }; MainMenu.refresh() }
        window = new
        MusicSettings.change { $0.showsMiniPlayer = true }
        new.activate()
        MainMenu.refresh()
    }

    private let cover = CoverButton(), title = Label("", font: Font(size: 13, weight: 600)), artist = Label("", font: Font(size: 12), isSecondary: true)
    private let back: GlyphButton, play: GlyphButton, next: GlyphButton, line = TimeLine()
    private var observations: [Observation] = []

    init() {
        let p = Playback.shared
        back = GlyphButton(.previous, tr("Previous"), size: 20) { p.back() }
        play = GlyphButton(.play, tr("Play"), size: 24) { p.toggle() }
        next = GlyphButton(.next, tr("Next"), size: 20) { p.next() }
        super.init()
        cover.action = { MusicWindow.show(); MusicWindow.current?.revealPlaying() }
        line.onSeek = { time, isDone in if isDone { p.seek(time) } }
        line.countsDown = true
        for v in [cover, title, artist, back, play, next, line] as [View] { addSubview(v) }
        observations = [p.onChange.add { [weak self] in self?.update() }, Covers.shared.onLoad.add { [weak self] in self?.cover.setNeedsDisplay() }]
        update()
    }
    func update() {
        let p = Playback.shared, s = p.song
        (cover.cover, cover.name) = (s?.cover ?? "", s?.albumName ?? "")
        (title.text, artist.text) = (s?.title ?? tr("Nothing is playing."), s.map { $0.artistName + ($0.album.isEmpty ? "" : " — " + $0.album) } ?? "")
        (play.glyph, play.label) = p.isPlaying ? (.pause, tr("Pause")) : (.play, tr("Play"))
        play.isEnabled = s != nil
        (back.isEnabled, next.isEnabled) = (s != nil, p.queue.next(byItself: false) != nil)
        (line.duration, line.isEnabled, line.isHidden) = (s?.duration ?? 0, s != nil, s == nil)
        if line.slidingTo == nil { line.position = p.position }
        setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        if line.slidingTo == nil { line.position = Playback.shared.position }
        return Playback.shared.isPlaying
    }
    override func layout() {
        func put(_ v: View, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { v.frame = Rect(Theme.isRightToLeft ? bounds.width - x - w : x, y.rounded(), w, h) }
        let side = bounds.height - 24
        put(cover, 12, 12, side, side)
        let x = 12 + side + 12, w = max(0, bounds.width - x - 12)
        put(title, x, 12, w, 18); put(artist, x, 30, w, 16)
        put(back, x, 50, 30, 30); put(play, x + 34, 48, 34, 34); put(next, x + 72, 50, 30, 30)
        put(line, x - 8, bounds.height - 30, w + 16, 18)
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.windowBackground) }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("MiniPlayer")) }
}
