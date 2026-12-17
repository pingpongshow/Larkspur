import CMedia
import Foundation
@_spi(Shell) import LarkspurKit
@testable import LarkspurMedia
import Testing

/// Films made by ffmpeg, once for all tests.
enum Films {
    static let folder: String = {
        let path = NSTemporaryDirectory() + "larkspur-media-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }()
    static func make(_ name: String, _ arguments: [String]) -> String {
        let path = folder + "/" + name, process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ffmpeg")
        process.arguments = ["-y", "-nostdin", "-loglevel", "error"] + arguments + [path]
        try! process.run()
        process.waitUntilExit()
        return path
    }
    static func write(_ name: String, _ text: String) -> String { let path = folder + "/" + name; try! text.write(toFile: path, atomically: true, encoding: .utf8); return path }
    static let texts = write("texts.srt", "1\n00:00:01,000 --> 00:00:02,000\nFirst line\n\n2\n00:00:03,000 --> 00:00:04,500\n<i>Second</i>\nwith another\n")
    static let about = write("about.txt", ";FFMETADATA1\ntitle=A Walk\nartist=Ada Park\n[CHAPTER]\nTIMEBASE=1/1\nSTART=0\nEND=3\ntitle=Begin\n[CHAPTER]\nTIMEBASE=1/1\nSTART=3\nEND=6\ntitle=End\n")
    /// Its first half is red and its second blue.
    static let colours = ["-f", "lavfi", "-i", "color=red:s=320x180:r=25:d=3", "-f", "lavfi", "-i", "color=blue:s=320x180:r=25:d=3", "-f", "lavfi", "-i", "sine=440:r=48000:d=6"]
    static let film = make("film.mkv", colours + ["-i", texts, "-i", about, "-filter_complex", "[0][1]concat=n=2,format=yuv420p[v]", "-map", "[v]", "-map", "2", "-map", "3", "-map_metadata", "4", "-map_chapters", "4",
                                                  "-c:v", "libx264", "-g", "25", "-c:a", "aac", "-c:s", "srt", "-metadata:s:a:0", "language=eng", "-metadata:s:s:0", "language=deu"])
    static let turned = make("turned.mp4", ["-display_rotation", "90", "-i", make("flat.mp4", ["-f", "lavfi", "-i", "color=red:s=160x180:r=25:d=1", "-f", "lavfi", "-i", "color=blue:s=160x180:r=25:d=1", "-filter_complex", "[0][1]hstack,format=yuv420p", "-c:v", "libx264"]), "-c", "copy"])
    static func tone(_ name: String, _ seconds: Double, _ more: [String] = []) -> String { make(name, ["-f", "lavfi", "-i", "sine=330:r=44100:d=\(seconds)"] + more) }
}

private func colour(_ image: Image, _ x: Double = 0.5, _ y: Double = 0.5) -> (Int, Int, Int) {
    let (w, h) = (image.width, image.height)
    let p = Image.render(width: w, height: h) { $0.draw(image, in: Rect(0, 0, Double(w), Double(h))) }![Int(y * Double(h)) * w + Int(x * Double(w))]
    return (Int(p >> 16 & 255), Int(p >> 8 & 255), Int(p & 255))
}
private func isRed(_ c: (Int, Int, Int)) -> Bool { c.0 > 200 && c.2 < 60 }
private func isBlue(_ c: (Int, Int, Int)) -> Bool { c.2 > 200 && c.0 < 60 }

@Suite(.serialized) struct MediaTests {
    @Test func saysWhatIsInAFile() throws {
        let f = try MediaFile(Films.film)
        #expect(abs(f.duration - 6) < 0.1)
        #expect(f.hasPictures && f.hasSound)
        #expect(f.width == 320 && f.height == 180 && abs(f.frameRate - 25) < 0.01)
        #expect(f.pictureCodec == "h264" && f.soundCodec == "aac" && f.sampleRate == 48000 && f.channels == 1)
        #expect(f.tags["title"] == "A Walk" && f.tags["artist"] == "Ada Park")
        #expect(f.chapters.map(\.title) == ["Begin", "End"] && f.chapters.map(\.start) == [0, 3])
        #expect(f.tracks.map(\.kind) == [.sound, .text] && f.tracks.map(\.language) == ["eng", "deu"])
        #expect(f.size > 1000 && f.cover == nil)
    }
    @Test func refusesOtherFiles() {
        #expect(throws: MediaError.self) { try MediaFile(Films.folder + "/nothing.mp4") }
        #expect(throws: MediaError.self) { try MediaFile(Films.write("words.mp4", "These are only words.")) }
        #expect(throws: MediaError.self) { try MediaFile("http://127.0.0.1:9/film.mp4") }
        #expect(throws: MediaError.self) { try MediaFile("concat:/etc/passwd|/etc/hosts") }
        // A list of parts must not lead out of the folder to anything else, nor to the network.
        #expect(throws: MediaError.self) { try MediaFile(Films.write("list.m3u8", "#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\nhttp://127.0.0.1:9/a.ts\n#EXT-X-ENDLIST\n")) }
    }
    @Test func takesPicturesForPreviews() throws {
        let stills = try #require(FilmStills(Films.film))
        let first = try #require(stills.picture(at: 0.5, most: 100)), last = try #require(stills.picture(at: 5.5, most: 100)), again = try #require(stills.picture(at: 1, isExact: true, most: 4000))
        #expect(first.width == 100 && first.height == 56)
        #expect(isRed(colour(first)) && isBlue(colour(last)) && isRed(colour(again)))
        #expect(again.width == 320 && again.height == 180)
    }
    @Test func turnsFilmsOfPhones() throws {
        let f = try MediaFile(Films.turned)
        #expect(f.width == 180 && f.height == 320)
        let picture = try #require(FilmStills(Films.turned)?.picture(at: 0, most: 1000))
        #expect(picture.width == 180 && picture.height == 320)
        // Turned a quarter to the left: what was on the right is at the top.
        #expect(isBlue(colour(picture, 0.5, 0.2)) && isRed(colour(picture, 0.5, 0.8)))
    }
    @Test func showsHowLoudItIs() throws {
        let path = Films.make("steps.wav", ["-f", "lavfi", "-i", "sine=440:r=44100:d=2,volume='if(lt(t,1),0.1,1)':eval=frame"])
        let parts = try #require(loudness(of: path, parts: 10))
        #expect(parts.count == 10 && parts[2] > 0 && parts[7] > parts[2] * 5 && parts.allSatisfy { $0 <= 1 })
        #expect(loudness(of: Films.folder + "/nothing.wav", parts: 10) == nil)
    }
    @Test func keepsTheCover() throws {
        let cover = Films.make("cover.png", ["-f", "lavfi", "-i", "color=green:s=64x64", "-frames:v", "1"])
        let song = Films.make("song.mp3", ["-f", "lavfi", "-i", "sine=440:d=1", "-i", cover, "-map", "0", "-map", "1", "-c:v", "copy", "-disposition:v", "attached_pic", "-metadata", "album=Trees"])
        let f = try MediaFile(song)
        #expect(!f.hasPictures && f.hasSound && f.tags["album"] == "Trees")
        #expect(try f.cover == Data(contentsOf: URL(fileURLWithPath: cover)))
    }
    @Test func writesTimes() {
        #expect(clockTime(0) == "0:00" && clockTime(65.9) == "1:05" && clockTime(3725) == "1:02:05" && clockTime(5, like: 4000) == "0:00:05" && clockTime(.nan) == "0:00")
    }
}

/// The player itself, without an event loop.
private final class Player {
    let handle = cm_player_create("Test")!
    var last: (time: Double, isRed: Bool, isBlue: Bool)?
    deinit { cm_player_destroy(handle) }
    func load(_ path: String, at: Double = 0, play: Bool) throws { cm_player_load(handle, try MediaFile(path).take(), at, play) }
    var state: cm_state { cm_player_state(handle) }
    func text() -> String { var b = [CChar](repeating: 0, count: 500); cm_player_text(handle, &b, 500); return String(cString: b) }
    func wait(_ seconds: Double = 5, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            look()
            if done() { return true }
            usleep(4000)
        } while Date() < end
        return false
    }
    func look() {
        cm_player_seen(handle)
        var f = cm_frame(), next = 0.0
        guard cm_player_take(handle, &f, &next), let picture = FilmPicture(f) else { return }
        var pixels = [UInt32](repeating: 0, count: Int(f.width * f.height))
        pixels.withUnsafeMutableBufferPointer { picture.read(into: $0.baseAddress!) }
        let image = pixels.withUnsafeBytes { Image(pixels: $0, width: Int(f.width), height: Int(f.height)) }
        let c = image.map { colour($0) } ?? (0, 0, 0)
        last = (f.time, isRed(c), isBlue(c))
    }
}

