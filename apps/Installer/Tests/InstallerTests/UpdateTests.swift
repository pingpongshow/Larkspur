import Foundation
import Testing
@testable import InstallWork

@Suite struct UpdateTests {
    private func list(_ change: (inout UpdateList) -> Void = { _ in }) -> UpdateList {
        func file(_ role: UpdateList.File.Role, _ name: String) -> UpdateList.File { .init(role: role, name: name, size: 10, sha256: String(repeating: "a1", count: 32)) }
        var out = UpdateList(arch: "arm64", version: "0.1.202612140159", date: "2026-12-14", notes: "New", hash: String(repeating: "0f", count: 32), options: nil,
                             files: [file(.usr, "a.usr.raw"), file(.sums, "a.usr-verity.raw"), file(.linux, "a.linux"), file(.initrd, "a.initrd-0")])
        change(&out)
        return out
    }
    @Test func aGoodListIsTaken() { #expect(list().trouble == nil); #expect(list().size == 40) }
    @Test(arguments: ["../x", "a/b", "", ".hidden", "-o", "a b", "a\n", "ä"]) func namesStayInTheirFolder(_ name: String) {
        #expect(list { $0.files[0].name = name }.trouble != nil)
        #expect(list { $0.version = name }.trouble != nil)
    }
    @Test func nothingIsMissingOrTwice() {
        for n in 0..<4 { #expect(list { $0.files.remove(at: n) }.trouble != nil) }
        for n in 0..<3 { #expect(list { $0.files.append($0.files[n]) }.trouble != nil) }
        #expect(list { $0.hash = "0f" }.trouble != nil)
        #expect(list { $0.files[1].sha256 = "x" }.trouble != nil)
        #expect(list { $0.files[1].size = 0 }.trouble != nil)
        #expect(list { $0.format = 2 }.trouble != nil)
        // It becomes a line of the start menu's entry.
        #expect(list { $0.options = "quiet\nlinux /evil" }.trouble != nil)
    }
    @Test func versionsHaveAnOrder() {
        #expect(UpdateList.isNewer("0.1.202612140159", than: "0.1.202612130000"))
        #expect(UpdateList.isNewer("0.10", than: "0.9.5"))
        #expect(UpdateList.isNewer("1.0.1", than: "1.0"))
        #expect(!UpdateList.isNewer("1.0", than: "1.0.0"))
        #expect(!UpdateList.isNewer("0.1.5", than: "0.1.5"))
        #expect(!UpdateList.isNewer("", than: "0.1"))
    }
    @Test func entriesSayHowOftenTheyWereTried() {
        #expect(Updater.entry("larkspur_0.1.5.conf") == .init(file: "larkspur_0.1.5.conf", version: "0.1.5", left: nil, used: 0))
        #expect(Updater.entry("larkspur_0.1.5+3.conf") == .init(file: "larkspur_0.1.5+3.conf", version: "0.1.5", left: 3, used: 0))
        #expect(Updater.entry("larkspur_0.1.5+0-3.conf") == .init(file: "larkspur_0.1.5+0-3.conf", version: "0.1.5", left: 0, used: 3))
        for name in ["windows.conf", "larkspur_.conf", "larkspur_0.1.5+x.conf", "larkspur_0.1.5+3.conf.new", "larkspur-recovery.conf"] { #expect(Updater.entry(name) == nil) }
    }
    @Test func partitionsAreFoundByTheHash() {
        let ids = Updater.ids("00112233445566778899aabbccddeeff0123456789abcdef0123456789abcdef")
        #expect(ids.system == "00112233-4455-6677-8899-aabbccddeeff")
        #expect(ids.sums == "01234567-89ab-cdef-0123-456789abcdef")
    }
    @Test func onlySafeAddresses() {
        var s = UpdateSettings()
        #expect(s.isSafe)
        for (address, isSafe) in [("https://example.org/larkspur", true), ("file:///media/stick", true), ("http://example.org", false), ("ftp://example.org", false)] { s.address = address; #expect(s.isSafe == isSafe) }
        let old = try? JSONDecoder().decode(UpdateSettings.self, from: Data(#"{"address": "https://a.b"}"#.utf8))
        #expect(old?.checks == true && old?.installs == false && old?.address == "https://a.b")
    }
    @Test func requestsArriveAsTheyWere() throws {
        for r in [UpdateRequest.install(folder: nil), .install(folder: "/media/a b"), .settings(UpdateSettings()), .goBack] { #expect(try JSONDecoder().decode(UpdateRequest.self, from: JSONEncoder().encode(r)) == r) }
    }
    @Test func recoveryRunsInMemory() {
        let text = Work.recoveryText(.init(linux: "", initrds: ["a"]), hash: "ff", version: "0.2")
        #expect(text.hasPrefix("title Larkspur Recovery\n") && text.contains("usrhash=ff root=tmpfs") && text.contains("larkspur.recovery") && text.contains("sort-key larkspur-recovery\n"))
        // It is not one of the versions, also not for the line "default larkspur_*".
        #expect(Updater.entry(Work.recoveryFile) == nil && !Work.recoveryFile.hasPrefix("larkspur_"))
    }
    @Test func onlyPeopleAreListed() {
        let users = Repair.users("root:x:0:0:root:/root:/bin/bash\nsam:x:1000:1000:Sam Miller,,,:/home/sam:/bin/bash\nkim:x:1001:1001::/home/kim:/bin/bash\nnobody:x:65534:65534::/:/bin/false\nbad name:x:1002:1002::/:/x\n")
        #expect(users.map(\.name) == ["sam", "kim"] && users.map(\.fullName) == ["Sam Miller", "kim"])
    }
    @Test func theStartEntryHasItsOwnOptions() {
        let text = Work.entryText(.init(linux: "", initrds: ["a", "b"]), hash: "ff", version: "0.2", options: "rw special")
        #expect(text.contains("options usrhash=ff rw special\n") && text.contains("linux /larkspur/0.2/vmlinuz\n") && text.contains("initrd /larkspur/0.2/initrd-1\ninitrd /larkspur/settings.initrd\n"))
    }
    @Test func versionOfTheStart() {
        func said(_ text: String) -> Data { Data([6, 0, 0, 0] + (text + "\0").utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }) }
        #expect(Updater.version(ofEntry: said("larkspur_9.3.conf")) == "9.3")
        #expect(Updater.version(ofEntry: said("larkspur_0.1.202612141420+2-1.conf")) == "0.1.202612141420")
        #expect(Updater.version(ofEntry: said("larkspur-recovery.conf")) == nil)
        #expect(Updater.version(ofEntry: said("larkspur_../x.conf")) == nil)
        #expect(Updater.version(ofEntry: Data([6, 0])) == nil)
    }
}
