import Foundation
import Testing
@testable import Browser

@Suite struct ShelfTests {
    @Test func historyRemembers() {
        let h = History(":memory:")!, now = Date()
        h.add("https://example.com/a", title: "First", at: now.addingTimeInterval(-100)); h.add("https://example.com/a", title: "", at: now.addingTimeInterval(-50)); h.add("https://me:word@other.org/", title: "Other", at: now)
        h.add("about:blank", title: "no"); h.add("file:///etc/passwd", title: "no")
        #expect(h.recent().map(\.address) == ["https://other.org/", "https://example.com/a"])
        #expect(h.recent()[1] .title == "First" && h.recent()[1].count == 2)
        h.name("https://example.com/a", "Second"); #expect(h.recent("SECOND exam").count == 1)
        #expect(h.recent("100%").isEmpty && h.recent("_").isEmpty)
        #expect(h.often(5).map(\.title) == ["Second"])
        h.forget(last: 70); #expect(h.recent().isEmpty)
    }
    @Test func placesOneGoesToOftenComeFirst() {
        let h = History(":memory:")!, now = Date()
        for _ in 0..<9 { h.add("https://garden.org/", title: "Garden", at: now.addingTimeInterval(-86400)) }
        h.add("https://example.com/about-garden.org", title: "About gardens", at: now); h.add("https://garden.org/x/y", title: "Deep", at: now)
        #expect(h.matches("garden", limit: 3).map(\.address) == ["https://garden.org/", "https://garden.org/x/y", "https://example.com/about-garden.org"])
    }
    @Test func bookmarksMove() {
        let path = NSTemporaryDirectory() + "/marks-\(UUID().uuidString).json"; defer { try? FileManager.default.removeItem(atPath: path) }
        let b = Bookmarks(path), a = Bookmarks.Mark(title: "A", address: "https://a.org/"), f = Bookmarks.Mark.folder("F"), g = Bookmarks.Mark.folder("G")
        b.add(a, to: .favorites); b.add(f, to: .other); b.add(g, to: .folder(f.id)); b.move(a.id, to: .folder(g.id))
        #expect(b.now.favorites.isEmpty && b.has("https://a.org/") && b.folders.map(\.level) == [0, 1])
        b.move(f.id, to: .folder(g.id)); #expect(b.now.other.count == 1)
        b.rename(a.id, "B"); b.readLater("https://c.org/", "", "text"); b.setRead("https://c.org/", true)
        #expect(Bookmarks(path).now == b.now && b.matches("b a.org", limit: 5).count == 1 && b.now.later[0].isRead && b.now.later[0].title == "c.org")
        b.remove(f.id); #expect(!b.has("https://a.org/"))
    }
    @Test func aBrokenFileIsKept() throws {
        let folder = NSTemporaryDirectory() + "/broken-\(UUID().uuidString)"; try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(atPath: folder) }
        try "{ not".write(toFile: folder + "/b.json", atomically: true, encoding: .utf8)
        #expect(Bookmarks(folder + "/b.json").isBroken); #expect(try FileManager.default.contentsOfDirectory(atPath: folder).count == 2)
    }
    @Test func otherBrowsersCanReadThem() {
        let b = Bookmarks(NSTemporaryDirectory() + "/marks-\(UUID().uuidString).json"); 
        b.add(.init(title: "Q & \"A\" <b>", address: "https://a.org/?x=1&y=2"), to: .favorites); b.add(.folder("Work", [.init(title: "In", address: "https://in.org/")]), to: .other)
        let back = Bookmarks.read(html: b.html)
        #expect(back.map(\.title) == ["Favorites", "Work"] && back[0].inside![0].title == "Q & \"A\" <b>" && back[0].inside![0].address == "https://a.org/?x=1&y=2" && back[1].inside!.count == 1)
        #expect(Bookmarks.read(html: "<DL><DT><A HREF=\"javascript:x\">bad</A><A HREF=\"http://ok/\">ok</A>").count == 1)
    }
}
