import Foundation
import Testing
@testable import Dictionary

struct DictionaryTests {
    @Test func addresses() {
        #expect(word(ofAddress: "dict:ice%20cream") == "ice cream" && word(ofAddress: "dict:///word") == "word")
        #expect(word(ofAddress: "dict://dict.org/d:shortcake:wn") == "shortcake" && word(ofAddress: "DICT:caf%C3%A9") == "café")
        #expect(word(ofAddress: "dict:") == nil && word(ofAddress: "https://a.b") == nil)
    }
    @Test func recent() {
        var settings = DictionarySettings()
        for i in 0..<50 { settings.saw("w\(i)") }
        settings.saw("w20")
        #expect(settings.recent.count == 40 && settings.recent.prefix(2) == ["w20", "w49"] && settings.recent.filter { $0 == "w20" }.count == 1)
    }
    @Test func adding() throws {
        let home = NSTemporaryDirectory() + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: home) }
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try "x".write(toFile: home + "/a.index", atomically: true, encoding: .utf8)
        #expect(MainMenu.install(home + "/a.index", into: home + "/to") != nil)
        try "y".write(toFile: home + "/a.dict", atomically: true, encoding: .utf8)
        #expect(MainMenu.install(home + "/a.index", into: home + "/to") == nil && FileManager.default.fileExists(atPath: home + "/to/a.dict"))
    }
}
