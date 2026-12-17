import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// Plays the queue, song after song without a gap, or with the end of one fading into the next.
final class Playback {
    static let shared = Playback()
    private(set) var queue = Queue()
    /// What is heard. While songs cross, the other one fades out of the spare.
    private(set) var player = MediaPlayer(tr("Music"))
    private lazy var spare: MediaPlayer = { let p = MediaPlayer(tr("Music")); attach(p); return p }()
    private struct Fade { let out: MediaPlayer, from: Double, length: Double; var timer: EventLoop.Timer? }
    private var fade: Fade?, watching: EventLoop.Timer?
    /// The song to fade into, opened early.
    private var upcoming: (item: Int, file: MediaFile)?
    /// The song or whether it plays has changed, or what comes next.
    let onChange = Observers()
    /// The song that is being opened, so that a slow disk can't bring back an old one.
    private var opening = 0, failures = 0, prepared: (item: Int, index: Int)?, isLoaded = false
    private let playing = NowPlaying(app: tr("Music"), id: "LarkspurMusic", desktopFile: "org.larkspur.Music")

    var song: Song? { queue.current }
    var isPlaying: Bool { player.isPlaying }
    var position: Double { isLoaded ? player.position : start }
    private var start = 0.0

    private init() {
        attach(player)
        playing.onPlay = { [unowned self] in play() }
        playing.onPause = { [unowned self] in pause() }
        playing.onStop = { [unowned self] in pause() }
        playing.onNext = { [unowned self] in next() }
        playing.onBack = { [unowned self] in back() }
        playing.onSeek = { [unowned self] in seek($0) }
        playing.onVolume = { MusicWindow.setVolume($0) }
        playing.onRaise = { MusicWindow.show() }
        playing.position = { [unowned self] in position }
        player.volume = MusicSettings.now.volume
        tune()
        queue.repeats = MusicSettings.now.repeats
    }
    /// Only the player that is heard says what happens.
    private func attach(_ p: MediaPlayer) {
        p.onChange = { [unowned self, unowned p] in
            guard p === player else { return }
            if isLoaded, p.state.hasEnded { ended() } else { changed() }
            watch()
        }
        p.onNext = { [unowned self, unowned p] _ in
            guard p === player else { return }
            if let song { Library.shared.wasPlayed(song.path) }
            queue.go(to: prepared?.index)
            prepared = nil
            changed()
            prepare()
        }
    }
    /// The equalizer, as the settings have it.
    func tune() {
        let e = MusicSettings.now.equalizer
        for p in [player] + (fade.map { [$0.out] } ?? []) { p.setEqualizer(on: e.isOn, preamp: e.preamp, bands: e.bands) }
        if spare !== player { spare.setEqualizer(on: e.isOn, preamp: e.preamp, bands: e.bands) }
    }
    private func changed() {
        let s = song
        playing.show(s.map { .init(title: $0.title, artist: $0.artistName, album: $0.album, duration: $0.duration, cover: $0.cover.isEmpty ? nil : $0.cover) },
                     isPlaying ? .playing : .paused, canGoNext: queue.next(byItself: false) != nil, canGoBack: s != nil, volume: player.volume)
        onChange.tell()
    }

    // MARK: What is asked for

    func play(_ songs: [Song], at index: Int? = nil, shuffled: Bool? = nil) {
        guard !songs.isEmpty else { return }
        countIfHeard()
        // A song that was chosen comes first, whatever the order of the others.
        let on = shuffled ?? MusicSettings.now.shuffles
        queue.start(songs, at: index, shuffled: on)
        if shuffled != nil { MusicSettings.change { $0.shuffles = on } }
        failures = 0
        open()
    }
    func play() { if song == nil { if let w = MusicWindow.current { w.playPlace() } } else if isLoaded { player.play() } else { open(at: start) } }
    func pause() { endFade(); player.pause() }
    func toggle() { isPlaying ? pause() : play() }
    func next() {
        guard let n = queue.next(byItself: false) else { return }
        go(to: n)
    }
    /// To the beginning first, as one would on a record player.
    func back() {
        if position > 3 || queue.previous == nil { seek(0) } else { go(to: queue.previous!) }
    }
    func go(to index: Int) { countIfHeard(); queue.go(to: index); failures = 0; open(play: isPlaying || !isLoaded) }
    func jump(to id: Int) { if let i = queue.items.firstIndex(where: { $0.id == id }) { countIfHeard(); queue.go(to: i); open() } }
    func seek(_ time: Double) {
        endFade()
        if isLoaded { player.seek(to: time) } else { start = max(0, min(time, song?.duration ?? 0)) }
        playing.jumped(to: time)
        onChange.tell()
    }
    func stop() { endFade(); upcoming = nil; countIfHeard(); opening += 1; queue = Queue(); (queue.repeats, isLoaded, start, prepared) = (MusicSettings.now.repeats, false, 0, nil); player.load(nil); changed() }

