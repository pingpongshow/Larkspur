import Foundation
import Testing
@testable import Browser

@Suite struct AddressTests {
    @Test(arguments: [
        ("larkspur.org", "https://larkspur.org"), ("www.example.com/a b?c=d", "https://www.example.com/a%20b?c=d"), ("  https://example.com ", "https://example.com"),
        ("http://example.com:8080/x", "http://example.com:8080/x"), ("localhost:3000", "http://localhost:3000"), ("192.168.1.1", "http://192.168.1.1"), ("printer.local", "http://printer.local"),
        ("[::1]:8080/a", "http://[::1]:8080/a"), ("example.com:443/x", "https://example.com:443/x"), ("münchen.de", "https://münchen.de"), ("about:blank", "about:blank"), ("8.8.8.8", "https://8.8.8.8"),
        ("user:word@example.com", "https://user:word@example.com"),
    ]) func addresses(_ text: String, _ address: String) { #expect(Address.meaning(of: text) == .address(address)) }

    @Test(arguments: ["weather tomorrow", "larkspur", "3.5", "what is 2.5 / 7", "someone@example.com", "javascript:alert(1)", "C++", "node.js tutorial", "a..b", "10.0.0.300", "example.com:99999", "e.g.", "?", "file.1"])
    func searches(_ text: String) { #expect(Address.meaning(of: text) == .search(text)) }

    @Test func nothing() { #expect(Address.meaning(of: "  ") == .nothing) }
    @Test func shown() {
        #expect(Address.short("https://www.example.com/a/b?c") == "example.com")
        #expect(Address.short("https://www.com/") == "www.com")
        #expect(Address.short("http://localhost:3000/x") == "localhost:3000")
        #expect(Address.short("file:///home/a/Note.html") == "Note.html")
        #expect(Address.long("https://example.com/") == "https://example.com")
        #expect(Address.long("https://example.com/a/") == "https://example.com/a/")
    }
    @Test func words() { #expect(Address.fill("https://a.b/?q=%@", "a&b=ü c") == "https://a.b/?q=a%26b%3D%C3%BC%20c") }
}

@Suite struct SuggestionTests {
    private let places = [Suggestion(kind: .history, title: "Garden", detail: "", value: "https://www.garden.org/"), Suggestion(kind: .bookmark, title: "News", detail: "", value: "https://news.example/today")]
    @Test func theRestOfAnAddress() {
        #expect(Suggestion.completion("gar", places) == "garden.org"); #expect(Suggestion.completion("Gar", places) == "Garden.org")
        #expect(Suggestion.completion("news.example/t", places) == "news.example/today")
        #expect(Suggestion.completion("xyz", places) == nil && Suggestion.completion("gar den", places) == nil && Suggestion.completion("", places) == nil)
    }
    @Test func theOrder() {
        let all = Suggestion.order("gar", local: places, engine: "E", searches: ["gar", "garlic", "garage"])
        #expect(all.map(\.title) == ["Garden", "gar", "garlic", "garage", "News"])
        #expect(Suggestion.order("example.com", local: [], engine: "E", searches: []).map(\.kind) == [.address])
    }
    @Test func whatEnginesAnswer() {
        #expect(Suggestion.read(Data(#"["q",["a","b",3,""],{"x":1}]"#.utf8)) == ["a", "b"])
        #expect(Suggestion.read(Data("<html>".utf8)).isEmpty && Suggestion.read(Data("[]".utf8)).isEmpty)
    }
}
