import Foundation
import LarkspurMedia
@testable import Music
import Testing

private func song(_ path: String, _ tags: [String: String] = [:], duration: Double = 100, size: Int = 1, added: Double = 0) -> Song { Song(path: path, size: size, duration: duration, tags: tags, added: added) }
private struct Dice: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ s >> 29 } }

@Suite struct SongTests {
    @Test func readsTags() {
        let s = song("/m/x.mp3", ["title": "River", "artist": "Ada", "album": "Trees", "track": "3/12", "disc": "2/2", "date": "2019-05-02", "replaygain_track_gain": "-7.25 dB", "compilation": "1"])
        #expect(s.title == "River" && s.track == 3 && s.disc == 2 && s.year == 2019 && s.songGain == -7.25 && s.owner == Song.various)
        #expect(song("/m/y.opus", ["r128_track_gain": "-512"]).songGain == 3)
        #expect(song("/m/y.mp3", ["replaygain_track_gain": "nan"]).songGain == nil && Song.year("May 2") == 0 && Song.year("20190502") == 2019 && Song.number("x") == 0)
    }
    @Test func learnsFromTheNameWithoutTags() {
        let s = song("/m/03 - Quiet River.mp3")
        #expect(s.title == "Quiet River" && s.track == 3 && s.artistName == Song.unknownArtist && s.albumName == Song.unknownAlbum)
        #expect(song("/m/1979.mp3").title == "1979" && song("/m/99problems.mp3").title == "99problems")
    }
    @Test func putsAlbumsTogether() {
        let all = Album.make([song("/b", ["album": "Trees", "artist": "Ada", "track": "2"]), song("/a", ["album": "trees ", "artist": "ada", "track": "1"]), song("/c", ["album": "Trees", "artist": "Bo"]),
                              song("/d", ["album": "Hits", "artist": "Ada", "compilation": "1"]), song("/e", ["album": "Hits", "artist": "Bo", "compilation": "1"])])
        #expect(all.count == 3 && all.first { $0.artist.lowercased() == "ada" }?.songs.map(\.path) == ["/a", "/b"] && all.first { $0.artist == Song.various }?.songs.count == 2)
    }
    @Test func sortsAsPeopleDo() {
        #expect(["The Beatles", "Abba", "An Album", "Cat 10", "Cat 9"].sorted(by: Song.isBefore) == ["Abba", "An Album", "The Beatles", "Cat 9", "Cat 10"])
        #expect(song("/a", ["title": "Café Ürün", "artist": "Bo"]).matches(Song.words("cafe bo urun")) && !song("/a", ["title": "Café"]).matches(["tea"]))
    }
    @Test func tellsLengths() { #expect(lengthInWords(0) == "0 minutes" && lengthInWords(20) == "1 minute" && lengthInWords(4320) == "1 hour, 12 minutes" && lengthInWords(3600 * 50) == "2 days, 2 hours") }
    @Test func followsMovedFiles() {
        let old = [song("/a", ["title": "A"], size: 5), song("/b", ["title": "B"], size: 6)], new = [song("/x/a", ["title": "A"], size: 5), song("/b", ["title": "B"], size: 6), song("/c", ["title": "C"], size: 7)]
        let moves = Library.moves(from: [], old, to: new)
        #expect(moves == ["/a": "/x/a"])
        var mine = Library.Mine(); mine.notes["/a"] = .init(plays: 3); mine.playlists = [Playlist(id: "1", name: "P", songs: ["/a", "/b", "/a"])]
        mine.follow(moves)
        #expect(mine.notes["/x/a"]?.plays == 3 && mine.notes["/a"] == nil && mine.playlists[0].songs == ["/x/a", "/b", "/x/a"])
    }
    @Test func movesRows() {
        #expect(MusicWindow.move([0, 1, 2, 3, 4], [0, 3], before: 2) == [1, 0, 3, 2, 4] && MusicWindow.move([0, 1, 2], [0], before: 3) == [1, 2, 0] && MusicWindow.move([0, 1, 2], [1], before: 1) == [0, 1, 2])
    }
}

@Suite struct QueueTests {
    let songs = (0..<6).map { song("/\($0)") }
    private func paths(_ q: Queue) -> String { q.items.map { String($0.song.path.dropFirst()) }.joined() }
    @Test func goesOnAndRepeats() {
        var q = Queue(); q.start(songs, at: 4)
        #expect(q.current?.path == "/4" && q.next(byItself: true) == 5 && q.previous == 3)
        q.go(to: 5); #expect(q.next(byItself: true) == nil && q.next(byItself: false) == nil)
        q.repeats = .all; #expect(q.next(byItself: true) == 0)
        q.repeats = .one; #expect(q.next(byItself: true) == 5 && q.next(byItself: false) == 0)
        q.start([]); #expect(q.current == nil && q.next(byItself: true) == nil && q.previous == nil)
    }
    @Test func shufflesAroundWhatPlays() {
        var q = Queue(), r = Dice(s: 3); q.start(songs, at: 2)
        q.shuffle(true, &r)
        #expect(q.current?.path == "/2" && q.position == 0 && paths(q) != "012345" && Set(paths(q)) == Set("012345"))
        q.shuffle(false, &r); #expect(paths(q) == "012345" && q.current?.path == "/2")
        q.start(songs, at: 3, shuffled: true, &r); #expect(q.current?.path == "/3" && q.position == 0)
    }
    @Test func takesMoreInBetween() {
        var q = Queue(), r = Dice(s: 5); q.start(songs, at: 1)
        q.playNext([song("/a"), song("/b")]); q.append([song("/z")])
        #expect(paths(q) == "01ab2345z")
        q.shuffle(true, &r); q.shuffle(false, &r); #expect(paths(q) == "01ab2345z")
        q.move([0, 2], before: 5); #expect(paths(q) == "01b34a25z")
        let now = q.items[1].id; q.remove([now, q.items[2].id]); #expect(paths(q) == "0134a25z" && q.current?.path == "/1")
        q.clearComing(); #expect(paths(q) == "01")
    }
}

@Suite struct FileTests {
    @Test func readsAndWritesPlaylists() {
        let text = M3U.write([song("/m/a/b.mp3", ["title": "B", "artist": "Ada"]), song("/m/#1.mp3", ["title": "One"]), song("/else/c.mp3")], in: "/m")
        #expect(text.hasPrefix("#EXTM3U\n#EXTINF:100,Ada - B\na/b.mp3\n"))
        #expect(M3U.read(Data(text.utf8), in: "/m") == ["/m/a/b.mp3", "/m/#1.mp3", "/else/c.mp3"])
        #expect(M3U.read(Data("\u{FEFF}Rock\\x.mp3\r\nhttp://a/b\r\nfile:///m/a%20b.mp3\r\n../up.mp3".utf8), in: "/m") == ["/m/Rock/x.mp3", "/m/a b.mp3", "/up.mp3"])
        #expect(M3U.read(Data([0x63, 0xE9, 0x2E, 0x6D, 0x70, 0x33]), in: "/m") == ["/m/cé.mp3"])
    }
    @Test func writesNamesSafely() { #expect(Tags.list(["title": "a=b;c#d\\e\nf", "x": ""]) == ";FFMETADATA1\ntitle=a\\=b\\;c\\#d\\\\e\\\nf\n") }
    @Test(arguments: ["mp3", "flac", "m4a", "ogg", "opus"]) func changesWhatAFileSays(_ ending: String) throws {
        let dir = NSTemporaryDirectory() + "music-test-\(ending)-\(getpid())", path = dir + "/a.\(ending)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func make(_ a: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ffmpeg"); p.arguments = ["-y", "-nostdin", "-loglevel", "error"] + a; try p.run(); p.waitUntilExit() }
        try make(["-f", "lavfi", "-i", "sine=440:d=3", "-metadata", "title=Old", "-metadata", "artist=Ada", "-metadata", "genre=Folk"] + (ending == "ogg" ? ["-c:a", "libvorbis"] : []) + [path])
        try make(["-f", "lavfi", "-i", "color=red:s=64x64", "-frames:v", "1", dir + "/c.png"])
        let cover = FileManager.default.contents(atPath: dir + "/c.png")!
        #expect(Tags.write(path, ["title": "New = 1; #2", "album": "Trées", "track": "4"], picture: cover) == nil)
        // A second change keeps the first, and the cover.
        #expect(Tags.write(path, ["artist": "Bo", "genre": ""]) == nil)
        let file = try MediaFile(path), s = Song(path: path, duration: file.duration, tags: file.tags)
        #expect(s.title == "New = 1; #2" && s.album == "Trées" && s.track == 4 && s.artist == "Bo" && s.genre == "", "\(file.tags)")
        #expect(file.cover == cover && abs(file.duration - 3) < 0.1 && !file.hasPictures)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir).sorted() == ["a.\(ending)", "c.png"])
    }
    @Test func looksThroughFolders() throws {
        let dir = NSTemporaryDirectory() + "music-scan-\(getpid())"; try FileManager.default.createDirectory(atPath: dir + "/cache", withIntermediateDirectories: true); try FileManager.default.createDirectory(atPath: dir + "/m/A", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ffmpeg"); p.arguments = ["-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "sine=440:d=1", "-metadata", "title=T", dir + "/m/A/1.mp3"]; try p.run(); p.waitUntilExit()
        for f in ["m/A/Cover.JPG", "m/A/broken.mp3", "m/A/x.txt", "m/.hidden.mp3"] { _ = FileManager.default.createFile(atPath: dir + "/" + f, contents: Data("no".utf8)) }
        let s = Scan([dir + "/m", dir + "/gone"], [song(dir + "/gone/z.mp3"), song(dir + "/m/old.mp3")], dir + "/cache"); s.run { _ in }
        #expect(s.found.map(\.path) == [dir + "/m/A/1.mp3", dir + "/gone/z.mp3"] && s.found[0].title == "T" && s.found[0].cover == dir + "/m/A/Cover.JPG" && s.watched == [dir + "/m", dir + "/m/A"], "\(s.found) \(s.watched)")
        let again = Scan([dir + "/m", dir + "/gone"], s.found, dir + "/cache"); again.run { _ in }; #expect(again.found == s.found)
    }
}

