import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

extension Symbol {
    static let record = Symbol(path: "M17 10 A7 7 0 1 1 3 10 A7 7 0 1 1 17 10 M12 10 A2 2 0 1 1 8 10 A2 2 0 1 1 12 10 M10 10 H10.1")
    static let heart = Symbol(path: "M10 16.4 C4.6 12.4 3 10.2 3 7.7 C3 5.5 4.6 4 6.5 4 C8 4 9.3 4.9 10 6.3 C10.7 4.9 12 4 13.5 4 C15.4 4 17 5.5 17 7.7 C17 10.2 15.4 12.4 10 16.4 Z")
    static let singer = Symbol(path: "M13.9 3.8 A3.1 3.1 0 1 1 9.6 8.2 A3.1 3.1 0 1 1 13.9 3.8 M9.4 8 L3.4 14.6 L5.2 16.4 L11.8 10.4")
    static let guitar = Symbol(path: "M8.6 11.4 C7.2 10 4.6 10.4 3.8 12.2 C3.2 13.6 4.2 14.4 3.6 15.4 C4.6 16.6 6.4 17 8 16.2 C9.8 15.4 10 12.8 8.6 11.4 Z M8.1 11.9 L15.2 4.8 M14.2 3.8 L16.2 5.8 M6.2 13.8 L6.9 14.5")
    static let smartList = Symbol(path: "M3.5 5.5 H11 M3.5 10 H8.5 M3.5 14.5 H8.5 M14.5 8.5 A2.5 2.5 0 1 1 14.49 8.5 M14.5 6 V4.6 M14.5 12.4 V11 M17 8.5 H18.4 M10.6 8.5 H12 M14.5 13.5 V16.5 M13 15 H16")
    static let quote = Symbol(path: "M4 4.5 H16 A1.5 1.5 0 0 1 17.5 6 V12.5 A1.5 1.5 0 0 1 16 14 H9 L5.5 16.8 V14 H4 A1.5 1.5 0 0 1 2.5 12.5 V6 A1.5 1.5 0 0 1 4 4.5 Z M6.5 8 H13.5 M6.5 10.8 H11.5")
    static let queue = Symbol(path: "M3.5 5.5 H16.5 M3.5 10 H16.5 M3.5 14.5 H9.5 M12.5 12.4 V16.8 L16.4 14.6 Z")
}

extension Canvas {
    /// A cover that fills its place, or a coloured one where there is none.
    func cover(_ path: String, name: String, in area: Rect, radius: Double, scale: Double, shadow: Bool = false) {
        if shadow { self.shadow(area, radius: radius, blur: 8, Color(0, 0, 0, 0.22)) }
        if let image = Covers.shared.image(path, Int(max(area.width, area.height) * scale)) {
            let f = max(area.width / Double(image.width), area.height / Double(image.height)), w = Double(image.width) * f, h = Double(image.height) * f
            clipped(to: area, radius: radius) { self.draw(image, in: Rect(area.x + (area.width - w) / 2, area.y + (area.height - h) / 2, w, h)) }
        } else {
            let colors: [(UInt32, UInt32)] = [(0x8A7CF0, 0x5A4AC8), (0xF08AB4, 0xC2447E), (0x6FB8F2, 0x2F74C8), (0x7CCF9A, 0x2F9466), (0xF5B26B, 0xD9752F), (0x8FA3B8, 0x566B82)]
            let c = colors[Int(name.utf8.reduce(UInt32(7)) { $0 &* 31 &+ UInt32($1) } % UInt32(colors.count))]
            fill(area, radius: radius, from: Color(hex: c.0), to: Color(hex: c.1))
            draw(.note, in: area, size: area.width * 0.5, weight: max(1.2, area.width / 40), Color(1, 1, 1, 0.9))
        }
        stroke(area.insetBy(0.5), radius: max(0, radius - 0.5), width: 1, Color(0.5, 0.5, 0.5, 0.18))
    }
}

