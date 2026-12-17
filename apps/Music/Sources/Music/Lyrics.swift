import Foundation
@_spi(Shell) import LarkspurKit
import LarkspurMedia
import LarkspurSystem

/// The words of a song: from a .lrc file beside it, which says when each line is sung, or from the file itself.
struct Lyrics: Equatable {
    struct Line: Equatable {
        var time: Double?
        var text: String
    }
    var lines: [Line] = []
    var isTimed: Bool { lines.contains { $0.time != nil } }
    var isEmpty: Bool { lines.allSatisfy { $0.text.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// "[01:02.50]Words" lines; several times may stand before one line. Lines of [ar:…] and such say who wrote it.
    static func timed(_ text: String) -> Lyrics {
        var out: [Line] = [], plain: [String] = []
        var offset = 0.0
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces)), times: [Double] = []
            while rest.hasPrefix("["), let end = rest.firstIndex(of: "]") {
                let inside = rest[rest.index(after: rest.startIndex)..<end]
                if let t = time(inside) { times.append(t) }
                else if inside.lowercased().hasPrefix("offset:"), let ms = Double(inside.dropFirst(7).trimmingCharacters(in: .whitespaces)) { offset = ms / 1000 }
                else if times.isEmpty, inside.contains(":") { rest = ""; break }
                rest = rest[rest.index(after: end)...]
            }
            let words = String(rest).trimmingCharacters(in: .whitespaces)
            if times.isEmpty { if !words.isEmpty { plain.append(words) } } else { for t in times { out.append(Line(time: t, text: words)) } }
        }
        if out.isEmpty { return Lyrics(lines: plain.map { Line(time: nil, text: $0) }) }
        // The offset moves the words later when it is less.
        return Lyrics(lines: out.map { Line(time: max(0, $0.time! - offset), text: $0.text) }.sorted { $0.time! < $1.time! })
    }
    static func time(_ s: Substring) -> Double? {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let m = Int(parts[0]), m >= 0, let sec = Double(parts[1].replacingOccurrences(of: ",", with: ".")), sec >= 0, sec < 60 else { return nil }
        return Double(m) * 60 + sec
    }
    static func plain(_ text: String) -> Lyrics {
        // Some tags are timed too.
        let timed = timed(text)
        if timed.isTimed { return timed }
        return Lyrics(lines: text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { Line(time: nil, text: $0.trimmingCharacters(in: .whitespaces)) })
    }
    /// What is sung at a time: the last line that has begun.
    func line(at time: Double) -> Int? { isTimed ? lines.lastIndex { ($0.time ?? 0) <= time + 0.15 } : nil }

    /// Reads them, which may be slow: not on the main thread.
    static func read(_ path: String) -> Lyrics {
        let lrc = (path as NSString).deletingPathExtension + ".lrc"
        if let data = FileManager.default.contents(atPath: lrc), data.count < 1_000_000, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) {
            let l = timed(text)
            if !l.isEmpty { return l }
        }
        guard let file = try? MediaFile(path) else { return Lyrics() }
        let key = file.tags.keys.sorted().first { $0 == "lyrics" || $0.hasPrefix("lyrics-") || $0.hasPrefix("lyrics ") || $0 == "unsyncedlyrics" || $0 == "uslt" || $0 == "©lyr" }
        return key.map { plain(file.tags[$0]!) } ?? Lyrics()
    }
}

/// The words of what plays, the line that is sung lit up.
final class LyricsView: View {
    private var lyrics = Lyrics(), path = "", isLoading = false, current: Int?
    private var scroll = Spring(0, response: 0.5, damping: 1), cache: [CachedText] = []
    private static let font = Font(size: 20, weight: 700), lineGap = 12.0, inset = 24.0
    private var observation: Observation?

    init() {
        super.init()
        observation = Playback.shared.onChange.add { [weak self] in self?.update() }
        update()
    }
    func update() {
        let s = Playback.shared.song
        guard s?.path != path else { return }
        path = s?.path ?? ""
        (lyrics, current, isLoading) = (Lyrics(), nil, s != nil)
        setNeedsDisplay()
        guard let s else { return }
        let wanted = s.path
        Application.shared.loop.inBackground({ Lyrics.read(wanted) }) { [weak self] found in
            guard let self, self.path == wanted else { return }
            (lyrics, isLoading) = (found, false)
            cache = Array(repeating: CachedText(), count: found.lines.count)
            scroll = Spring(0, response: 0.5, damping: 1)
            setNeedsDisplay()
            accessibilityChanged()
        }
    }
    private func height(_ text: String, _ width: Double) -> Double { TextLayout(text.isEmpty ? " " : text, font: Self.font, color: theme.text, maxLines: 6, maxWidth: width).height }
    private func tops(_ width: Double) -> [Double] {
        var y = 0.0
        return lyrics.lines.map { l in defer { y += height(l.text, width) + Self.lineGap }; return y }
    }
    override func animate(by dt: Double) -> Bool {
        guard lyrics.isTimed else { return false }
        let now = lyrics.line(at: Playback.shared.position)
        if now != current {
            current = now
            let w = bounds.width - Self.inset * 2, t = tops(w)
            if let now { scroll.target = max(0, t[now] - bounds.height * 0.3) }
            setNeedsDisplay()
        }
        if !scroll.isSettled { scroll.advance(by: dt); setNeedsDisplay() }
        return Playback.shared.isPlaying || !scroll.isSettled
    }
    override func scroll(_ event: ScrollEvent) -> Bool {
        let w = bounds.width - Self.inset * 2, total = (tops(w).last ?? 0) + 60
        let to = min(max(0, scroll.value - event.delta.y), max(0, total - bounds.height + Self.inset * 2))
        scroll = Spring(to, response: 0.5, damping: 1)
        setNeedsDisplay()
        return true
    }
    override func draw(_ canvas: Canvas) {
        canvas.fill(bounds, theme.windowBackground)
        let w = bounds.width - Self.inset * 2
        guard !lyrics.isEmpty else {
            let words = Playback.shared.song == nil ? tr("Nothing is playing.") : isLoading ? "" : tr("There are no lyrics for this song.")
            var c = CachedText()
            c.draw(words, in: Rect(Self.inset, bounds.height / 2 - 10, w, 20), font: Font(size: 13), color: theme.secondaryText, alignment: .center, on: canvas)
            return
        }
        let t = tops(w), top = Self.inset - scroll.value
        canvas.clipped(to: bounds) {
            for (i, l) in lyrics.lines.enumerated() {
                let y = top + t[i], h = height(l.text, w)
                guard y + h > 0, y < bounds.height else { continue }
                let lit = !lyrics.isTimed || i == current
                let color = lit ? theme.text : theme.secondaryText.opacity(0.55)
                canvas.draw(TextLayout(l.text, font: Self.font, color: color, maxLines: 6, maxWidth: w), at: Point(Self.inset, y))
            }
        }
    }
    override func naturalSize(forWidth width: Double? = nil) -> Size { Size(width ?? 340, 420) }
    override var accessibility: Accessibility? {
        Accessibility(.textArea, label: tr("Lyrics"), value: lyrics.isEmpty ? tr("There are no lyrics for this song.") : lyrics.lines.map(\.text).joined(separator: "\n"))
    }
}
