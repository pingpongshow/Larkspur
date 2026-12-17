import CMedia
import Foundation
@_spi(Shell) import LarkspurKit

/// Plays one file after the other, on threads of its own.
public final class MediaPlayer {
    private let handle: OpaquePointer, fd: Int32
    private var current: (file: MediaFile, source: OpaquePointer)?, following: (file: MediaFile, source: OpaquePointer)?

    public struct State: Equatable {
        public var position = 0.0, duration = 0.0
        /// It is to play, though it may have to wait for the file.
        public var isPlaying = false, isWaiting = false, hasEnded = false
        /// Nothing can be heard, as there is no sound service.
        public var isSilent = false
    }
    /// Something other than the time has changed.
    public var onChange: () -> Void = {}
    /// The file that was to follow is heard now.
    public var onNext: (MediaFile) -> Void = { _ in }
    /// There may be a new picture or text to show.
    var onNews: () -> Void = {}

    /// `name` is what the list of everything that makes sound says.
    public init(_ name: String) {
        handle = cm_player_create(name)
        fd = cm_player_fd(handle)
        Application.shared.loop.whenReadable(fd) { [unowned self] in
            cm_player_seen(handle)
            update()
        }
    }
    deinit {
        Application.shared.loop.stopReading(fd)
        cm_player_destroy(handle)
    }
    private var last = State()
    private func update() {
        if let following, cm_player_state(handle).source == following.source {
            (current, self.following) = (following, nil)
            onNext(following.file)
        }
        onNews()
        var now = state
        (now.position, last.position) = (0, 0)
        if now != last { last = now; onChange() }
    }

    public var file: MediaFile? { current?.file }
    public var state: State {
        let s = cm_player_state(handle)
        return State(position: s.position, duration: s.duration, isPlaying: s.is_playing, isWaiting: s.is_waiting, hasEnded: s.has_ended, isSilent: s.is_silent)
    }
    public var isPlaying: Bool { cm_player_state(handle).is_playing }
    public var position: Double { cm_player_state(handle).position }

    /// Nil stops. A file can be used only once.
    public func load(_ file: MediaFile?, at time: Double = 0, play: Bool = true) {
        let source = file?.take()
        current = file.flatMap { f in source.map { (f, $0) } }
        following = nil
        if let source { tracks = MediaFile.tracks(source) } else { tracks = [] }
        cm_player_load(handle, source, time, play)
    }
    /// What comes after this one, without any gap.
    public func setNext(_ file: MediaFile?) {
        let source = file?.take()
        following = file.flatMap { f in source.map { (f, $0) } }
        cm_player_set_next(handle, source)
    }
    public var hasNext: Bool { following != nil }
    public func play() { cm_player_play(handle, true) }
    public func pause() { cm_player_play(handle, false) }
    public func toggle() { isPlaying ? pause() : play() }
    public func seek(to time: Double) { cm_player_seek(handle, time) }
    public func step(forward: Bool) { cm_player_step(handle, forward) }
    public var rate = 1.0 { didSet { if rate != oldValue { cm_player_set_rate(handle, rate) } } }
    public var volume = 1.0 { didSet { if volume != oldValue { cm_player_set_volume(handle, volume) } } }
    /// Ten bands from 32 Hz to 16 kHz and a preamp, in decibels from −12 to 12.
    public func setEqualizer(on: Bool, preamp: Double, bands: [Double]) {
        var all = Array(bands.prefix(10)); all += Array(repeating: 0, count: 10 - all.count)
        all.withUnsafeBufferPointer { cm_player_set_equalizer(handle, on, preamp, $0.baseAddress) }
    }

    public private(set) var tracks: [MediaFile.Track] = []
    /// Texts from a file of their own, also while it plays. Returns their track.
    public func addTexts(_ path: String, language: String = "") -> MediaFile.Track? {
        guard let source = current?.source, cm_source_add_texts(source, path, language) else { return nil }
        tracks = MediaFile.tracks(source)
        return tracks.last
    }
    public func choose(_ kind: MediaFile.Track.Kind, _ index: Int?) { cm_player_choose(handle, kind == .sound ? 97 : 115, Int32(index ?? -1)) }
    public func chosen(_ kind: MediaFile.Track.Kind) -> Int? {
        let i = cm_player_chosen(handle, kind == .sound ? 97 : 115)
        return i < 0 ? nil : Int(i)
    }