/// An album in the grid.
final class AlbumTile: GridTile {
    private var album: Album
    private let find: (Int) -> Album?, texts = [Box(), Box()]
    private final class Box { var cache = CachedText() }
    init(_ album: Album, _ find: @escaping (Int) -> Album?) { (self.album, self.find) = (album, find); super.init() }
    override func refresh() { if let new = find(index) { album = new }; setNeedsDisplay() }
    override var label: String { album.title }
    override var note: String { album.artist }
    static func height(_ width: Double) -> Double { width + 42 }
    override func draw(_ canvas: Canvas) {
        let w = bounds.width.rounded(.down), area = Rect(0, 0, w, w)
        canvas.cover(album.cover, name: album.title, in: area, radius: 8, scale: pixelScale, shadow: true)
        if hasRing { canvas.stroke(area.insetBy(-2), radius: 10, width: 3, theme.accent) }
        texts[0].cache.draw(album.title, in: Rect(0, w + 5, w, 18), font: Font(size: 12.5, weight: 600), color: theme.text, on: canvas)
        texts[1].cache.draw(album.artist, in: Rect(0, w + 22, w, 17), font: Font(size: 12), color: theme.secondaryText, on: canvas)
    }
}

/// The songs of a place, as a table.
final class SongList: View {
    enum Kind { case songs, album, list }
    private(set) var songs: [Song] = []
    let kind: Kind, table: TableView
    private unowned let owner: MusicWindow
    /// The list whose order can be changed.
    var playlist: String?
    private var marksDiscs = false

    init(_ kind: Kind, _ owner: MusicWindow) {
        (self.kind, self.owner) = (kind, owner)
        var one: (Int) -> Song? = { _ in nil }
        func isNow(_ row: Int) -> Bool { Playback.shared.song.map { $0.path == one(row)?.path } ?? false }
        var number: (Song) -> String = { $0.track > 0 ? "\($0.track)" : "" }
        let playing: (Int) -> Symbol? = { isNow($0) ? (Playback.shared.isPlaying ? .speaker : .speakerEmpty) : nil }
        let title = TableColumn(tr("Title"), width: 240, minimumWidth: 120, isFlexible: true, canSort: true, symbol: kind == .album ? nil : playing) { one($0)?.title ?? "" }
        let time = TableColumn(tr("Time"), width: 64, minimumWidth: 50, alignment: .trailing, canSort: true) { one($0).map { clockTime($0.duration) } ?? "" }
        let heart = TableColumn("", width: 30, minimumWidth: 30, symbol: { one($0).map { Library.shared.note($0.path).isLoved } ?? false ? .heart : nil }) { _ in "" }
        let artist = TableColumn(tr("Artist"), width: 170, minimumWidth: 70, canSort: true) { one($0)?.artistName ?? "" }
        switch kind {
        case .album:
            let n = TableColumn("", width: 66, minimumWidth: 60, alignment: .trailing, symbol: playing) { row in isNow(row) ? "" : one(row).map { number($0) } ?? "" }
            title.isMain = true
            // Only who isn't on the cover is worth a word.
            let other = TableColumn(tr("Artist"), width: 170, minimumWidth: 70) { one($0).map { $0.artistName == $0.owner ? "" : $0.artistName } ?? "" }
            table = TableView([n, title, other, heart, time], style: .inset, rowHeight: 32, showsHeader: false)
        case .songs:
            table = TableView([title, time, artist, TableColumn(tr("Album"), width: 180, minimumWidth: 70, canSort: true) { one($0)?.album ?? "" },
                               TableColumn(tr("Genre"), width: 100, minimumWidth: 60, canSort: true) { one($0)?.genre ?? "" }, heart,
                               TableColumn(tr("Plays"), width: 60, minimumWidth: 46, alignment: .trailing, canSort: true) { one($0).map { Library.shared.note($0.path).plays }.map { $0 > 0 ? "\($0)" : "" } ?? "" }], rowHeight: 28)
        case .list:
            title.picture = { row, pixels in one(row).flatMap { Covers.shared.image($0.cover, pixels) } }
            title.pictureSize = 32
            table = TableView([title, artist, TableColumn(tr("Album"), width: 180, minimumWidth: 70) { one($0)?.album ?? "" }, heart, time], style: .inset, rowHeight: 44, showsHeader: false)
        }
        super.init()
        one = { [unowned self] in songs.indices.contains($0) ? songs[$0] : nil }
        number = { [unowned self] s in s.track == 0 ? "" : marksDiscs ? "\(max(1, s.disc))-\(s.track)" : "\(s.track)" }
        table.allowsMultipleSelection = true
        table.accessibilityLabel = tr("Songs")
        table.onOpen = { [unowned self] row in Playback.shared.play(songs, at: row) }
        table.onSelect = { _ in MainMenu.refresh() }
        table.files = { [unowned self] in some($0).map(\.path) }
        table.rowMenu = { [unowned self] rows in rows.isEmpty ? nil : owner.menu(some(rows), in: self) }
        addSubview(table)
    }
    private func some(_ rows: IndexSet) -> [Song] { rows.filter(songs.indices.contains).map { songs[$0] } }
    var selected: [Song] { some(table.selectedRows) }
    override func layout() { table.frame = bounds }

