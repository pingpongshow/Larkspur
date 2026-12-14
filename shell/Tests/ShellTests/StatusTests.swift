import Foundation
import Testing
import LarkspurKit
@testable import LarkspurSystem
@testable import larkspur_shell

@Suite struct StatusTests {
    @Test func notificationsLoseTheirMarks() {
        func plain(_ s: String) -> String { NoticeText.plain(s, most: 100) }
        #expect(plain("<b>Anna</b> wrote: 2 &lt; 3 &amp;&amp; <i>more</i>") == "Anna wrote: 2 < 3 && more")
        #expect(plain("one<br/>two<p>three</p>four") == "one\ntwothree\nfour")
        #expect(plain("<a href=\"https://example.org/?a=1&amp;b=2\">a link</a>") == "a link")
        // Not everything in such signs is a mark.
        #expect(plain("if a < b and c > d, <-- look") == "if a < b and c > d, <-- look")
        #expect(plain("&#233;&#xe9; &#7; &nothing; &") == "éé &#7; &nothing; &")
        #expect(plain("a\u{7}b\tc\r\nd") == "ab c\nd")
        #expect(plain(String(repeating: "x", count: 5000)).count == 100)
        #expect(plain("<b") == "<b")
        #expect(plain("👩‍👩‍👧 <b>") == "👩‍👩‍👧")
    }

    @Test func picturesThatLieAreRefused() {
        func picture(_ w: Int32, _ h: Int32, _ stride: Int32, _ alpha: Bool, _ channels: Int32, _ count: Int) -> Image? {
            NoticeText.picture(.structure([.int32(w), .int32(h), .int32(stride), .bool(alpha), .int32(8), .int32(channels), .bytes(Data(repeating: 200, count: count))]))
        }
        #expect(picture(2, 2, 8, true, 4, 16) != nil)
        #expect(picture(2, 2, 8, false, 3, 14) != nil)
        #expect(picture(2, 2, 8, true, 4, 15) == nil)
        #expect(picture(2, 2, 4, true, 4, 16) == nil)
        #expect(picture(-2, 2, 8, true, 4, 16) == nil)
        #expect(picture(2, 2, 8, true, 3, 16) == nil)
        #expect(picture(.max, .max, .max, true, 4, 16) == nil)
        #expect(NoticeText.picture(.string("no")) == nil)
        func icon(_ w: Int32, _ h: Int32, _ count: Int) -> BusValue { .array("(iiay)", [.structure([.int32(w), .int32(h), .bytes(Data(repeating: 255, count: count))])]) }
        #expect(TrayIcons.picture(icon(4, 4, 64), pixels: 18)?.width == 4)
        #expect(TrayIcons.picture(icon(4, 4, 63), pixels: 18) == nil)
        #expect(TrayIcons.picture(icon(0, 4, 0), pixels: 18) == nil)
    }

    @Test func timesAreShort() {
        let now = Date()
        #expect(NoticeCard.ago(now.addingTimeInterval(-20), now: now) == "now")
        #expect(NoticeCard.ago(now.addingTimeInterval(-130), now: now) == "2 min ago")
        // The clock was set back meanwhile.
        #expect(NoticeCard.ago(now.addingTimeInterval(500), now: now) == "now")
    }

    @Test func settingsSurviveNonsense() throws {
        let one = try JSONDecoder().decode(NotificationSettings.self, from: Data(#"{"isFocused": "yes", "apps": {"a": "off", "b": "loud"}}"#.utf8))
        #expect(!one.isFocused && one.style(of: "a") == .off && one.style(of: "b") == .banner)
        let two = try JSONDecoder().decode(StatusSettings.self, from: Data(#"{"shown": {"sound": true, "wiFi": false, "control": false}}"#.utf8))
        #expect(two.shows(.sound) && !two.shows(.wiFi) && !two.shows(.bluetooth) && two.shows(.battery) && two.shows(.control) && two.showsPercent)
    }

    @Test func tilesFillTheGrid() {
        func at(_ tiles: (Int, Int)...) -> [String] { ControlGrid.places(tiles.map { .init($0.0, $0.1) }).map { "\($0.column),\($0.row)" } }
        #expect(at((2, 1), (2, 1), (4, 1), (1, 1)) == ["0,0", "2,0", "0,1", "0,2"])
        // A small one goes into the hole that a large one left, and nothing overlaps.
        #expect(at((1, 1), (4, 1), (2, 2), (1, 1)) == ["0,0", "0,1", "0,2", "1,0"])
        let frames = ControlGrid.frames([.init(2, 2), .init(2, 1), .init(1, 1), .init(1, 1)])
        #expect(frames[0] == Rect(0, 0, 140, 140) && frames[3] == Rect(228, 76, 64, 64) && ControlGrid.width == 292)
        #expect(ControlGrid.places([]).isEmpty)
    }

    @Test func recentAppsComeOnce() {
        var recent = RecentApps()
        for id in ["a", "b", "a", "c"] { recent.note(id) }
        #expect(recent.apps == ["c", "a", "b"])
        for i in 0..<40 { recent.note("\(i)") }
        #expect(recent.apps.count == 20 && recent.apps.first == "39")
    }

    @Test func wiFiHasFourSteps() {
        #expect([1, 0.6, 0.3, 0.1].map(WiFiGlyph.bars) == [3, 2, 1, 0])
        #expect(!WiFiPage.isPossible("seven77") && WiFiPage.isPossible("eight888"))
    }
    @Test func keyringInPlainWords() {
        let simple = KeyringWindow.Text.simple
        #expect(simple("An application wants to create a new keyring called 'Default keyring'. Choose the password you want to use for it.").hasPrefix("An app wants to keep"))
        #expect(simple("An application wants access to the keyring 'Work', but it is locked") == "An app needs one of those in “Work”.")
        #expect(simple("An application wants access to the keyring 'Login', but it is locked") == "An app needs one of them.")
        #expect(simple("An application wants access to the keyring “Default keyring”, but it is locked") == "An app needs one of them.")
        #expect(simple("Etwas anderes") == "Etwas anderes")
    }
}
