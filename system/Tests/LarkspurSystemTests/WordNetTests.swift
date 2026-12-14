import Foundation
import Testing
@testable import LarkspurSystem

/// With the real files, as their quirks are what can go wrong.
@Suite(.enabled(if: WordNet().isThere)) struct WordNetTests {
    private let words = WordNet()
    @Test func meanings() throws {
        let lavender = words.entries("Lavender")
        #expect(lavender.map(\.kind) == [.noun, .adj] || lavender.map(\.kind) == [.adj, .noun])
        #expect(try #require(lavender.first { $0.kind == .noun }).senses.count == 2)
        let able = try #require(words.entries("able").first).senses[0]
        #expect(able.definition == "(usually followed by ‘to’) having the necessary means or skill or know-how or authority to do something")
        #expect(able.examples.first == "able to swim" && able.examples.count == 4 && able.others[.opposite] == ["unable"])
    }
    @Test func order() {
        #expect(words.entries("run").map(\.kind) == [.verb, .noun])
        #expect(words.entries("run")[0].senses.count == 41)
        #expect(words.entries("good")[0].kind == .adj)
    }
    @Test func forms() {
        #expect(words.entries("geese").map(\.word) == ["goose"])
        #expect(words.entries("stopped").contains { $0.word == "stop" && $0.kind == .verb })
        #expect(words.entries("running").contains { $0.word == "run" })
        #expect(words.entries("cities").map(\.word) == ["city"])
        #expect(words.entries("qwxz").isEmpty && words.entries(" ").isEmpty)
    }
    @Test func names() {
        #expect(words.entries("paris").first?.word == "Paris")
        #expect(words.entries("united  states").first?.senses.first?.synonyms.contains("United States of America") == true)
        #expect(words.entries("galore").first?.word == "galore")
    }
    @Test func lists() {
        let found = words.words(startingWith: "laven")
        #expect(found.first == "lavender" && found.allSatisfy { $0.hasPrefix("laven") } && found.count < 10)
        #expect(words.words(startingWith: "a").count == 300 && words.words(startingWith: "zzzz").isEmpty)
        #expect(words.near("lavendar").contains("lavender") && words.near("freind").first == "friend")
        #expect(words.knows("ice cream") && !words.knows("ice crem"))
    }
    @Test func glosses() {
        #expect(WordNet.parts("a thing; with more; \"one\"; \"two; three\"") == ("a thing; with more", ["one", "two; three"]))
        #expect(WordNet.parts("only this  ") == ("only this", []))
    }
}
