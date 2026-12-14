import CZlib
import Foundation
import LarkspurPages
import Testing
@testable import Books

/// A ZIP file without any compression, or with it for names that end in “z”.
private func zip(_ files: [(String, String)]) -> Data {
    var out = Data(), list = Data()
    func n(_ v: Int, _ c: Int) -> Data { Data((0..<c).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }) }
    func pack(_ d: Data) -> Data {
        var s = z_stream(), o = Data(count: d.count + 100)
        deflateInit2_(&s, 9, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        d.withUnsafeBytes { f in o.withUnsafeMutableBytes { t in
            s.next_in = UnsafeMutablePointer(mutating: f.bindMemory(to: UInt8.self).baseAddress); s.avail_in = UInt32(f.count)
            s.next_out = t.bindMemory(to: UInt8.self).baseAddress; s.avail_out = UInt32(t.count); deflate(&s, Z_FINISH)
        } }
        let c = o.count - Int(s.avail_out); deflateEnd(&s)
        return o.prefix(c)
    }
    for (name, text) in files {
        let plain = Data(text.utf8), isPacked = text.count > 200, d = isPacked ? pack(plain) : plain, at = out.count, m = isPacked ? 8 : 0
        func add(_ to: inout Data, _ parts: [(Int, Int)]) { for p in parts { to += n(p.0, p.1) } }
        let short = Data(name.utf8)
        add(&out, [(0x04034b50, 4), (20, 2), (0, 2), (m, 2), (0, 8), (d.count, 4), (plain.count, 4), (short.count, 2), (0, 2)])
        out += short; out += d
        add(&list, [(0x02014b50, 4), (20, 2), (20, 2), (0, 2), (m, 2), (0, 8), (d.count, 4), (plain.count, 4), (short.count, 2), (0, 12), (at, 4)])
        list += short
    }
    let start = out.count
    out += list
    for p in [(0x06054b50, 4), (0, 4), (files.count, 2), (files.count, 2), (list.count, 4), (start, 4), (0, 2)] { out += n(p.0, p.1) }
    return out
}
private let container = ("META-INF/container.xml", "<?xml version='1.0'?><container><rootfiles><rootfile full-path='OPS/book.opf'/></rootfiles></container>")
private let files = [("mimetype", "application/epub+zip"), container,
    ("OPS/book.opf", "<package xmlns:dc='x'><metadata><dc:title>A  Book</dc:title><dc:creator>Jane Doe</dc:creator><dc:creator>Ed</dc:creator><dc:description>&lt;p&gt;Good&lt;/p&gt;</dc:description><meta name='cover' content='c'/></metadata><manifest><item id='n' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/><item id='a' href='text/one%201.xhtml' media-type='application/xhtml+xml'/><item id='b' href='text/two.xhtml' media-type='application/xhtml+xml'/><item id='c' href='c.png' media-type='image/png'/></manifest><spine><itemref idref='a'/><itemref idref='b'/><itemref idref='n' linear='no'/></spine></package>"),
    ("OPS/nav.xhtml", "<html><body><nav epub:type='landmarks'><ol><li><a href='x'>No</a></li></ol></nav><nav epub:type='toc'><ol><li><a href='text/one%201.xhtml'>One</a><ol><li><a href='text/one%201.xhtml#s'>Part</a></li></ol></li><li><a href='text/two.xhtml'>Two</a></li></ol></nav></body></html>"),
    ("OPS/text/one 1.xhtml", "<html><body><h1>One</h1><p id='s'>" + String(repeating: "Words of the first part. ", count: 50) + "</p></body></html>"),
    ("OPS/text/two.xhtml", "<html><body><p>Two</p></body></html>"), ("OPS/c.png", "png")]
private func kept(_ d: Data) -> String { let p = NSTemporaryDirectory() + "/books-\(UUID().uuidString).epub"; try! d.write(to: URL(fileURLWithPath: p)); return p }

