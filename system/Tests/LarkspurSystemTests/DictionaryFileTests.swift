import Foundation
import Testing
@testable import LarkspurSystem

struct DictionaryFileTests {
    @Test func reads() throws {
        let home = NSTemporaryDirectory() + UUID().uuidString
        try FileManager.default.createDirectory(atPath: home + "/d", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let text = "about this\nHaus <n>\nhouse\nÄrger\nanger\n"
        try text.write(toFile: home + "/d/freedict-deu-eng.dict", atomically: true, encoding: .utf8)
        try "00-database-info\tA\tL\nHaus\tL\tP\nÄrger\ta\tN\nbroken line\n".write(toFile: home + "/d/freedict-deu-eng.index", atomically: true, encoding: .utf8)
        let all = DictionaryFile.all([home + "/d", home + "/none"], cache: home + "/cache"), one = try #require(all.first)
        #expect(all.count == 1 && one.name == "German – English" && one.entries("haus").isEmpty)
        #expect(one.prepare())
        #expect(one.entries("haus") == ["Haus <n>\nhouse"] && one.entries("arger") == ["Ärger\nanger"] && one.entries("hau").isEmpty)
        #expect(one.words(startingWith: "h") == ["Haus"] && one.words(startingWith: "ä") == ["Ärger"])
    }
    @Test func names() {
        #expect(DictionaryFile.name("moby-thesaurus") == "Moby Thesaurus" && DictionaryFile.name("freedict-eng-fra") == "English – French")
        #expect(DictionaryFile.number("GHAt") == 6 << 18 | 7 << 12 | 0 << 6 | 45 && DictionaryFile.number("a-b") == nil)
    }
}
