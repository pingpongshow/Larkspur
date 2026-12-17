import Foundation
import Testing
import LarkspurKit
import LarkspurSystem
@testable import Photos

private func colour(_ r: Int, _ g: Int, _ b: Int) -> UInt32 { 0xff00_0000 | UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b) }
private func picture(_ w: Int, _ h: Int, _ at: @escaping (Int, Int) -> UInt32) -> Raster { Raster(width: w, height: h) { rows, out in for y in rows { for x in 0..<w { out[y * w + x] = at(x, y) } } } }
private func time(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Double { PictureNotes.clock(y, m, d, h, min, s)! }

@Suite struct PhotoTests {
    @Test func findsTimesInNames() {
        #expect(Photo.clock(named: "IMG_20260814_170321.jpg") == time(2026, 8, 14, 17, 3, 21))
        #expect(Photo.clock(named: "Screenshot 2026-08-14 at 17.03.21.png") == time(2026, 8, 14, 17, 3, 21))
        #expect(Photo.clock(named: "20260814170321.png") == time(2026, 8, 14, 17, 3, 21))
        #expect(Photo.clock(named: "Trip 2026-08-14.jpg") == time(2026, 8, 14))
        #expect(Photo.clock(named: "IMG_1234.jpg") == nil && Photo.clock(named: "99999999.jpg") == nil && Photo.clock(named: "20261399.jpg") == nil)
        #expect(Photo.clock(written: "2026-08-14T17:03:21+0200") == time(2026, 8, 14, 17, 3, 21))
        #expect(PictureNotes.clock(2026, 2, 30) == nil)
    }
    @Test func dividesByTime() {
        Photo.locale = Locale(identifier: "en_US")
        let all = [time(2025, 12, 31, 23), time(2026, 1, 1), time(2026, 1, 1, 9), time(2026, 2, 3)].enumerated().map { Photo(path: "/\($0.offset).jpg", taken: $0.element) }
        #expect(Grouping.days.parts(all).map(\.range) == [0..<1, 1..<3, 3..<4] && Grouping.days.parts(all)[1].title == "Thursday, January 1, 2026")
        #expect(Grouping.months.parts(all).map(\.range) == [0..<1, 1..<3, 3..<4])
        #expect(Grouping.years.parts(all).map(\.range) == [0..<1, 1..<4])
        #expect(Grouping.days.parts([]).isEmpty)
    }
    @Test func followsFilesThatMove() {
        let a = Photo(path: "/a/1.jpg", modified: 5, size: 10, taken: 7, isSure: true), b = Photo(path: "/a/2.jpg", modified: 6, size: 11, taken: 8, isSure: true)
        var a2 = a; a2.path = "/b/1.jpg"
        let moves = Library.moves(from: [a, b], to: [a2])
        #expect(moves == ["/a/1.jpg": "/b/1.jpg"])
        var mine = Library.Mine()
        (mine.albums, mine.loved, mine.hidden) = ([Album(id: "x", name: "X", photos: ["/a/2.jpg", "/a/1.jpg"])], ["/a/1.jpg"], ["/a/1.jpg"])
        var notes = Library.Notes(); notes.title = "Lake"
        mine.notes["/a/1.jpg"] = notes
        mine.follow(moves)
        #expect(mine.loved == ["/b/1.jpg"] && mine.albums[0].photos == ["/a/2.jpg", "/b/1.jpg"])
        #expect(mine.hidden == ["/b/1.jpg"] && mine.notes["/b/1.jpg"]?.title == "Lake" && mine.notes["/a/1.jpg"] == nil)
    }
    @Test func counts() {
        #expect(count([Photo(path: "/a.jpg"), Photo(path: "/b.mp4"), Photo(path: "/c.mp4")]) == "1 photo, 2 videos")
    }
}

@Suite struct LookTests {
    @Test func turnsTheFrameWithThePhoto() {
        var l = Look(); l.crop = Rect(0.1, 0.2, 0.3, 0.4)
        l.turn(.right)
        #expect(abs(l.x - 0.4) < 1e-9 && abs(l.y - 0.1) < 1e-9 && abs(l.width - 0.4) < 1e-9 && abs(l.height - 0.3) < 1e-9 && l.quarters == 1)
        l.turn(.left); l.turn(.mirrored)
        #expect(abs(l.x - 0.6) < 1e-9 && abs(l.y - 0.2) < 1e-9 && l.quarters == 0 && l.isFlipped)
        l.turn(.mirrored)
        #expect(l.quarters == 0 && !l.isFlipped && abs(l.x - 0.1) < 1e-9)
    }
    /// What is in the frame stays in it, however it is turned afterwards.
    @Test func turningKeepsWhatIsChosen() {
        let r = picture(40, 20) { x, y in colour(x * 6, y * 12, 0) }
        var l = Look(); l.crop = Rect(0.5, 0.25, 0.25, 0.5)
        let cut = Render.make(r, l)
        #expect(cut.width == 10 && cut.height == 10 && cut.pixels[0] == colour(120, 60, 0))
        l.turn(.right)
        let turned = Render.make(r, l), same = cut.turned(.right)
        #expect(turned.width == 10 && turned.height == 10 && (0..<100).allSatisfy { turned.pixels[$0] == same.pixels[$0] })
        l.turn(.mirrored)
        let flipped = Render.make(r, l), also = same.turned(.mirrored)
        #expect((0..<100).allSatisfy { flipped.pixels[$0] == also.pixels[$0] })
    }
    @Test func straightensWithoutEmptyCorners() {
        let r = picture(300, 200) { x, y in x < 150 ? colour(200, 40, 40) : colour(40, 40, 200) }
        var l = Look(); l.angle = 10
        let out = Render.make(r, l), all = Render.make(r, l, cuts: false)
        #expect(out.isOpaque && all.width == 300 && all.height == 200)
        #expect(out.width < 300 && out.width > 200 && abs(Double(out.width) / Double(out.height) - 1.5) < 0.02)
        // To the right: what was up in the middle is now right of it.
        let top = (0..<all.width).first { all.pixels[$0] & 255 > 120 }!, bottom = (0..<all.width).first { all.pixels[199 * 300 + $0] & 255 > 120 }!
        #expect(top > 155 && bottom < 145)
    }
    @Test func curvesKeepTheirEndsAndOrder() {
        for t in Filter.allCases.map(\.tone) + [Tone(light: 1), Tone(light: -1), Tone(shadows: 1), Tone(shadows: -1), Tone(highlights: 1), Tone(highlights: -1), Tone(contrast: 1)] {
            let v = (0...255).map { Render.curve(Double($0) / 255, t) }
            #expect(zip(v, v.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 }, "\(t)")
            if t.fade == 0, t.contrast >= 0 { #expect(v[0] == 0 && abs(v[255] - 1) < 1e-9) }
        }
    }
    @Test func changesColours() {
        let r = picture(4, 1) { x, _ in [colour(200, 100, 50), colour(128, 128, 128), 0, 0x8040_2010][x] }
        let grey = Render.coloured(r, [Tone(colour: -1)]), same = Render.coloured(r, [Tone()]), warm = Render.coloured(r, [Tone(warmth: 1)])
        let p = grey.pixels[0]
        #expect(p >> 16 & 255 == p & 255 && p & 255 == 118)
        #expect(same === r && grey.pixels[2] == 0 && grey.pixels[3] >> 24 == 0x80)
        #expect(warm.pixels[1] >> 16 & 255 > 140 && warm.pixels[1] & 255 < 110)
    }
    @Test func improvesDarkPhotos() {
        let dark = Render.better(picture(100, 100) { x, _ in colour(x / 2, x / 2, x / 3) }), fine = Render.better(picture(256, 100) { x, _ in colour(x, x, x) })
        #expect(dark.light > 0.2 && dark.contrast > 0.2)
        #expect(abs(fine.light) < 0.1 && fine.colour == 0)
    }
    /// What earlier versions saved is still read, and the Mac's filters are there.
    @Test func readsWhatWasSavedBefore() throws {
        let old = #"{"tone":{"light":0.2,"contrast":0,"highlights":0,"shadows":0,"colour":0,"warmth":0,"tint":0,"fade":0},"filter":"warm","quarters":1,"isFlipped":false,"angle":0,"x":0,"y":0,"width":1,"height":1}"#
        let look = try JSONDecoder().decode(Look.self, from: Data(old.utf8))
        #expect(look.filter == .warm && look.quarters == 1 && look.detail == Detail() && look.tone.light == 0.2)
        let mine = try JSONDecoder().decode(Library.Mine.self, from: Data(#"{"albums":[],"loved":["/a.jpg"],"edits":{}}"#.utf8))
        #expect(mine.loved == ["/a.jpg"] && mine.hidden.isEmpty && mine.notes.isEmpty && mine.smart.isEmpty)
        #expect(Filter.shown.count == 10 && Filter.shown.map(\.title).contains("Silvertone") && !Filter.shown.contains(.soft))
    }
    @Test func vignetteAndSharpness() {
        let flat = picture(200, 100) { _, _ in colour(180, 180, 180) }
        let dark = Render.detailed(flat, { var d = Detail(); d.vignette = 1; return d }())
        #expect(dark.pixels[50 * 200 + 100] & 255 > 175 && dark.pixels[0] & 255 < 100)
        let light = Render.detailed(flat, { var d = Detail(); d.vignette = -1; return d }())
        #expect(light.pixels[0] & 255 > 180)
        // An edge gets steeper when sharpened, and flat places stay as they were.
        let edge = picture(40, 4) { x, _ in x < 20 ? colour(80, 80, 80) : colour(160, 160, 160) }
        let sharp = Render.detailed(edge, { var d = Detail(); d.sharpen = 1; return d }())
        #expect(sharp.pixels[19] & 255 < 80 && sharp.pixels[20] & 255 > 160 && sharp.pixels[5] & 255 == 80)
        let blur = Render.blurred(edge, 2)
        #expect(blur.pixels[5] & 255 == 80 && blur.pixels[19] & 255 > 80 && blur.pixels[19] & 255 < 160)
    }
    @Test func smartAlbumDays() {
        #expect(SmartAlbum.day("2026-12-16") == time(2026, 12, 16) && SmartAlbum.dayText(time(2026, 12, 16, 15)) == "2026-12-16" && SmartAlbum.day("soon") == nil)
        #expect(SmartAlbum.Test.choices(for: .kind) == [.isPhoto, .isVideo, .isScreenshot] && SmartAlbum.Test.choices(for: .date).allSatisfy { $0.wantsDays || $0.wantsDate })
    }
    @Test func findsDuplicates() throws {
        let folder = NSTemporaryDirectory() + "photos-twins-\(getpid())"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        for (name, text) in [("a", "same"), ("b", "same"), ("c", "diff"), ("d", "other text")] { try Data(text.utf8).write(to: URL(fileURLWithPath: "\(folder)/\(name).jpg")) }
        let photos = ["a", "b", "c", "d"].map { n -> Photo in var p = Photo(path: "\(folder)/\(n).jpg"); p.size = (try? FileManager.default.attributesOfItem(atPath: p.path)[.size] as? Int) ?? 0; return p }
        #expect(Duplicates.find(photos).map { $0.map { ($0 as NSString).lastPathComponent }.sorted() } == [["a.jpg", "b.jpg"]])
    }
}
