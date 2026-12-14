import Foundation
import LarkspurMail
import LarkspurPages
import Testing
@testable import Mail

@Suite struct MailAppTests {
    @Test func linksThatLie() {
        #expect(Links.lie("https://evil.example.net/login", "www.bank.com")?.leads == "evil.example.net")
        #expect(Links.lie("https://bank.com.evil.net/", "https://bank.com") != nil)
        #expect(Links.lie("https://bank.com@evil.net/", "bank.com") != nil)
        #expect(Links.lie("https://click.bank.com/x?y", "www.bank.com") == nil)
        #expect(Links.lie("https://example.org/a", "Read more") == nil)
        #expect(Links.lie("https://example.org/report", "report.pdf") == nil)
        #expect(Links.lie("https://other.co.uk/", "shop.co.uk") != nil)
    }
    @Test func linksToAddresses() {
        let d = Mailto.draft("mailto:jane@example.org,bo@example.org?cc=Maya%20%3Cmaya@example.org%3E&subject=Hello%20there&body=One%0D%0ATwo&attach=/etc/passwd")!
        #expect(d.to.map(\.email) == ["jane@example.org", "bo@example.org"])
        #expect(d.cc.map(\.name) == ["Maya"])
        #expect(d.subject == "Hello there")
        #expect(d.text == "One\nTwo")
        #expect(d.files.isEmpty)
        #expect(Mailto.draft("mailto:a@b.org?subject=x%0D%0ABcc:evil@x.org")!.subject == "x Bcc:evil@x.org")
        #expect(Mailto.draft("https://example.org") == nil)
    }
    @Test func addresses() {
        for good in ["a@b.org", "o'neil+x@example.co.uk", "jörg@müller.de"] { #expect(AddressField.isValid(Address(email: good))) }
        for bad in ["", "jane", "jane@", "@x.org", "a b@x.org", "a@b@c", "a@.org", "a@b."] { #expect(!AddressField.isValid(Address(email: bad))) }
    }
    @Test func quotesAreFolded() {
        let a = HTMLParser.parse("<p>Yes!</p><div class='gmail_quote'>On Monday<blockquote>Shall we?</blockquote></div>")
        let had = LetterCard.fold(a)
        #expect(had)
        #expect(a.text.contains("Yes!") && !a.text.contains("Shall we?"))
        let none = LetterCard.fold(HTMLParser.parse("<p>Hello</p><blockquote>A poem</blockquote>"))
        #expect(!none)
    }
    @Test func filesThatRun() {
        for bad in ["setup.sh", "Invoice.PDF.exe", "page.html", "x.desktop", "a.AppImage"] { #expect(Files.isDangerous(bad)) }
        for good in ["a.pdf", "b.png", "c.txt", "d.odt", "noending"] { #expect(!Files.isDangerous(good)) }
    }
}
