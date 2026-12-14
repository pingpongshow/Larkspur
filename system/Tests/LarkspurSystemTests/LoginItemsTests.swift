import Foundation
import Testing
@testable import LarkspurSystem

@Suite struct LoginItemsTests {
    private let text = "[Desktop Entry]\nType=Application\nName=Chat\nExec=chat --quiet\n\n[Desktop Action New]\nName=New\nHidden=true\n"
    @Test func reading() throws {
        let item = try #require(LoginItems.read(text, id: "chat")).item
        #expect(item == .init(id: "chat", name: "Chat", isOn: true, command: "chat --quiet"))
        #expect(LoginItems.read(text.replacingOccurrences(of: "Exec", with: "OnlyShowIn=GNOME;\nExec"), id: "a") == nil)
        #expect(LoginItems.read(text.replacingOccurrences(of: "Exec", with: "OnlyShowIn=GNOME;Larkspur;\nExec"), id: "a") != nil)
        #expect(LoginItems.read(text.replacingOccurrences(of: "Exec", with: "NotShowIn=Larkspur;\nExec"), id: "a") == nil)
        #expect(LoginItems.read(text.replacingOccurrences(of: "Exec", with: "X-GNOME-Autostart-enabled=false\nExec"), id: "a")?.item.isOn == false)
        #expect(LoginItems.read("nothing", id: "a") == nil)
    }
    @Test func turning() throws {
        let off = LoginItems.turned(text, on: false), on = LoginItems.turned(off, on: true)
        #expect(LoginItems.read(off, id: "chat")?.item.isOn == false)
        #expect(LoginItems.read(on, id: "chat")?.item.isOn == true)
        #expect(LoginItems.read(off, id: "chat")?.item.command == "chat --quiet")
    }
}
