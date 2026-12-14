import Foundation
import Testing
@testable import SoftwareWork

private let list = """
<?xml version="1.0" encoding="UTF-8"?>
<components version="0.8" origin="flatpak">
  <component type="desktop-application"><id>org.example.Paint</id><name>Paint &amp; Draw</name><name xml:lang="de">Malen</name><summary>Draw  a
   picture</summary><project_license>GPL-3.0</project_license>
   <description><p>First, with <em>weight</em> in it.</p><p xml:lang="de">Erstens.</p><ul><li>One</li><li>Two</li></ul><p>Last.</p></description>
   <developer id="x"><name>Somebody</name></developer><url type="bugtracker">https://bugs.example.org</url><url type="homepage">https://example.org</url>
   <categories><category>Graphics</category></categories><keywords><keyword>pencil</keyword></keywords>
   <screenshots><screenshot type="default"><caption>The window</caption><image type="source" width="4000" height="3000">https://x/o.png</image><image type="thumbnail" width="1248" height="900">https://x/1248.png</image><image type="thumbnail" width="624" height="450">https://x/624.png</image></screenshot></screenshots>
   <releases><release timestamp="1796860800" version="2.0"/><release timestamp="1" version="1.0"/></releases>
   <bundle type="flatpak" runtime="r">app/org.example.Paint/x86_64/stable</bundle></component>
  <component type="runtime"><id>org.example.Platform</id><name>Platform</name><bundle>runtime/x/y/z</bundle></component>
  <component type="desktop-application"><id>org.example.Other</id><name>Other</name><summary>Paints too</summary><project_license>LicenseRef-proprietary=https://x</project_license><bundle>app/org.example.Wrong/x86_64/stable</bundle></component>
  <component type="desktop-application"><id>org.example.Chess.desktop</id><name>Chess</name><summary>A game with a paint of wood</summary><project_license>LicenseRef-proprietary</project_license><categories><category>Game</category></categories><bundle>app/org.example.Chess/x86_64/stable</bundle></component>
</components>
"""
private func offers(_ text: String = list) -> [Offer]? {
    let path = NSTemporaryDirectory() + "catalogue-\(UUID().uuidString).xml"
    defer { try? FileManager.default.removeItem(atPath: path) }
    try? text.write(toFile: path, atomically: true, encoding: .utf8)
    return CatalogueReader.read(path)
}

@Suite struct Catalogues {
    @Test func reading() throws {
        let all = try #require(offers())
        // Neither what is no app, nor one whose package has another name.
        #expect(all.map(\.id) == ["org.example.Chess", "org.example.Paint"])
        let paint = all[1]
        #expect(paint.name == "Paint & Draw")
        #expect(paint.summary == "Draw a picture")
        #expect(paint.maker == "Somebody")
        #expect(paint.site == "https://example.org")
        #expect(paint.version == "2.0" && paint.date == 1796860800)
        #expect(paint.text == "First, with weight in it.\n\n•  One\n•  Two\n\nLast.")
        #expect(paint.pictures == [.init(address: "https://x/1248.png", width: 1248, height: 900, caption: "The window")])
        #expect(paint.isOpen && !all[0].isOpen)
        #expect(Shelf.create.holds(paint) && !Shelf.games.holds(paint))
    }
    @Test func damaged() { #expect(offers(String(list.prefix(900))) == nil); #expect(offers("") == nil); #expect(CatalogueReader.read("/nowhere") == nil) }
    @Test func cache() throws {
        let all = try #require(offers()), data = CatalogueCache.write(all, stamp: "5")
        #expect(CatalogueCache.read(data, stamp: "5") == all)
        #expect(CatalogueCache.read(data, stamp: "6") == nil)
        #expect(CatalogueCache.read(data.prefix(data.count / 2), stamp: "5") != all)
        #expect(CatalogueCache.read(Data(), stamp: "5") == nil)
    }
    @Test func finding() throws {
        let all = try #require(offers())
        #expect(Find.offers("paint", in: all).map(\.name) == ["Paint & Draw", "Chess"])
        #expect(Find.offers("PENCIL", in: all).map(\.name) == ["Paint & Draw"])
        #expect(Find.offers("  ", in: all).isEmpty && Find.offers("zzz", in: all).isEmpty)
    }
}
@Suite struct Containers {
    private func rights(_ s: String) -> [String] { Right.all(s.split(separator: "\n").map(String.init)).map(\.text) }
    @Test func little() { #expect(rights("[Application]\nname=x\n[Context]\nsockets=wayland;\n") == ["Sees only files that you open with it"]) }
    @Test func usual() {
        #expect(rights("[Context]\nshared=network;ipc;\nsockets=x11;pulseaudio;\ndevices=all;\nfilesystems=xdg-download;xdg-music:ro;xdg-run/pipewire-0;\n")
            == ["Reads and changes what is in Downloads", "Reads what is in Music", "Uses the network", "Reaches all devices, like the camera and game controllers", "Plays sound, and can use the microphone"])
    }
    @Test func wide() {
        #expect(rights("[Context]\nfilesystems=home:ro;host;\n") == ["Reads and changes all your files"])
        #expect(Right.all(["[Session Bus Policy]", "org.freedesktop.Flatpak=talk"]).first?.isWide == true)
        #expect(rights("[Context]\nfilesystems=!home;\n") == ["Sees only files that you open with it"])
    }
}