    func show(_ new: [Song], empty: String) {
        // The same song can be in a playlist twice, so places count there.
        let keeps = kind == .list ? [] : Set(selected.map(\.path)), rows = table.selectedRows, isSame = new.map(\.path) == songs.map(\.path)
        songs = new
        marksDiscs = (new.map(\.disc).max() ?? 0) > 1
        table.emptyMessage = empty
        table.refresh(count: new.count, selected: isSame ? rows : IndexSet(new.indices.filter { keeps.contains(new[$0].path) }))
        table.reload()
    }
    func reveal(_ path: String) {
        guard let row = songs.firstIndex(where: { $0.path == path }) else { return }
        table.refresh(count: songs.count, selected: [row])
        Application.shared.loop.schedule(after: 0.05) { [weak self] in self?.table.scrollToRow(row) }
        table.focus()
    }
}

/// Cover, names and buttons above the songs of an album or a playlist.
final class Headed: View {
    let list: SongList
    private let title = Label("", font: Font(size: 24, weight: 700), maxLines: 2), artist: LinkText, note = Label("", font: Font(size: 12), isSecondary: true)
    private let play: Button, shuffle: Button, more: GlyphButton
    private var cover = "", name = "", symbol: Symbol?

    init(_ kind: SongList.Kind, _ owner: MusicWindow) {
        list = SongList(kind, owner)
        let list = list
        play = Button(tr("Play"), symbol: .play, style: .prominent) { Playback.shared.play(list.songs, at: 0, shuffled: false) }
        shuffle = Button(tr("Shuffle"), symbol: .shuffle) { Playback.shared.play(list.songs, shuffled: true) }
        more = GlyphButton(.symbol(.more), tr("More"), size: 18)
        artist = LinkText()
        super.init()
        more.menu = { [unowned owner] in owner.headMenu(list) }
        for v in [title, artist, note, play, shuffle, more, list] as [View] { addSubview(v) }
    }
    func show(_ title: String, artist: String = "", note: String, cover: String = "", symbol: Symbol? = nil, songs: [Song], empty: String, onArtist: @escaping () -> Void = {}) {
        (self.title.text, self.artist.text, self.note.text, self.cover, name, self.symbol) = (title, artist, note, cover, title, symbol)
        self.artist.action = onArtist
        self.artist.isHidden = artist.isEmpty
        (play.isEnabled, shuffle.isEnabled) = (!songs.isEmpty, songs.count > 1)
        list.show(songs, empty: empty)
        setNeedsLayout(); setNeedsDisplay()
    }
    private var side: Double { bounds.height < 420 ? 110 : 170 }
    override func layout() {
        let x = 24 + side + 22, w = max(60, bounds.width - x - 24), h = title.naturalSize(forWidth: w).height
        let rows = h + (artist.isHidden ? 0 : 24) + 22 + 44, top = 20 + max(0, (side - rows) / 2)
        func put(_ v: View, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { v.frame = Rect(Theme.isRightToLeft ? bounds.width - x - w : x, y.rounded(), w, h) }
        put(title, x, top, w, h)
        put(artist, x, top + h + 2, min(w, artist.naturalSize().width), 20)
        let y = top + h + (artist.isHidden ? 2 : 24)
        put(note, x, y, w, 18)
        let a = play.naturalSize().width + 8, b = shuffle.naturalSize().width + 8
        put(play, x, y + 30, a, 28); put(shuffle, x + a + 10, y + 30, b, 28); put(more, x + a + b + 20, y + 30, 28, 28)
        list.frame = Rect(0, side + 36, bounds.width, max(0, bounds.height - side - 36))
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.fieldBackground)
        let area = Rect(Theme.isRightToLeft ? bounds.width - 24 - side : 24, 20, side, side)
        if let symbol, cover.isEmpty {
            canvas.shadow(area, radius: 10, blur: 8, Color(0, 0, 0, 0.2))
            canvas.fill(area, radius: 10, from: Color(hex: 0xF27AA0), to: Color(hex: 0xB0438F))
            canvas.draw(symbol, in: area, size: side * 0.46, weight: 1.6, Color(1, 1, 1, 0.94))
        } else { canvas.cover(cover, name: name, in: area, radius: 10, scale: pixelScale, shadow: true) }
    }
}

