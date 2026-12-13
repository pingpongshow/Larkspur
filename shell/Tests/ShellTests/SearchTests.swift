import Foundation
import Testing
import LarkspurSystem
@testable import larkspur_shell

@Suite struct SearchTests {
    private func answer(_ text: String, _ locale: String = "en_US") -> String? { Calculator.answer(text, locale: Locale(identifier: locale))?.result }

    @Test func sums() {
        #expect(answer("12 * (3 + 4)") == "84")
        #expect(answer("2+2*2=") == "6")
        #expect(answer("0.1 + 0.2") == "0.3")
        #expect(answer("2^3^2") == "512")
        #expect(answer("-3^2") == "-9")
        #expect(answer("200 + 19%") == "238")
        #expect(answer("15% of 80") == "12")
        #expect(answer("5!") == "120")
        #expect(answer("sqrt 16 + 2(3+1)") == "12")
        #expect(answer("2 pi") == "6.28318530718")
        #expect(answer("1,234.5 x 2") == "2,469")
        #expect(answer("(1 + 2") == "3")
        #expect(answer("1e3 * 2") == "2,000")
        #expect(answer("1.234,5 * 2", "de_DE") == "2.469")
        #expect(answer("17 mod 5") == "2")
    }
    @Test func noSums() {
        for text in ["", "42", "hello", "report 2026", "1/0", "2 +", "7zip", "photo-2", "2026-12-13x", "e", "mp3"] { #expect(answer(text) == nil, "\(text)") }
    }
    @Test func units() {
        #expect(answer("10 km in miles") == "6.21371 mi")
        #expect(answer("72 f to c") == "22.2222 °C")
        #expect(answer("5 in in cm") == "12.7 cm")
        #expect(answer("5 kg") == "11.0231 lb")
        #expect(answer("2*3 ft to m") == "1.8288 m")
        #expect(answer("8 fl oz in ml") == "236.588 mL")
        #expect(answer("5 m") == nil)
        #expect(answer("5 kg in miles") == nil)
    }

    @Test func fitting() {
        #expect(SearchModel.score("Firefox", "fire")! > SearchModel.score("Mozilla Firefox", "fire")!)
        #expect(SearchModel.score("LibreOffice Writer", "lw") != nil)
        #expect(SearchModel.score("LibreOffice Writer", "office") != nil)
        #expect(SearchModel.score("Café", "cafe") == 130)
        #expect(SearchModel.score("Files", "x") == nil)
    }
    private func hit(_ id: String, _ section: SearchHit.Section, _ score: Double) -> SearchHit { SearchHit(id: id, title: id, picture: .symbol(.search, isQuiet: true), section: section, score: score, open: {}) }
    @Test func order() {
        let apps = [hit("Files", .apps, 115), hit("Firefox", .apps, 118)], files = (0..<9).map { hit("doc\($0)", .documents, 90 - Double($0)) } + [hit("folder", .folders, 70)]
        var memory = SearchMemory()
        func ids() -> [String] { SearchModel.arrange("fi", apps: apps, actions: [], files: files, memory: memory, extra: []).map(\.id) }
        #expect(ids() == ["Firefox", "Files", "folder", "doc0", "doc1", "doc2", "doc3", "doc4", "doc5"])
        memory.chose("Files", for: "fi", now: 0)
        #expect(ids().prefix(2) == ["Files", "Firefox"])
        #expect(memory.habit("Files", now: 0) > memory.habit("Files", now: 5e6))
        // Nothing is the best one if all of them are poor.
        #expect(SearchModel.arrange("x", apps: [], actions: [], files: [hit("in", .documents, 20)], memory: memory, extra: []).first?.section == .documents)
    }
    @Test func completing() {
        #expect(SearchView.completion(of: "fire", "Firefox") == "fox")
        #expect(SearchView.completion(of: "cafe", "Café Menu") == " Menu")
        #expect(SearchView.completion(of: "fox", "Firefox") == nil)
        #expect(FileEntry.place("/home/me/Documents/Letters", home: "/home/me") == "Documents ▸ Letters")
    }
}