@Suite struct Books {
    @Test func reads() throws {
        let path = kept(zip(files)), e = try Epub.open(path).get()
        #expect(e.title == "A Book" && e.author == "Jane Doe, Ed" && e.about == "Good" && e.cover == "OPS/c.png")
        #expect(e.chapters.map(\.path) == ["OPS/text/one 1.xhtml", "OPS/text/two.xhtml"])
        #expect(e.contents == [Entry(title: "One", level: 0, chapter: 0, fragment: nil), Entry(title: "Part", level: 1, chapter: 0, fragment: "s"), Entry(title: "Two", level: 0, chapter: 1, fragment: nil)])
        #expect(e.resolve("../text/two.xhtml#x", from: "OPS/text/one 1.xhtml")! == (1, "x") && e.resolve("#s", from: "OPS/text/two.xhtml")! == (1, "s") && e.resolve("https://example.org/", from: "OPS/a") == nil)
        #expect(e.root(0).first("h1")?.text == "One" && e.starts.count == 2 && e.starts[1] > 0.9)
        #expect(Epub.join("OPS/text/a", "../../../../etc/passwd") == "etc/passwd" && e.data("etc/passwd") == nil)
    }
    @Test func refuses() {
        func trouble(_ d: Data) -> Epub.Trouble? { switch Epub.open(kept(d)) { case .failure(let t): t; case .success(let e): e.isLocked ? .protected : nil } }
        #expect(trouble(Data("no".utf8)) == .unreadable && trouble(Data()) == .unreadable && trouble(zip([container])) == .unreadable)
        #expect(trouble(zip(files + [("META-INF/encryption.xml", "<encryption><EncryptedData><CipherData><CipherReference URI='OPS/text/two.xhtml'/></CipherData></EncryptedData></encryption>")])) == .protected)
        #expect(trouble(zip(files + [("META-INF/encryption.xml", "<encryption><EncryptedData><CipherData><CipherReference URI='OPS/f.otf'/></CipherData></EncryptedData></encryption>")])) == nil)
        // Damaged in every way there is.
        let whole = zip(files)
        var seed: UInt64 = 3
        for _ in 0..<400 {
            var d = whole
            for _ in 0..<6 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; d[Int(seed >> 20) % d.count] = UInt8(truncatingIfNeeded: seed >> 50) }
            if let z = Zip(d.prefix(Int(seed >> 12) % 3 == 0 ? d.count / 2 : d.count)) { for n in z.names { _ = z.read(n) } }
        }
    }
    @Test func shelves() {
        func b(_ p: String, _ s: Int, _ t: String = "T") -> Book { Book(path: p, modified: 5, size: s, title: t) }
        #expect(Shelf.moves(from: [b("/a", 1), b("/b", 2)], to: [b("/b", 2), b("/c/a", 1), b("/d", 9)]) == ["/a": "/c/a"])
        #expect(b("/a", 1, "The Éclair").order == "eclair" && b("/a.PDF", 1).isPDF && b("/a", 1).cover != b("/a", 2).cover)
        #expect(LibraryWindow.surname("Jane Austen, Ed Poe") == "austen jane austen, ed poe" && LibraryWindow.surname("Austen, Jane") == "austen, jane" && Place(Place.collection("x").word) == .collection("x"))
        var m = Shelf.Mine()
        m.readings["/a"] = Reading(progress: 0.5); m.collections = [Collection(name: "C", books: ["/a"])]; m.loose = ["/a"]
        m.follow(["/a": "/z"])
        #expect(m.readings["/z"]?.progress == 0.5 && m.collections[0].books == ["/z"] && m.loose == ["/z"])
        #expect(Spot(chapter: 1, offset: 9) < Spot(chapter: 2, offset: 0))
        let s = try? JSONDecoder().decode(BookSettings.self, from: Data("{\"look\":{\"theme\":\"night\",\"font\":\"sans\",\"size\":900,\"spacing\":1.5,\"isJustified\":false,\"columns\":1}}".utf8))
        #expect(s?.look.size == 48 && s?.look.theme == "night" && s?.tile == 150)
    }
}