    /// The picture that is due, if it is another, and in how many seconds the next one
    /// is. That is unknown while there is none: `onNews` tells when it has come.
    func takePicture() -> (FilmPicture?, next: Double?) {
        var f = cm_frame(), next = -1.0
        cm_share_frames(FilmPicture.canBeShared)
        let has = cm_player_take(handle, &f, &next)
        return (has ? FilmPicture(f) : nil, next < 0 ? nil : next)
    }
    var text: String {
        var bytes = [CChar](repeating: 0, count: 2048)
        cm_player_text(handle, &bytes, bytes.count)
        // It may have been cut within a letter.
        return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// Shows a film, with its texts.
open class FilmView: View {
    public let player: MediaPlayer
    private var picture: FilmPicture?, words = "", layout_: TextLayout?, wordsWidth = 0.0
    /// What is around a film of another shape.
    public var background: Color? = Color(0, 0, 0)
    /// Cuts off what does not fit, instead of showing the background.
    public var fillsView = false { didSet { setNeedsDisplay() } }
    /// Quarter turns to the right, and mirrors, as it is shown; the file stays as it is.
    public var turns = 0 { didSet { if turns != oldValue { setNeedsDisplay() } } }
    public var flipsAcross = false { didSet { setNeedsDisplay() } }
    public var flipsDown = false { didSet { setNeedsDisplay() } }
    /// How much of the bottom is covered, by which texts are moved up.
    public var covered = 0.0 { didSet { if covered != oldValue, !words.isEmpty { setNeedsDisplay() } } }

    public init(_ player: MediaPlayer) {
        self.player = player
        super.init()
        clipsToBounds = true
        player.onNews = { [weak self] in self?.look() }
        accessibilityLabel = tr("Film")
    }
    /// Without a picture, such as after another file was opened.
    public func clear() { picture = nil; words = ""; setNeedsDisplay() }
    public var hasPicture: Bool { picture != nil }

    /// What wakes it for the next picture. The decoder is silent once it has enough of them.
    private var alarm: EventLoop.Timer?
    deinit { alarm?.cancel() }

    private func look() {
        let (new, next) = player.takePicture()
        if let new { picture = new; setNeedsDisplay() }
        alarm?.cancel()
        // Not much later in any case, as a text may be due between two pictures.
        alarm = player.isPlaying ? Application.shared.loop.schedule(after: min(max(next ?? 0.1, 0.002), 0.1)) { [weak self] in self?.look() } : nil
        let now = player.text
        if now != words { words = now; layout_ = nil; setNeedsDisplay(); accessibilityChanged() }
    }
    /// Where the film is in the view.
    public var filmArea: Rect {
        guard let f = player.file, f.width > 0, f.height > 0, bounds.width > 0 else { return bounds }
        let (w, h) = turns % 2 == 0 ? (Double(f.width), Double(f.height)) : (Double(f.height), Double(f.width)), fit = fillsView ? max(bounds.width / w, bounds.height / h) : min(bounds.width / w, bounds.height / h)
        // Exactly the whole view, if there would be less than a pixel around it.
        let size = Size(abs(w * fit - bounds.width) < 1.01 ? bounds.width : w * fit, abs(h * fit - bounds.height) < 1.01 ? bounds.height : h * fit)
        return Rect((bounds.width - size.width) / 2, (bounds.height - size.height) / 2, size.width, size.height)
    }
    open override func draw(_ canvas: Canvas) {
        let area = filmArea
        if let background { canvas.fill(bounds, background) }
        if let picture {
            let middle = Point(area.x + area.width / 2, area.y + area.height / 2), quarter = ((turns % 4) + 4) % 4
            // Drawn in the shape of the file, then turned into the shape of the area.
            let upright = quarter % 2 == 0 ? area : Rect(middle.x - area.height / 2, middle.y - area.width / 2, area.height, area.width)
            canvas.mirrored(across: flipsAcross, down: flipsDown, around: middle) { canvas.rotated(Double(quarter * 90), around: middle) { canvas.draw(picture, in: upright) } }
        }
        guard !words.isEmpty else { return }
        let width = bounds.width * 0.86, size = min(max(bounds.height * 0.052, 13), 54)
        if layout_ == nil || wordsWidth != width {
            layout_ = TextLayout(words, font: Font(size: size, weight: 600), color: Color(1, 1, 1), alignment: .center, maxLines: 6, maxWidth: width)
            wordsWidth = width
        }
        guard let text = layout_ else { return }
        let y = min(area.y + area.height - text.height - size * 0.7, bounds.height - covered - text.height - 8)
        let at = Point((bounds.width - width) / 2, y)
        // Readable on every picture.
        canvas.shadowed(blur: size * 0.06, Color(0, 0, 0, 1)) { canvas.shadowed(y: size * 0.04, blur: size * 0.14, Color(0, 0, 0, 0.9)) { canvas.draw(text, at: at) } }
    }
}
