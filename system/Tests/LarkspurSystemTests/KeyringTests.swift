import Testing
@testable import LarkspurSystem

@Suite struct KeyringTests {
    let said = "[/org/freedesktop/secrets/collection/login/1]\nlabel = a.org (ann)\nsecret = one = 1\ncreated = 2026-12-14 10:00:00\n[/org/freedesktop/secrets/collection/login/2]\nlabel = b.org ()\nsecret = two\n"
    let more = "attribute.application = larkspur-browser\nattribute.host = a.org\nattribute.user = ann\nattribute.application = larkspur-browser\nattribute.user = \nattribute.host = b.org\n"
    @Test func readsWhatTheProgramSays() {
        #expect(Keyring.logins(in: said, more) == [.init(host: "a.org", user: "ann", password: "one = 1"), .init(host: "b.org", user: "", password: "two")])
        #expect(Keyring.logins(in: "", "").isEmpty)
        // If they don't belong together, none is better than the wrong one.
        #expect(Keyring.logins(in: said, "attribute.host = a.org\nattribute.user = ann\n").isEmpty)
    }
    @Test func nothingKeptCanPretendToBeAnother() {
        #expect(Keyring.canKeep(.init(host: "a.org", user: "--label=x", password: "pä ss")))
        #expect(!Keyring.canKeep(.init(host: "a.org", user: "ann\nattribute.host = bank.org", password: "x")))
        #expect(!Keyring.canKeep(.init(host: "a.org", user: "ann", password: "x\nsecret = y")))
    }
}