@Suite struct SmartTests {
    @Test func gathersByRules() {
        let a = song("/a.mp3", ["title": "Rain", "artist": "Ada", "genre": "Jazz", "date": "1999"], duration: 300, added: 1000)
        let b = song("/b.mp3", ["title": "Sun", "artist": "Bo", "genre": "Rock", "date": "2021"], duration: 90, added: 5000)
        let notes: [String: Library.Mine.Note] = ["/b.mp3": .init(plays: 4, last: 9000, isLoved: true)]
        func n(_ p: String) -> Library.Mine.Note { notes[p] ?? .init() }
        var list = SmartPlaylist()
        list.rules = [.init(field: .genre, test: .isExactly, value: "jazz")]
        #expect(list.songs(in: [a, b], notes: n, now: 10000).map(\.path) == ["/a.mp3"])
        list.rules = [.init(field: .year, test: .isMore, value: "2000"), .init(field: .loved, test: .isTrue)]
        #expect(list.songs(in: [a, b], notes: n, now: 10000).map(\.path) == ["/b.mp3"])
        list.rules = [.init(field: .time, test: .isLess, value: "2"), .init(field: .artist, test: .beginsWith, value: "ad")]
        list.matchesAll = false
        #expect(list.songs(in: [a, b], notes: n, now: 10000).count == 2)
        list.matchesAll = true
        #expect(list.songs(in: [a, b], notes: n, now: 10000).isEmpty)
        // Added in the last day: only what came after 10000 − 86400 seconds; never played is not in the last.
        list.rules = [.init(field: .played, test: .inLast, value: "1")]
        #expect(list.songs(in: [a, b], notes: n, now: 10000).map(\.path) == ["/b.mp3"])
        list.rules = [.init(field: .played, test: .notInLast, value: "1")]
        #expect(list.songs(in: [a, b], notes: n, now: 10000).map(\.path) == ["/a.mp3"])
        list.rules = [.init(field: .artist, test: .contains, value: "")]
        (list.limit, list.limitBy) = (1, .mostPlayed)
        #expect(list.songs(in: [a, b], notes: n, now: 10000).map(\.path) == ["/b.mp3"])
        list.limitBy = .recentlyAdded
        #expect(list.songs(in: [a, b], notes: n, now: 10000).map(\.path) == ["/b.mp3"])
        list.limitBy = .random
        #expect(list.songs(in: [a, b], notes: n, now: 10000) == list.songs(in: [b, a], notes: n, now: 10000))
    }
    @Test func readsOlderSettings() throws {
        let mine = try JSONDecoder().decode(Library.Mine.self, from: Data(#"{"playlists":[],"notes":{}}"#.utf8))
        #expect(mine.smart.isEmpty)
        let eq = try JSONDecoder().decode(EqualizerSetting.self, from: Data(#"{"isOn":true,"preamp":40,"bands":[1,2]}"#.utf8))
        #expect(eq.isOn && eq.preamp == 12 && eq.bands == [1, 2, 0, 0, 0, 0, 0, 0, 0, 0])
        #expect(EqualizerSetting.presets.count == 22 && EqualizerSetting.presets.allSatisfy { $0.bands.count == 10 && $0.bands.allSatisfy { abs($0) <= 12 } })
    }
}

@Suite struct LyricsTests {
    @Test func readsTimedLines() {
        let l = Lyrics.timed("[ar:Ada]\n[offset:500]\n[00:01.00]First\n[00:05.50][01:00.00]Again\nno time\n")
        #expect(l.isTimed && l.lines.map(\.text) == ["First", "Again", "Again"] && l.lines.map(\.time) == [0.5, 5, 59.5])
        #expect(l.line(at: 0) == nil && l.line(at: 0.6) == 0 && l.line(at: 10) == 1 && l.line(at: 100) == 2)
        let plain = Lyrics.plain("One\nTwo")
        #expect(!plain.isTimed && plain.lines.count == 2 && plain.line(at: 5) == nil)
        #expect(Lyrics.time("1:02.5") == 62.5 && Lyrics.time("ar:Ada") == nil && Lyrics.time("00:61") == nil)
    }
}