    private func edit(_ change: (inout Queue) -> Void) { change(&queue); prepare(); changed() }
    func playNext(_ songs: [Song]) { if queue.current == nil { play(songs, at: 0, shuffled: false) } else { edit { $0.playNext(songs) } } }
    func playLater(_ songs: [Song]) { if queue.current == nil { play(songs, at: 0, shuffled: false) } else { edit { $0.append(songs) } } }
    func remove(_ ids: Set<Int>) { edit { $0.remove(ids) } }
    func move(_ rows: [Int], before: Int) { edit { $0.move(rows, before: before) } }
    func clearComing() { edit { $0.clearComing() } }
    func setShuffle(_ on: Bool) { MusicSettings.change { $0.shuffles = on }; edit { $0.shuffle(on) } }
    func setRepeat(_ r: Queue.Repeat) { MusicSettings.change { $0.repeats = r }; edit { $0.repeats = r } }
    func setVolume(_ v: Double) { if fade == nil { player.volume = v }; changed() }
    /// Crossfading was turned on or off, or made longer or shorter.
    func crossfadeChanged() { prepared = nil; upcoming = nil; player.setNext(nil); prepare(); watch() }
    /// Names or places of songs have changed in the library.
    func libraryChanged() { queue.update { Library.shared[$0.path] ?? $0 }; changed() }

    // MARK: Doing it

    private static func open(_ song: Song, _ evens: Bool) -> MediaFile? {
        guard let file = try? MediaFile(song.path), file.hasSound else { return nil }
        if evens, let gain = song.songGain ?? song.albumGain { file.setGain(gain) }
        return file
    }
    private func open(at time: Double = 0, play: Bool = true) {
        endFade()
        upcoming = nil
        opening += 1
        (prepared, start) = (nil, time)
        let mine = opening, evens = MusicSettings.now.evensLoudness
        guard let song else { return changed() }
        changed()
        Application.shared.loop.inBackground({ Self.open(song, evens) }) { [self] file in
            guard mine == opening else { return }
            guard let file else { return failed(song) }
            failures = 0
            isLoaded = true
            player.load(file, at: time, play: play)
            changed()
            prepare()
        }
    }
    /// The file may be gone. A few are passed over, but not a whole list in silence.
    private func failed(_ song: Song) {
        failures += 1
        player.load(nil)
        isLoaded = false
        if failures < 4, let n = queue.next(byItself: true), n != queue.position { queue.go(to: n); return open() }
        failures = 0
        changed()
        Alert(tr("“\(song.title)” can’t be played."), message: access(song.path, F_OK) == 0 ? tr("The file is damaged, or of a kind that isn’t known.") : tr("Its file is gone. It may be on a disk that is not connected."), style: .warning).show(on: MusicWindow.current?.window)
    }
    /// Opens what comes next early, so that nothing is heard between them, or so that it can fade in.
    private func prepare() {
        guard isLoaded, let n = queue.next(byItself: true) else {
            if prepared != nil { prepared = nil; player.setNext(nil) }
            upcoming = nil
            return
        }
        let item = queue.items[n], mine = opening, evens = MusicSettings.now.evensLoudness
        let fades = song.map { Self.crosses(from: $0, to: item.song) } ?? false
        if let p = prepared, p.item == item.id, fades == (upcoming != nil || !player.hasNext) { prepared = (item.id, n); return }
        prepared = (item.id, n)
        player.setNext(nil)
        upcoming = nil
        Application.shared.loop.inBackground({ Self.open(item.song, evens) }) { [self] file in
            // What can't be opened is found out when its turn comes.
            guard mine == opening, prepared?.item == item.id, let file else { return }
            if fades { upcoming = (item.id, file); watch() } else { player.setNext(file) }
        }
    }

