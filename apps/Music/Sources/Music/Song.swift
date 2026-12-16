import Foundation
import LarkspurKit
import LarkspurMedia

/// One piece of music, as its file describes it.
struct Song: Codable, Equatable, Hashable {
    var path: String, modified = 0.0, size = 0
    var title = "", artist = "", album = "", albumArtist = "", genre = "", year = 0
    var track = 0, disc = 0, duration = 0.0
    /// How much louder it is to be, in decibels: this song, and its whole album.
    var songGain: Double?, albumGain: Double?
    /// The path of a picture.
    var cover = ""
    /// When it came into the library, in seconds since 1970.
    var added = 0.0
    var isCompilation = false

    func hash(into h: inout Hasher) { h.combine(path) }
    /// Whose album it is.
    var owner: String { !albumArtist.isEmpty ? albumArtist : isCompilation ? Song.various : artist.isEmpty ? Song.unknownArtist : artist }
    var artistName: String { artist.isEmpty ? albumArtist.isEmpty ? Song.unknownArtist : albumArtist : artist }
    var albumName: String { album.isEmpty ? Song.unknownAlbum : album }
    static let various = tr("Various Artists"), unknownArtist = tr("Unknown Artist"), unknownAlbum = tr("Unknown Album")
    var albumKey: String { Song.key(owner) + "\u{1}" + Song.key(album) }
    /// Names that only differ in case or spaces are one.
    static func key(_ name: String) -> String { name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    init(path: String) { self.path = path; title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// `tags` have names in lower case.
    init(path: String, modified: Double = 0, size: Int = 0, duration: Double = 0, tags: [String: String], cover: String = "", added: Double = 0) {
        self.init(path: path)
        (self.modified, self.size, self.duration, self.cover, self.added) = (modified, size, duration, cover, added)
        func tag(_ names: String...) -> String { names.lazy.compactMap { tags[$0] }.first { !$0.isEmpty } ?? "" }
        (track, disc) = (Song.number(tag("track", "tracknumber")), Song.number(tag("disc", "discnumber")))
        let named = tag("title")
        if !named.isEmpty { title = named } else if let (n, rest) = Song.numbered(title) { title = rest; if track == 0 { track = n } }
        (artist, album, albumArtist, genre) = (tag("artist"), tag("album"), tag("album_artist", "albumartist", "album artist"), tag("genre"))
        year = Song.year(tag("date", "year", "originaldate", "tyer", "tdor"))
        isCompilation = ["1", "true", "yes"].contains(tag("compilation", "itunescompilation", "tcmp").lowercased())
        (songGain, albumGain) = (Song.gain(tag("replaygain_track_gain")) ?? Song.r128(tag("r128_track_gain")), Song.gain(tag("replaygain_album_gain")) ?? Song.r128(tag("r128_album_gain")))
    }
    /// "3/12" is 3.
    static func number(_ text: String) -> Int { min(Int(text.trimmingCharacters(in: .whitespaces).prefix { $0.isASCII && $0.isNumber }) ?? 0, 9999) }
    static func year(_ text: String) -> Int {
        for part in text.split(whereSeparator: { !($0.isASCII && $0.isNumber) }) where part.count == 4 || part.count == 8 { if let y = Int(part.prefix(4)), y > 999 { return y } }
        return 0
    }
    static func gain(_ text: String) -> Double? { Double(text.lowercased().replacingOccurrences(of: "db", with: "").trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite && abs($0) < 60 ? $0 : nil } }
    /// Opus counts in 256ths, from a level that is 5 decibels lower.
    static func r128(_ text: String) -> Double? { Int(text.trimmingCharacters(in: .whitespaces)).flatMap { abs($0) < 15000 ? Double($0) / 256 + 5 : nil } }
    /// "03 - Quiet River" is the third, called "Quiet River".
    static func numbered(_ name: String) -> (Int, String)? {
        let digits = name.prefix { $0.isASCII && $0.isNumber }
        guard (1...3).contains(digits.count), let n = Int(digits) else { return nil }
        let after = name.dropFirst(digits.count), rest = after.drop { " -._)".contains($0) }
        return rest.isEmpty || rest.count == after.count ? nil : (n, String(rest))
    }
    /// Every word has to be somewhere.
    func matches(_ words: [String]) -> Bool {
        let all = Song.plain([title, artist, album, albumArtist, genre].joined(separator: "\n"))
        return words.allSatisfy { all.contains($0) }
    }
    static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
    static func words(_ text: String) -> [String] { plain(text).split(whereSeparator: \.isWhitespace).map(String.init) }

    /// "The Beatles" stands under B.
    static func sortName(_ name: String) -> String {
        for article in ["the ", "a ", "an "] where name.count > article.count && name.lowercased().hasPrefix(article) { return String(name.dropFirst(article.count)) }
        return name
    }
    static func isBefore(_ a: String, _ b: String) -> Bool { sortName(a).localizedStandardCompare(sortName(b)) == .orderedAscending }
    /// As on the record.
    static func inAlbum(_ a: Song, _ b: Song) -> Bool { (max(a.disc, 1), a.track == 0 ? Int.max : a.track, a.title, a.path) < (max(b.disc, 1), b.track == 0 ? Int.max : b.track, b.title, b.path) }
}

struct Album: Equatable {
    var key: String, songs: [Song]
    var title: String { songs[0].albumName }
    var artist: String { songs[0].owner }
    var year: Int { songs.map(\.year).max() ?? 0 }
    var genre: String { songs.first { !$0.genre.isEmpty }?.genre ?? "" }
    var cover: String { songs.first { !$0.cover.isEmpty }?.cover ?? "" }
    var added: Double { songs.map(\.added).max() ?? 0 }
    var duration: Double { songs.reduce(0) { $0 + $1.duration } }
    var discs: Int { songs.map(\.disc).max() ?? 0 }

    static func make(_ songs: [Song]) -> [Album] { Dictionary(grouping: songs, by: \.albumKey).map { Album(key: $0, songs: $1.sorted(by: Song.inAlbum)) } }
    static func byTitle(_ a: Album, _ b: Album) -> Bool { a.title != b.title ? Song.isBefore(a.title, b.title) : a.key < b.key }
    static func byYear(_ a: Album, _ b: Album) -> Bool { a.year != b.year ? a.year < b.year : byTitle(a, b) }
}

/// The length of many songs together: "1 hour, 12 minutes".
func lengthInWords(_ seconds: Double) -> String {
    let minutes = Int((seconds / 60).rounded()), h = minutes / 60, m = minutes % 60
    func inDays(_ n: Int) -> String { tr("\(n) days", one: "\(n) day", count: n) }
    func inHours(_ n: Int) -> String { tr("\(n) hours", one: "\(n) hour", count: n) }
    func inMinutes(_ n: Int) -> String { tr("\(n) minutes", one: "\(n) minute", count: n) }
    return h >= 48 ? inDays(h / 24) + (h % 24 > 0 ? ", " + inHours(h % 24) : "") : h > 0 ? inHours(h) + (m > 0 ? ", " + inMinutes(m) : "") : inMinutes(max(m, seconds > 0 ? 1 : 0))
}
/// “12 songs”
func songCount(_ n: Int) -> String { tr("\(n.formatted()) songs", one: "\(n.formatted()) song", count: n) }
