import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// One film, or one piece of music.
final class PlayerWindow {
    private(set) static var all: [PlayerWindow] = []
    static var front: PlayerWindow? { all.first { $0.window.isMain } ?? (all.count == 1 ? all[0] : nil) }
    /// The one that keys of the keyboard and Control Center are for: which began to play last.
    private static weak var heard: PlayerWindow?
    private static let playing: NowPlaying = {
        let n = NowPlaying(app: tr("Player"), id: "LarkspurPlayer", desktopFile: "org.larkspur.Player")
        n.onPlay = { heard?.play() }; n.onPause = { heard?.player.pause() }; n.onStop = { heard?.player.pause() }
        n.onSeek = { heard?.seek($0) }; n.onVolume = { heard?.setVolume($0) }; n.onRaise = { heard?.window.activate() }
        n.position = { heard?.player.position ?? 0 }
        return n
    }()

    let window: Window, player = MediaPlayer(tr("Player")), file: MediaFile, title: String, artist: String
    private(set) var stage: Stage?
    private var pane: SoundPane?, coverPath: String?, isMuted = false
    var loops = false
    var duration: Double { file.duration }
    var isFilm: Bool { file.hasPictures }

    // MARK: Opening

    static func askToOpen() {
        FileDialog.open(tr("Open"), [.init(tr("Films and Music"), (MediaFile.films.union(MediaFile.sounds)).sorted()), .init(tr("All Files"))], in: front.map { ($0.file.path as NSString).deletingLastPathComponent }, on: front?.window) {
            if let files = $0?.files { open(files) }
        }
    }
    static func askForAddress() {
        let field = TextField(placeholder: "https://"), alert = Alert(tr("Open an address"), message: tr("The address of a film, a piece of music or a broadcast."))
        alert.extra = field
        field.onChange = { _ in alert.setReady(address(field.text) != nil) }
        alert.button(tr("Open")) { if let a = address(field.text) { open([a]) } }.button(tr("Cancel"), role: .cancel)
        let shown = alert.show(on: front?.window)
        alert.setReady(false)
        shown.focus(field)
    }
    static func address(_ text: String) -> String? {
        let words = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: words), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host?.isEmpty == false else { return nil }
        return words
    }
    static func open(_ paths: [String], token: String? = nil, plays: Bool = true) {
        for path in paths {
            if let known = all.first(where: { $0.file.path == path }) { known.window.activate(token: token); continue }
            let isRemote = address(path) != nil
            Application.shared.loop.inBackground({ () -> Result<(MediaFile, Image?, String?), MediaError> in
                do {
                    let file = try MediaFile(path, isRemote: isRemote)
                    if !isRemote { for texts in textFiles(besides: path) { _ = file.addTexts(texts, language: language(of: texts)) } }
                    let cover = file.hasPictures ? nil : file.cover.flatMap(keep)
                    return .success((file, cover.flatMap { PictureFile.image($0, fitting: 512, 512) }, cover))
                } catch { return .failure(error as? MediaError ?? MediaError(message: "\(error)")) }
            }) { result in
                switch result {
                case .success((let file, let image, let cover)):
                    let new = PlayerWindow(file, image, cover)
                    all.append(new)
                    Welcome.close()
                    new.window.activate(token: token)
                    new.begin(plays)
                case .failure(let problem):
                    if !isRemote, access(path, F_OK) != 0 { PlayerSettings.change { $0.recent.removeAll { $0 == path } } }
                    Alert(tr("“\(isRemote ? path : (path as NSString).lastPathComponent)” can’t be opened."), message: problem.message, style: .warning).show()
                }
            }
        }
    }
    /// Files with texts that have the name of the film, such as “Film.srt” and “Film.en.srt”.
    static func textFiles(besides path: String) -> [String] {
        let folder = (path as NSString).deletingLastPathComponent, name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let endings: Set = ["srt", "ass", "ssa", "vtt", "sub"]
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter {
            let bare = ($0 as NSString).deletingPathExtension
            return endings.contains(($0 as NSString).pathExtension.lowercased()) && (bare == name || bare.hasPrefix(name + "."))
        }.sorted().map { folder + "/" + $0 }
    }
    /// A cover as a file, as others may show it too.
    static func keep(_ cover: Data) -> String? {
        let folder = (ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"] ?? NSTemporaryDirectory()) + "/larkspur-player"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var h = Hasher(); cover.withUnsafeBytes { h.combine(bytes: $0) }
        let path = folder + "/\(UInt(bitPattern: h.finalize()))"
        return FileManager.default.fileExists(atPath: path) || FileManager.default.createFile(atPath: path, contents: cover) ? path : nil
    }

    private init(_ file: MediaFile, _ cover: Image?, _ coverPath: String?) {
        (self.file, self.coverPath) = (file, coverPath)
        let isRemote = Self.address(file.path) != nil, name = isRemote ? URL(string: file.path)?.lastPathComponent ?? file.path : (file.path as NSString).lastPathComponent
        let tagged = file.tags["title"] ?? ""
        title = file.hasPictures || tagged.isEmpty ? name : tagged
        artist = [file.tags["artist"] ?? file.tags["album_artist"] ?? "", file.tags["album"] ?? ""].filter { !$0.isEmpty }.joined(separator: " — ")
        if file.hasPictures {
            let bar = Theme.titleBarHeight, whole = Self.size(file, 1), size = Size(whole.width, whole.height - bar)
            window = Window(title: title, size: size, minimumSize: Size(min(320, size.width), max(0, min(180, whole.height) - bar)), isFullHeight: true)
            window.firstSize = { scale in let s = Self.size(file, scale); return Size(s.width, s.height - bar) }
            window.hasClearTitleBar = true
            let stage = Stage(self, FilmView(player), file)
            stage.name.name = title
            stage.bar.texts.isHidden = true
            self.stage = stage
            window.content.addSubview(Filling(stage))
        } else {
            window = Window(title: title, size: SoundPane.size, minimumSize: SoundPane.size)
            let pane = SoundPane(self, title: title, artist: artist, cover: cover)
            self.pane = pane
            window.content.addSubview(Filling(pane))
        }
        if !isRemote { window.document = (URL(fileURLWithPath: file.path), false) }
        for line in [stage?.bar.line, pane?.line].compactMap({ $0 }) {
            line.duration = file.duration
            line.marks = file.chapters.map(\.start)
            line.countsDown = PlayerSettings.now.countsDown
            line.onCountsDown = { on in PlayerSettings.change { $0.countsDown = on } }
            line.onSeek = { [unowned self] time, isDone in slide(to: time, isDone) }
        }
        player.volume = PlayerSettings.now.volume
        player.onChange = { [unowned self] in changed() }
        window.onClose = { [unowned self] in closed() }
    }
    /// As large as it is, unless that is more than most of the screen.
    private static func size(_ file: MediaFile, _ scale: Double, _ times: Double = 1, turned: Bool = false) -> Size {
        let pixels = Application.shared.screens.map(\.pixels).filter { $0.width > 0 }.max { $0.width < $1.width } ?? Size(1280 * scale, 800 * scale), area = Size(pixels.width / scale, pixels.height / scale)
        let (fw, fh) = turned ? (file.height, file.width) : (file.width, file.height)
        let (w, h) = (Double(fw) / scale * times, Double(fh) / scale * times), fit = min(1, area.width * 0.8 / w, (area.height - 130) * 0.94 / h)
        let grow = max(1, min(480 / (w * fit), area.height * 0.8 / (h * fit)))
        return Size((w * fit * grow).rounded(), (h * fit * grow).rounded())
    }
    func resize(_ times: Double) {
        guard isFilm else { return }
        if window.isFullscreen { window.toggleFullscreen() }
        let s = Self.size(file, window.content.pixelScale, times, turned: turn.quarters % 2 == 1)
        window.resizeContent(to: Size(s.width, s.height - Theme.titleBarHeight))
    }
    private func begin(_ plays: Bool) {
        player.load(file, at: PlayerSettings.now.place(of: file.path), play: plays)
        chooseTracks()
        let path = file.path
        PlayerSettings.change { $0.opened(path) }
        stage?.bar.texts.isHidden = !player.tracks.contains { $0.kind == .text }
        window.focus(stage ?? pane)
        changed()
    }
    private func chooseTracks() {
        let now = PlayerSettings.now, sounds = player.tracks.filter { $0.kind == .sound }, texts = player.tracks.filter { $0.kind == .text }
        if sounds.count > 1, !now.soundLanguage.isEmpty, let t = sounds.first(where: { Self.isSame($0.language, now.soundLanguage) }), t.index != player.chosen(.sound) { player.choose(.sound, t.index) }
        if now.showsTexts, let t = texts.first(where: { Self.isSame($0.language, now.textLanguage) && !$0.isForced }) ?? texts.first { player.choose(.text, t.index) }
    }
    private func closed() {
        remember()
        player.onChange = {}
        player.load(nil)
        let wasHeard = Self.heard === self
        Self.all.removeAll { $0 === self }
        if wasHeard { Self.playing.show(nil, .stopped); Self.heard = nil }
    }
    func remember() {
        let state = player.state, path = file.path
        PlayerSettings.change { $0.left(path, at: state.hasEnded ? 0 : state.position, of: state.duration) }
    }

    // MARK: Playing

    private func changed() {
        let state = player.state
        if state.hasEnded, loops { return seek(0, andPlay: true) }
        if state.isPlaying { Self.heard = self }
        window.keepsScreenOn = state.isPlaying && isFilm
        let glyph = state.isPlaying ? GlyphButton.Glyph.pause : .play, label = state.isPlaying ? tr("Pause") : tr("Play")
        for b in [stage?.bar.play, pane?.play, stage?.trim?.play].compactMap({ $0 }) { (b.glyph, b.label) = (glyph, label) }
        stage?.show()
        pane?.setNeedsDisplay()
        tell()
    }
    private func tell() {
        guard Self.heard === self else { return }
        Self.playing.show(.init(title: title, artist: file.tags["artist"] ?? "", album: file.tags["album"] ?? "", duration: file.duration, cover: coverPath),
                          player.isPlaying ? .playing : .paused, rate: player.rate, volume: PlayerSettings.now.volume)
    }
    func play() { player.play() }
    func toggle() { player.toggle() }
    func seek(_ time: Double, andPlay: Bool = false) {
        player.seek(to: duration > 0 ? min(max(0, time), duration) : 0)
        if andPlay { player.play() }
        if Self.heard === self { Self.playing.jumped(to: time) }
        stage?.setNeedsDisplay(Rect(0, 0, 1, 1)); pane?.setNeedsDisplay()
        for line in [stage?.bar.line, pane?.line].compactMap({ $0 }) { line.position = time }
    }
    func skip(_ by: Double) { if duration > 0 { seek(player.position + by); stage?.show() } }
    /// While the mouse slides there are only as many jumps as it can follow.
    private var slidesTo: Double?, slideTimer: EventLoop.Timer?
    private func slide(to time: Double, _ isDone: Bool) {
        if isDone { slideTimer?.cancel(); slideTimer = nil; slidesTo = nil; return seek(time) }
        slidesTo = time
        guard slideTimer == nil else { return }
        player.seek(to: time)
        slidesTo = nil
        slideTimer = Application.shared.loop.schedule(after: 0.09) { [weak self] in
            guard let self else { return }
            slideTimer = nil
            if let next = slidesTo { slide(to: next, false) }
        }
    }
    func step(_ forward: Bool) { if isFilm, !player.isPlaying { player.step(forward: forward); stage?.show() } else { skip(forward ? 5 : -5) } }
    func setRate(_ rate: Double) { player.rate = rate; tell() }
    func setVolume(_ volume: Double) {
        PlayerSettings.change { $0.volume = volume }
        for window in Self.all { window.volumeChanged() }
    }
    func toggleMute() { isMuted.toggle(); volumeChanged() }
    private func volumeChanged() {
        let v = PlayerSettings.now.volume
        if isMuted, v != (stage?.bar.volume.value ?? v) { isMuted = false }
        player.volume = isMuted ? 0 : v
        stage?.bar.volume.value = v; pane?.volume.value = v
        if let mute = stage?.bar.mute { mute.glyph = .symbol(isMuted || v == 0 ? .speakerMuted : v < 0.5 ? .speakerSoft : .speaker); mute.label = isMuted ? tr("Unmute") : tr("Mute") }
        tell()
    }
    func key(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .space: if !event.isRepeat { toggle() }
        case .left: step(false)
        case .right: step(true)
        case .up, .down: setVolume(min(max(PlayerSettings.now.volume + (event.key == .up ? 0.05 : -0.05), 0), 1)); stage?.show()
        case .home: seek(0)
        case .end: if duration > 0 { seek(duration) }
        case .character("j"): skip(-10)
        case .character("l"): skip(10)
        case .character("k"): toggle()
        case .character("m"): toggleMute(); stage?.show()
        case .character("f"): if isFilm { window.toggleFullscreen() }
        case .escape where stage?.trim != nil: endTrimming()
        default: return false
        }
        return true
    }
    func dropped(_ files: [String]) {
        let texts = files.filter { ["srt", "ass", "ssa", "vtt", "sub"].contains(($0 as NSString).pathExtension.lowercased()) }
        if isFilm { texts.forEach(addTexts) }
        Self.open(files.filter { !texts.contains($0) })
    }

    // MARK: Texts, sound and more

    /// "en" of "Film.en.srt".
    static func language(of path: String) -> String {
        for part in (path as NSString).lastPathComponent.split(separator: ".").dropFirst().dropLast() {
            let code = String(part.prefix { $0 != "-" && $0 != "_" }).lowercased()
            if (2...3).contains(code.count), Locale.LanguageCode(code).isISOLanguage { return code }
        }
        return ""
    }
    /// "eng" and "en" are one language.
    static func isSame(_ a: String, _ b: String) -> Bool {
        func code(_ s: String) -> String { Locale.LanguageCode(s).identifier(.alpha2) ?? s }
        return a == b || code(a) == code(b)
    }
    private func name(_ track: MediaFile.Track, _ number: Int) -> String {
        let language = track.language.isEmpty ? "" : RegionSettings.store.settings.locale.localizedString(forLanguageCode: track.language) ?? track.language
        let words = [language, track.title].filter { !$0.isEmpty }.joined(separator: " — ")
        let name = words.isEmpty ? tr("Track \(number)") : words
        return track.isForced ? tr("\(name) (Forced)") : name
    }
    func addTexts(_ path: String) {
        guard let track = player.addTexts(path, language: Self.language(of: path)) else {
            Alert(tr("“\((path as NSString).lastPathComponent)” has no subtitles that can be shown."), style: .warning).show(on: window)
            return
        }
        player.choose(.text, track.index)
        stage?.bar.texts.isHidden = false
        stage?.setNeedsLayout()
    }
    func textItems() -> [MenuItem] {
        let texts = player.tracks.filter { $0.kind == .text }, chosen = player.chosen(.text)
        var items = [MenuItem(tr("Off"), state: chosen == nil ? .on : .off) { [unowned self] in player.choose(.text, nil); PlayerSettings.change { $0.showsTexts = false } }]
        for (i, t) in texts.enumerated() {
            items.append(MenuItem(name(t, i + 1), state: chosen == t.index ? .on : .off) { [unowned self] in
                player.choose(.text, t.index)
                PlayerSettings.change { ($0.showsTexts, $0.textLanguage) = (true, t.language) }
            })
        }
        return items + [.separator, MenuItem(tr("Add from File…")) { [unowned self] in
            FileDialog.open(tr("Add Subtitles"), kinds: tr("Subtitles"), endings: ["srt", "ass", "ssa", "vtt", "sub"], several: false, on: window) { $0.forEach(self.addTexts) }
        }]
    }
    // MARK: Turning

    /// How it is turned and mirrored, until it is saved.
    private(set) var turn = Exporter.Turn()
    var isEdited: Bool { turn != Exporter.Turn() }
    func rotate(right: Bool) { change { $0.quarters = ($0.quarters + (right ? 1 : 3)) % 4 }; resize(1) }
    func flip(across: Bool) {
        // A mirror across the film, as it is seen now.
        change { t in if across == (t.quarters % 2 == 0) { t.flipsAcross.toggle() } else { t.flipsDown.toggle() } }
    }
    private func change(_ edit: (inout Exporter.Turn) -> Void) {
        guard isFilm, let film = stage?.film else { return }
        edit(&turn)
        // Two mirrors are half a turn.
        if turn.flipsAcross, turn.flipsDown { (turn.flipsAcross, turn.flipsDown) = (false, false); turn.quarters = (turn.quarters + 2) % 4 }
        (film.turns, film.flipsAcross, film.flipsDown) = (turn.quarters, turn.flipsAcross, turn.flipsDown)
        window.title = isEdited ? tr("\(title) — Edited") : title
        stage?.name.name = window.title
    }
    func saved() { turn = Exporter.Turn(); if let film = stage?.film { (film.turns, film.flipsAcross, film.flipsDown) = (0, false, false) }; window.title = title; stage?.name.name = title }
    /// Saves it as it is shown, beside the file.
    func save() { if isEdited, canTrim { Exporter.ask(self, .whole) } }
    /// The picture that is shown, as it is turned.
    func copyPicture() {
        guard isFilm, Self.address(file.path) == nil else { return }
        let path = file.path, at = player.position, turn = turn
        Application.shared.loop.inBackground({ Exporter.picture(path, at: at, turn) }) { if let png = $0 { Clipboard.shared.copy(png: png) } else { Sound.alert() } }
    }
    func share() -> Menu {
        let path = file.path
        return Menu([MenuItem(tr("Mail")) {
            guard let mail = DesktopEntry.find("org.larkspur.Mail") else { return Sound.alert() }
            Launcher.open(mail, files: [path])
        }, MenuItem(tr("Show in Home")) { FilesApp.show([path]) }])
    }

    func exportItems() -> [MenuItem] {
        guard canTrim else { return [] }
        let forms = Exporter.forms(width: file.hasPictures ? file.width : 0, height: file.hasPictures ? file.height : 0, hasSound: player.tracks.contains { $0.kind == .sound })
        return forms.map { form in MenuItem(form.title) { [unowned self] in Exporter.ask(self, form) } }
    }
    func textsMenu() -> Menu { Menu([.heading(tr("Subtitles"))] + textItems()) }
    func soundItems() -> [MenuItem] {
        let chosen = player.chosen(.sound)
        return player.tracks.filter { $0.kind == .sound }.enumerated().map { i, t in
            MenuItem(name(t, i + 1), state: chosen == t.index ? .on : .off) { [unowned self] in
                player.choose(.sound, t.index)
                PlayerSettings.change { $0.soundLanguage = t.language }
            }
        }
    }
    static let rates = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    func rateItems() -> [MenuItem] {
        Self.rates.map { rate in MenuItem(rate == 1 ? tr("Normal", context: "speed") : tr("\(rate.formatted())×"), state: player.rate == rate ? .on : .off) { [unowned self] in setRate(rate) } }
    }
    func chapterItems() -> [MenuItem] {
        let now = player.position
        return file.chapters.enumerated().map { i, c in
            MenuItem((c.title.isEmpty ? tr("Chapter \(i + 1)") : c.title) + "  " + clockTime(c.start, like: duration), state: now >= c.start && now < c.end ? .on : .off) { [unowned self] in seek(c.start) }
        }
    }
    func moreMenu() -> Menu {
        var items = [MenuItem(tr("Speed"), submenu: Menu(rateItems())), MenuItem(tr("Repeat"), state: loops ? .on : .off) { [unowned self] in loops.toggle() }]
        if soundItems().count > 1 { items.append(MenuItem(tr("Sound"), submenu: Menu(soundItems()))) }
        if isFilm { items.append(MenuItem(tr("Subtitles"), submenu: Menu(textItems()))) }
        if !file.chapters.isEmpty { items.append(MenuItem(tr("Chapters"), submenu: Menu(chapterItems()))) }
        items += [.separator, MenuItem(tr("Trim…"), isEnabled: canTrim) { [unowned self] in beginTrimming() }, MenuItem(tr("Export As"), submenu: Menu(canTrim ? exportItems() : [MenuItem(tr("Nothing to Export"), isEnabled: false) {}])), MenuItem(tr("Show Info")) { [unowned self] in InfoWindow.show(self) }]
        return Menu(items)
    }

    // MARK: Trimming

    var canTrim: Bool { duration > 0.5 && Self.address(file.path) == nil && stage?.trim == nil }
    func beginTrimming() {
        guard canTrim else { return }
        player.pause()
        if let stage { stage.trim = TrimBar(self) } else { TrimBar.show(self) }
    }
    func endTrimming() { stage?.trim = nil; stage.map { window.focus($0) }; TrimBar.close(self) }
}