    // MARK: Crossfading

    /// How long songs cross, or nil when they follow each other.
    static var crossfade: Double? { let s = MusicSettings.now; return s.crossfades ? max(1, min(12, s.crossfadeSeconds)) : nil }
    /// As in Apple Music, the songs of an album that follow each other are not faded: they may run into each other.
    static func crosses(from a: Song, to b: Song) -> Bool {
        guard crossfade != nil else { return false }
        return !(a.albumKey == b.albumKey && !a.album.isEmpty && b.disc == a.disc && b.track == a.track + 1)
    }
    /// Looks often while a song nears its end, to begin the fade on time.
    private func watch() {
        guard upcoming != nil, fade == nil, player.isPlaying else { watching?.cancel(); watching = nil; return }
        guard watching == nil else { return }
        watching = Application.shared.loop.schedule(after: 0.1, every: 0.1) { [weak self] in self?.look() }
    }
    private func look() {
        guard let up = upcoming, fade == nil, isLoaded, player.isPlaying, let song, let length = Self.crossfade,
              let n = queue.next(byItself: true), queue.items[n].id == up.item else { watching?.cancel(); watching = nil; return }
        let duration = player.state.duration > 0 ? player.state.duration : song.duration
        // A short song does not fade for most of its length.
        let wanted = min(length, duration / 3, queue.items[n].song.duration / 3), left = duration - player.position
        guard duration > 0, left <= wanted else { return }
        watching?.cancel(); watching = nil
        guard left > 0.25 else { return }
        begin(n, up.file, length: left)
    }
    private func begin(_ n: Int, _ file: MediaFile, length: Double) {
        Library.shared.wasPlayed(song!.path)
        let out = player, incoming = spare
        incoming.volume = 0
        incoming.load(file, at: 0, play: true)
        (player, spare) = (incoming, out)
        tune()
        upcoming = nil
        prepared = nil
        queue.go(to: n)
        opening += 1
        isLoaded = true
        start = 0
        let from = Date().timeIntervalSinceReferenceDate
        fade = Fade(out: out, from: from, length: length, timer: nil)
        fade?.timer = Application.shared.loop.schedule(after: 0.03, every: 0.03) { [weak self] in self?.step() }
        step()
        changed()
        prepare()
    }
    /// Equal power: the two together are as loud as one, all the way.
    private func step() {
        guard let f = fade else { return }
        let t = min(1, max(0, (Date().timeIntervalSinceReferenceDate - f.from) / f.length)), volume = MusicSettings.now.volume
        player.volume = volume * sin(t * .pi / 2)
        f.out.volume = volume * cos(t * .pi / 2)
        if t >= 1 { endFade() }
    }
    /// The song that fades out is gone at once; the other is heard fully.
    private func endFade() {
        guard let f = fade else { return }
        f.timer?.cancel()
        fade = nil
        f.out.load(nil)
        f.out.volume = MusicSettings.now.volume
        player.volume = MusicSettings.now.volume
    }
    private func ended() {
        if let song { Library.shared.wasPlayed(song.path) }
        if let n = queue.next(byItself: true) { queue.go(to: n); open(); return }
        // The list is over, and can be heard again.
        opening += 1
        (isLoaded, start, prepared) = (false, 0, nil)
        if !queue.items.isEmpty { queue.go(to: 0) }
        player.load(nil)
        changed()
    }
    private func countIfHeard() { if isLoaded, let song, song.duration > 0, player.position > min(song.duration / 2, 240) { Library.shared.wasPlayed(song.path) } }

    // MARK: From one day to the next

    func remember() {
        let some = queue.items.map(\.song.path), at = queue.position ?? 0, from = max(0, at - 50)
        MusicSettings.change { s in
            (s.queue, s.position, s.time) = (Array(some.dropFirst(from).prefix(1000)), at - from, song == nil ? 0 : position)
        }
    }
    func restore() {
        let s = MusicSettings.now
        guard song == nil, s.queue.indices.contains(s.position) else { return }
        let now = s.queue[s.position], some = Library.shared.find(s.queue)
        guard let at = some.firstIndex(where: { $0.path == now }) else { return }
        queue.start(some, at: at)
        start = min(s.time, some[at].duration)
        changed()
    }
}