@Suite(.serialized) struct PlayingTests {
    @Test func showsTheFirstPictureAndStepsFromIt() throws {
        let p = Player()
        try p.load(Films.film, play: false)
        #expect(p.wait { p.last != nil })
        #expect(p.last!.time < 0.01 && p.last!.isRed && !p.state.is_playing)
        cm_player_step(p.handle, true)
        #expect(p.wait { abs(p.last!.time - 0.04) < 0.005 })
        cm_player_step(p.handle, true)
        #expect(p.wait { abs(p.last!.time - 0.08) < 0.005 })
        cm_player_step(p.handle, false)
        #expect(p.wait { abs(p.last!.time - 0.04) < 0.005 })
    }
    @Test func jumps() throws {
        let p = Player()
        try p.load(Films.film, play: false)
        _ = p.wait { p.last != nil }
        for (to, blue) in [(4.0, true), (1.0, false), (5.5, true), (2.5, false)] {
            cm_player_seek(p.handle, to)
            #expect(p.wait { abs(p.last!.time - to) < 0.045 }, "\(to): \(p.last!)")
            #expect(p.last!.isBlue == blue && abs(p.state.position - to) < 0.045)
        }
        // Many at once, as from a mouse: it ends at the last.
        for i in 0..<60 { cm_player_seek(p.handle, Double(i) * 0.09); usleep(2000); p.look() }
        #expect(p.wait { abs(p.last!.time - 5.31) < 0.045 }, "\(p.last!)")
    }
    @Test func playsInTimeToTheEnd() throws {
        let p = Player()
        try p.load(Films.film, at: 3.5, play: true)
        #expect(p.wait { p.state.position > 3.6 })
        let from = p.state.position, began = Date()
        _ = p.wait(1) { false }
        let passed = Date().timeIntervalSince(began), played = p.state.position - from
        #expect(abs(passed - played) < 0.12, "\(played) in \(passed)")
        #expect(abs(p.last!.time - p.state.position) < 0.12, "the picture is at \(p.last!.time), the sound at \(p.state.position)")
        #expect(p.wait { p.state.has_ended })
        #expect(!p.state.is_playing && abs(p.state.position - 6) < 0.15)
        // Playing again begins anew.
        cm_player_play(p.handle, true)
        #expect(p.wait { p.state.position < 1 && p.state.is_playing })
    }
    @Test func playsFaster() throws {
        let p = Player()
        try p.load(Films.film, play: true)
        cm_player_set_rate(p.handle, 2)
        _ = p.wait { p.state.position > 0.5 }
        let from = p.state.position, began = Date()
        _ = p.wait(1) { false }
        let speed = (p.state.position - from) / Date().timeIntervalSince(began)
        #expect(abs(speed - 2) < 0.2, "\(speed)")
    }
    @Test func showsTexts() throws {
        let p = Player()
        try p.load(Films.film, play: false)
        _ = p.wait { p.last != nil }
        let text = MediaFile.tracks(p.state.source!).first { $0.kind == .text }!
        cm_player_choose(p.handle, 115, Int32(text.index))
        cm_player_seek(p.handle, 1.5)
        #expect(p.wait { p.text() == "First line" }, "\(p.text())")
        cm_player_seek(p.handle, 2.5)
        #expect(p.wait { p.text().isEmpty })
        cm_player_seek(p.handle, 3.5)
        #expect(p.wait { p.text() == "Second\nwith another" }, "\(p.text())")
        cm_player_choose(p.handle, 115, -1)
        #expect(p.wait { p.text().isEmpty })
        // From a file of its own, while it is open.
        #expect(cm_source_add_texts(p.state.source, Films.write("late.srt", "1\n00:00:03,000 --> 00:00:04,000\nLate\n"), ""))
        let late = MediaFile.tracks(p.state.source!).last!
        cm_player_choose(p.handle, 115, Int32(late.index))
        #expect(p.wait { p.text() == "Late" }, "\(p.text())")
    }
    @Test func goesOnWithoutAGap() throws {
        let p = Player(), a = Films.tone("a.flac", 1.5), b = Films.tone("b.mp3", 2, ["-ar", "22050"])
        try p.load(a, play: true)
        let first = p.state.source
        cm_player_set_next(p.handle, try MediaFile(b).take())
        let began = Date()
        #expect(p.wait { p.state.source != first })
        let passed = Date().timeIntervalSince(began)
        #expect(passed > 1.3 && passed < 2.2, "\(passed)")
        #expect(p.state.position < 0.3 && p.state.is_playing && !p.state.has_ended)
        #expect(p.wait { p.state.has_ended })
        #expect(abs(Date().timeIntervalSince(began) - 3.5) < 0.8)
    }
    @Test func endsWhileBusy() throws {
        for i in 0..<12 {
            let p = Player()
            try p.load(Films.film, at: Double(i) * 0.4, play: i % 2 == 0)
            if i % 3 == 0 { cm_player_seek(p.handle, 1) }
            usleep(UInt32(i) * 7000)
            p.look()
            if i % 4 == 0 { cm_player_load(p.handle, nil, 0, false); #expect(p.state.source == nil) }
        }
    }
    /// A band lifts what is near it and leaves what is far away.
    @Test func equalizes() {
        func loudness(_ hz: Double, _ bands: [Double], on: Bool = true, preamp: Double = 0) -> Double {
            var samples = (0..<9600).flatMap { i -> [Float] in let v = Float(0.25 * sin(2 * .pi * hz * Double(i) / 48000)); return [v, v] }
            samples.withUnsafeMutableBufferPointer { cm_equalize(on, preamp, bands, $0.baseAddress, 9600) }
            return Double(samples[9600...].map { abs($0) }.max()!)
        }
        let lift = [0, 0, 0, 0, 0, 12, 0, 0, 0, 0.0]
        #expect(abs(loudness(1000, lift) - 0.25 * 3.98) < 0.1)
        #expect(abs(loudness(64, lift) - 0.25) < 0.02 && abs(loudness(1000, lift, on: false) - 0.25) < 0.001)
        #expect(abs(loudness(1000, Array(repeating: 0, count: 10), preamp: -6) - 0.125) < 0.01)
        // Never past the edge, however much it is lifted.
        #expect(loudness(1000, lift, preamp: 12) <= 1)
    }
}