/// Words that lead somewhere.
final class LinkText: PressControl {
    var text = "" { didSet { if text != oldValue { setNeedsDisplay(); accessibilityChanged() } } }
    var action: () -> Void = {}
    private var cache = CachedText()
    private static let font = Font(size: 15, weight: 500)
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(text, font: Self.font, color: theme.text).width.rounded(.up) + 1, 20) }
    override func press() { action() }
    override var accessibility: Accessibility? { var e = Accessibility(.button, label: text); e.actions = [.press]; return e }
    override func draw(_ canvas: Canvas) { cache.draw(text, in: bounds, font: Self.font, color: theme.accent, on: canvas); drawFocusRing(canvas) }
}

/// What plays, at the bottom of the window.
final class PlayingBar: View {
    static let height = 78.0
    let line = TimeLine(), volume: VolumeLine
    private let shuffle: GlyphButton, back: GlyphButton, play: GlyphButton, next: GlyphButton, again: GlyphButton, love: GlyphButton, queue: GlyphButton, words: GlyphButton
    private let title = Label("", font: Font(size: 13, weight: 600)), artist = Label("", font: Font(size: 12), isSecondary: true), names = CoverButton()
    private unowned let owner: MusicWindow
    private var popover: Popover?, popoverFor: View?

    init(_ owner: MusicWindow) {
        self.owner = owner
        let p = Playback.shared
        shuffle = GlyphButton(.symbol(.shuffle), tr("Shuffle"), size: 18) { p.setShuffle(!MusicSettings.now.shuffles) }
        back = GlyphButton(.previous, tr("Previous"), size: 22) { p.back() }
        play = GlyphButton(.play, tr("Play"), size: 28) { p.toggle() }
        next = GlyphButton(.next, tr("Next"), size: 22) { p.next() }
        again = GlyphButton(.symbol(.repeatAll), tr("Repeat"), size: 18) { p.setRepeat([.off: .all, .all: .one, .one: .off][p.queue.repeats]!) }
        love = GlyphButton(.symbol(.heart), tr("Favorite"), size: 17) { if let s = p.song { Library.shared.love([s.path], !Library.shared.note(s.path).isLoved) } }
        queue = GlyphButton(.symbol(.queue), tr("Playing Next"), size: 18)
        words = GlyphButton(.symbol(.quote), tr("Lyrics"), size: 18)
        volume = VolumeLine(MusicSettings.now.volume) { MusicWindow.setVolume($0) }
        super.init()
        queue.action = { [unowned self] in showQueue() }
        words.action = { [unowned self] in showLyrics() }
        names.action = { [unowned owner] in owner.revealPlaying() }
        line.onSeek = { time, isDone in if isDone { p.seek(time) } }
        line.countsDown = true
        for v in [names, title, artist, shuffle, back, play, next, again, line, love, volume, words, queue] as [View] { addSubview(v) }
        update()
    }
    func update() {
        let p = Playback.shared, s = p.song
        (names.cover, names.name) = (s?.cover ?? "", s?.albumName ?? "")
        names.isHidden = s == nil
        (title.text, artist.text) = (s?.title ?? "", s.map { $0.artistName + ($0.album.isEmpty ? "" : " — " + $0.album) } ?? "")
        (play.glyph, play.label) = p.isPlaying ? (.pause, tr("Pause")) : (.play, tr("Play"))
        (shuffle.isOn, again.isOn) = (MusicSettings.now.shuffles, p.queue.repeats != .off)
        again.glyph = .symbol(p.queue.repeats == .one ? .repeatOne : .repeatAll)
        again.label = ["off": tr("Repeat"), "all": tr("Repeat All"), "one": tr("Repeat One")][p.queue.repeats.rawValue]!
        (line.duration, line.isEnabled) = (s?.duration ?? 0, s != nil)
        line.isHidden = s == nil
        (love.isHidden, love.isOn) = (s == nil || Library.shared[s!.path] == nil, s.map { Library.shared.note($0.path).isLoved } ?? false)
        play.isEnabled = s != nil || !owner.songsHere.isEmpty
        (back.isEnabled, next.isEnabled) = (s != nil, p.queue.next(byItself: false) != nil)
        volume.value = MusicSettings.now.volume
        if line.slidingTo == nil { line.position = p.position }
        setNeedsLayout(); setNeedsDisplay()
    }
    override func animate(by dt: Double) -> Bool {
        if line.slidingTo == nil { line.position = Playback.shared.position }
        return Playback.shared.isPlaying
    }
    func coverCame() { names.setNeedsDisplay() }
    func showLyrics() {
        if let popover, !popover.isClosed { popover.close(); if popoverFor === words { return } }
        popoverFor = words
        popover = Popover(LyricsView(), width: 360, of: words, .below)
        popover!.start()
    }
    func showQueue() {
        if let popover, !popover.isClosed { popover.close(); if popoverFor === queue { return } }
        popoverFor = queue
        let list = QueueList()
        popover = Popover(list, width: 340, of: queue, .below)
        popover!.start()
    }
    private var card: Rect { Rect(12, 2, bounds.width - 24, bounds.height - 14) }
    override func layout() {
        func put(_ v: View, _ x: Double, _ y: Double, _ w: Double, _ h: Double) { v.frame = Rect(Theme.isRightToLeft ? bounds.width - x - w : x, y.rounded(), w, h) }
        let c = card, middle = c.y + c.height / 2, isSmall = c.width < 640
        var x = c.x + 12
        for (b, w) in [(shuffle, 28.0), (back, 32.0), (play, 38.0), (next, 32.0), (again, 28.0)] { put(b, x, middle - w / 2, w, w); x += w + 2 }
        var end = c.x + c.width - 14
        put(queue, end - 28, middle - 14, 28, 28); end -= 32
        put(words, end - 28, middle - 14, 28, 28); end -= 36
        volume.isHidden = isSmall
        if !isSmall { put(volume, end - 84, middle - 10, 84, 20); end -= 96 }
        if !love.isHidden { put(love, end - 27, middle - 13.5, 27, 27); end -= 34 }
        x += 12
        put(names, x, middle - 22, 44, 44)
        let w = max(0, end - x - 54 - 8)
        put(title, x + 54, middle - 25, w, 18); put(artist, x + 54, middle - 8, w, 16)
        put(line, x + 46, middle + 7, w + 16, 18)
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.fieldBackground)
        let c = card
        canvas.shadow(c, radius: c.height / 2, blur: 10, Color(0, 0, 0, 0.16))
        canvas.fill(c, radius: c.height / 2, theme.windowBackground)
        canvas.stroke(c.insetBy(0.5), radius: c.height / 2 - 0.5, width: 1, theme.separator)
        if Playback.shared.song == nil { canvas.draw(.note, in: Rect(Theme.isRightToLeft ? c.x + 60 : c.x + c.width / 2 - 14, c.y, 28, c.height), size: 24, theme.disabledText) }
    }
    override var accessibility: Accessibility? { Accessibility(.group, label: tr("Playing Now")) }
}

