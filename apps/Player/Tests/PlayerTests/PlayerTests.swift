import Foundation
@testable import Player
import Testing

@Suite struct PlayerTests {
    @Test func remembersWhereOneStopped() {
        var s = PlayerSettings()
        s.left("/a", at: 100, of: 1000)
        #expect(s.place(of: "/a") == 100 && s.place(of: "/b") == 0)
        s.left("/a", at: 5, of: 1000); #expect(s.places.isEmpty)
        s.left("/a", at: 990, of: 1000); #expect(s.places.isEmpty)
        s.left("/short", at: 60, of: 120); #expect(s.places.isEmpty)
        for i in 0..<250 { s.left("/\(i)", at: 100, of: 1000) }
        #expect(s.places.count == 200 && s.places.last?.path == "/249")
        s.resumes = false
        #expect(s.place(of: "/249") == 0)
    }
    @Test func keepsTheLastFiles() {
        var s = PlayerSettings()
        for i in 0..<20 { s.opened("/\(i)") }
        s.opened("/10")
        #expect(s.recent.count == 15 && s.recent.first == "/10" && s.recent.filter { $0 == "/10" }.count == 1)
    }
    @Test func readsOldAndBrokenSettings() throws {
        let s = try JSONDecoder().decode(PlayerSettings.self, from: Data(#"{"volume": 7, "recent": 3, "countsDown": false}"#.utf8))
        #expect(s.volume == 1 && s.recent.isEmpty && !s.countsDown && s.resumes)
    }
    @Test func takesOnlyAddressesOfTheWeb() {
        #expect(PlayerWindow.address(" https://example.org/a.mp4 ") == "https://example.org/a.mp4")
        for bad in ["", "/home/a.mp4", "file:///etc/passwd", "concat:/a|/b", "https://", "example.org/a.mp4", "rtsp://x/y"] { #expect(PlayerWindow.address(bad) == nil, "\(bad)") }
    }
    @Test func findsTextsOfAFilm() throws {
        let folder = NSTemporaryDirectory() + "player-\(getpid())"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        for f in ["Film.mkv", "Film.srt", "Film.de.vtt", "Film 2.srt", "Film.txt"] { _ = FileManager.default.createFile(atPath: folder + "/" + f, contents: Data()) }
        #expect(PlayerWindow.textFiles(besides: folder + "/Film.mkv") == [folder + "/Film.de.vtt", folder + "/Film.srt"])
        try FileManager.default.removeItem(atPath: folder)
    }
    @Test func cutsWithoutReadingNamesAsOptions() {
        let a = Trimmer.arguments("-i.mp4", from: 1.25, to: 4, into: "/tmp/-o.mp4")
        #expect(a.contains("file:-i.mp4") && a.last == "file:/tmp/-o.mp4" && a[a.firstIndex(of: "-ss")! + 1] == "1.250" && a[a.firstIndex(of: "-t")! + 1] == "2.750")
    }
    @Test func knowsTheLanguageOfTexts() {
        #expect(PlayerWindow.language(of: "/a.b/Film.en.srt") == "en" && PlayerWindow.language(of: "Film.2020.pt-BR.forced.srt") == "pt")
        #expect(PlayerWindow.language(of: "Film.srt") == "" && PlayerWindow.language(of: "en.srt") == "" && PlayerWindow.language(of: "Film.zz9.srt") == "")
        #expect(PlayerWindow.isSame("eng", "en") && !PlayerWindow.isSame("eng", "de") && PlayerWindow.isSame("", "") && !PlayerWindow.isSame("", "en"))
    }
    @Test func exportsNothingLarger() {
        #expect(Exporter.forms(width: 1920, height: 1080, hasSound: true) == [.film(lines: 1080), .film(lines: 720), .film(lines: 480), .sound])
        #expect(Exporter.forms(width: 540, height: 960, hasSound: false) == [.film(lines: 540), .film(lines: 480)])
        #expect(Exporter.forms(width: 0, height: 0, hasSound: true) == [.sound])
        #expect(Exporter.arguments("-x", .sound, into: "/o.m4a").contains("file:-x") && Exporter.Form.sound.name("/a/B.c.mkv") == "B.c.m4a")
        #expect(Exporter.seconds("out_time_us=2500000") == 2.5 && Exporter.seconds("out_time_us=N/A") == nil && Exporter.seconds("frame=3") == nil)
    }
    @Test func turnsAsShown() throws {
        #expect(Exporter.filters(.init()) == [] && Exporter.filters(.init(quarters: 1)) == ["transpose=1"] && Exporter.filters(.init(quarters: 3, flipsAcross: true)) == ["hflip", "transpose=2"])
        let whole = Exporter.arguments("/f.mkv", .whole, .init(quarters: 2), into: "/o.mp4")
        #expect(whole[whole.firstIndex(of: "-vf")! + 1].hasSuffix(",hflip,vflip") && Exporter.Form.whole.name("/a/Walk.mkv").hasSuffix(".mp4"))
        // A picture of a film 64 wide and 32 high, turned, is 32 wide.
        let film = NSTemporaryDirectory() + "turn-\(getpid()).mp4"
        defer { unlink(film) }
        let make = Process()
        make.executableURL = URL(fileURLWithPath: "/usr/bin/ffmpeg")
        make.arguments = ["-y", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=64x32:duration=1", "-pix_fmt", "yuv420p", film]
        try make.run(); make.waitUntilExit()
        let png = try #require(Exporter.picture(film, at: 0.5, .init(quarters: 1)))
        let width = png[16..<20].reduce(0) { $0 << 8 | Int($1) }, height = png[20..<24].reduce(0) { $0 << 8 | Int($1) }
        #expect(width == 32 && height == 64)
    }
    @Test func writesExactTimes() { #expect(TrimBar.exact(65.37) == "1:05.3" && TrimBar.exact(0) == "0:00.0") }
}
