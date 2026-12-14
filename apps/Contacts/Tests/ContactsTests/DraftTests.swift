import Foundation
import LarkspurBooks
import LarkspurSystem
import Testing
@testable import Contacts

struct DraftTests {
    let text = "BEGIN:VCARD\r\nVERSION:3.0\r\nUID:ada\r\nN:Park;Ada;;;\r\nFN:Ada Park\r\nitem1.TEL;TYPE=VOICE;X-OWN=1:+1 555 0100\r\nitem1.X-ABLabel:boat\r\nEMAIL;TYPE=HOME:ada@example.org\r\nX-OTHER:stays\r\nBDAY;X-APPLE-OMIT-YEAR=1604:1604-04-12\r\nEND:VCARD\r\n"
    @Test func nothingChangedNothingWritten() {
        let old = Person.all(in: text)[0]
        var person = old
        let draft = Draft(old)
        draft.apply(to: &person, since: draft)
        #expect(person == old)
    }
    @Test func onlyWhatChangedIsWritten() {
        var person = Person.all(in: text)[0]
        let old = Draft(person)
        var draft = old
        draft.family = "Park-Lee"
        draft.emails[0].value = "ada@example.com"
        draft.phones.append(Person.Way("mobile", "+1 555 0199"))
        draft.apply(to: &person, since: old)
        let out = person.written
        #expect(person.name == "Ada Park-Lee")
        #expect(out.contains("item1.TEL;TYPE=VOICE;X-OWN=1:+1 555 0100") && out.contains("X-OTHER:stays") && out.contains("ada@example.com") && !out.contains("ada@example.org"))
        #expect(person.phones.map(\.label) == ["boat", "mobile"] && person.birthday == Person.Day(month: 4, day: 12))
    }
    @Test func emptyDrafts() {
        var draft = Draft()
        #expect(draft.isEmpty)
        draft.phones = [Person.Way("home", " ")]
        draft.isCompany = true
        #expect(draft.isEmpty)
        draft.company = "Larch & Co"
        #expect(!draft.isEmpty)
    }
    @Test func namesBeforeNumbers() {
        func one(_ given: String, _ family: String) -> Contact { var p = Person(); p.given = given; p.family = family; return Contact("a", given, p, familyFirst: true) }
        #expect([one("", "3M"), one("Zoë", "Adams"), one("Émile", "Zola"), one("Bo", "adams")].sorted(by: Contact.inOrder).map(\.name) == ["Bo adams", "Zoë Adams", "Émile Zola", "3M"])
    }
}

struct FacesTests {
    @Test func picturesAreSquareAndSmall() throws {
        let path = NSTemporaryDirectory() + "/faces-test.png"
        defer { try? FileManager.default.removeItem(atPath: path) }
        // Half of it can be seen through, which a card cannot have.
        let raster = Raster(width: 1600, height: 900) { rows, out in for i in 0..<(rows.count * 1600) { out[i] = i % 2 == 0 ? 0 : 0xFF20_60A0 } }
        try #require(raster.write(to: path, as: .png))
        let square = try #require(Faces.read(path))
        #expect(square.width == 512 && square.height == 512)
        let data = try #require(Faces.packed(square))
        #expect(data.starts(with: [0xFF, 0xD8]) && data.count < 400_000)
        #expect(Faces.read(data)?.width == 512)
        #expect(Faces.read(Data([1, 2, 3, 4, 5, 6, 7, 8, 9])) == nil)
    }
}
