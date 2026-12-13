import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct DesktopEntryTests {
    private func entry(_ command: String) throws -> DesktopEntry {
        try #require(DesktopEntry.parse("[Desktop Entry]\nType=Application\nName=A B\nExec=\(command)\n", id: "test", languages: []))
    }
    @Test func wordsOfACommand() throws {
        #expect(try entry("prog one  two").arguments() == ["prog", "one", "two"])
        #expect(try entry("prog \"one two\" \"\"").arguments() == ["prog", "one two", ""])
        #expect(try entry("sh -c 'echo \"hi there\"; exit'").arguments() == ["sh", "-c", "echo \"hi there\"; exit"])
        #expect(try entry("prog 'open").arguments() == nil)
        #expect(try entry("prog --name=%c %%").arguments() == ["prog", "--name=A B", "%"])
    }
    @Test func filesAndAddresses() throws {
        #expect(try entry("prog %F").arguments(files: ["/a b", "/c"]) == ["prog", "/a b", "/c"])
        #expect(try entry("prog %f").arguments(files: ["/a b", "/c"]) == ["prog", "/a b"])
        #expect(try entry("prog %U").arguments(files: ["/a b", "https://example.org/x?y=1"]) == ["prog", "file:///a%20b", "https://example.org/x?y=1"])
    }
}