final class CoverButton: PressControl {
    var cover = "" { didSet { if cover != oldValue { setNeedsDisplay() } } }
    var name = "" { didSet { if name != oldValue { setNeedsDisplay() } } }
    var action: () -> Void = {}
    override func press() { action() }
    override var ringRadius: Double { 7 }
    override var accessibility: Accessibility? { var e = Accessibility(.button, label: tr("Show the Album")); e.actions = [.press]; return e }
    override func draw(_ canvas: Canvas) { canvas.cover(cover, name: name, in: bounds, radius: 6, scale: pixelScale); drawFocusRing(canvas) }
}

/// What comes next. Dragging changes the order.
final class QueueList: View {
    private var items: [Queue.Item] = [], observations: [Observation] = []
    private let heading = Label(tr("Playing Next"), font: Font(size: 14, weight: 700)), clear: PlainButton, table: TableView
    init() {
        var one: (Int) -> Song? = { _ in nil }
        let column = TableColumn("", isFlexible: true) { one($0).map { $0.title + " — " + $0.artistName } ?? "" }
        column.picture = { row, pixels in one(row).flatMap { Covers.shared.image($0.cover, pixels) } }
        column.pictureSize = 28
        table = TableView([column], style: .inset, rowHeight: 38, showsHeader: false)
        clear = PlainButton(tr("Clear"))
        super.init()
        one = { [unowned self] in items.indices.contains($0) ? items[$0].song : nil }
        table.allowsMultipleSelection = true
        table.accessibilityLabel = tr("Playing Next")
        table.emptyMessage = tr("Nothing Comes Next")
        table.onOpen = { [unowned self] in if items.indices.contains($0) { Playback.shared.jump(to: items[$0].id) } }
        table.onMove = { Playback.shared.move($0.map { $0 }, before: $1) }
        table.rowMenu = { [unowned self] rows in
            let ids = Set(rows.filter(items.indices.contains).map { items[$0].id })
            return ids.isEmpty ? nil : Menu([MenuItem(tr("Remove from Playing Next")) { Playback.shared.remove(ids) }])
        }
        clear.action = { Playback.shared.clearComing() }
        for v in [heading, clear, table] as [View] { addSubview(v) }
        observations = [Playback.shared.onChange.add { [unowned self] in update() }, Covers.shared.onLoad.add { [unowned self] in table.reload() }]
        update()
    }
    private func update() {
        let new = Array(Playback.shared.queue.coming.prefix(500))
        guard new != items || items.isEmpty else { return }
        items = new
        clear.isHidden = new.isEmpty
        table.refresh(count: new.count, selected: [])
        table.reload()
    }
    override func keyDown(_ event: KeyEvent) -> Bool {
        guard event.key == .deleteBackward || event.key == .deleteForward, !table.selectedRows.isEmpty else { return false }
        Playback.shared.remove(Set(table.selectedRows.filter(items.indices.contains).map { items[$0].id }))
        return true
    }
    override func draw(_ canvas: Canvas) { canvas.fill(bounds, theme.fieldBackground) }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 340, 400) }
    override func layout() {
        let w = clear.naturalSize().width
        heading.frame = Rect(16, 12, bounds.width - w - 40, 20)
        clear.frame = Rect(bounds.width - w - 12, 10, w, 24)
        table.frame = Rect(0, 40, bounds.width, bounds.height - 40)
    }
}

/// Words to press, without a frame.
final class PlainButton: PressControl {
    private let title: String
    private var text = CachedText()
    var action: () -> Void = {}
    private static let font = Font(size: 12.5, weight: 500)
    init(_ title: String) { self.title = title; super.init() }
    override func press() { action() }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(TextLayout(title, font: Self.font, color: theme.accent).width.rounded(.up) + 10, 24) }
    override func draw(_ canvas: Canvas) { text.draw(title, in: bounds, font: Self.font, color: pressed(theme.accent), alignment: .center, on: canvas); drawFocusRing(canvas) }
    override var accessibility: Accessibility? { var e = Accessibility(.button, label: title); e.actions = [.press]; return e }
}
