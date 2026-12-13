import Foundation
@_spi(Shell) import LarkspurKit
@testable import LarkspurSystem
import Testing
@testable import larkspur_shell

@Suite struct KeyboardTests {
    @Test func shortcutsAsText() {
        let all: [(String, Shortcut)] = [
            ("cmd+`", Shortcut("`")), ("ctrl+f3", Shortcut(.function(3), .control)), ("option+shift+cmd+pageUp", Shortcut(.pageUp, [.command, .option, .shift])),
            ("cmd++", Shortcut("+")), ("+", Shortcut("+", [])), ("f12", Shortcut(.function(12), [])), ("f", Shortcut("f", [])),
        ]
        for (text, shortcut) in all {
            #expect(shortcut.text == text)
            #expect(Shortcut(text: text) == shortcut)
        }
        for bad in ["", "hyper+a", "cmd+nokey", "f13", "cmd+f0"] { #expect(Shortcut(text: bad) == nil, "\(bad)") }
        #expect(Shortcut.describe("shift+end deleteForward") == "⇧↘  ⌦")
        #expect(Shortcut.describe("") == "Nothing")
    }

    @Test func oneShortcutDoesOneThing() {
        var s = KeyboardSettings()
        s.set(Shortcut(.function(3), .control), for: .menuBar)
        #expect(s.shortcut(for: .menuBar) == Shortcut(.function(3), .control))
        #expect(s.shortcut(for: .dock) == nil && s.system == ["menuBar": "ctrl+f3", "dock": ""])
        s.set(KeyboardSettings.Action.dock.usual, for: .dock)
        #expect(s.system == ["menuBar": ""])
        s.set(KeyboardSettings.Action.menuBar.usual, for: .menuBar)
        #expect(s == KeyboardSettings())
    }

    @Test func onlyChangesAreKept() {
        var s = KeyboardSettings()
        s.set(.option, for: .command); s.set(.command, for: .option)
        #expect(s.hasSwappedCommand && s.modifiers.count == 2)
        s.set(.command, for: .command); s.set(.option, for: .option)
        s.change("foot") { $0.keys["cmd+k"] = "f5" }
        s.change("foot") { $0.keys = [:] }
        #expect(s == KeyboardSettings())
    }

    @Test func aFileWithMistakesIsReadAsFarAsPossible() throws {
        let text = #"{"modifiers": 3, "controlEdits": false, "apps": [{"id": "foot", "style": 7, "keys": {"cmd+k": "f5"}}], "later": {}}"#
        let s = try JSONDecoder().decode(KeyboardSettings.self, from: Data(text.utf8))
        #expect(!s.controlEdits && s.modifiers.isEmpty && s.app("foot").keys == ["cmd+k": "f5"])
    }

    @Test func menusShowTheUsersShortcuts() {
        var s = KeyboardSettings()
        s.change("org.gnome.TextEditor") { $0.keys = ["cmd+e": "ctrl+shift+s", "cmd+o": "f5"] }
        s.change(KeyboardSettings.App.all) { $0.keys = ["cmd+e": "f1", "cmd+u": "ctrl+q"] }
        let rules = s.rules(for: "org.gnome.TextEditor.desktop")
        #expect(MenuText.shortcut(["Control", "Shift", "S"], rules) == Shortcut("e"))
        #expect(MenuText.shortcut(["Control", "Q"], rules) == Shortcut("u"))
        #expect(MenuText.shortcut(["Control", "O"], rules) == nil)
        #expect(MenuText.shortcut(["F1"], rules) == Shortcut(.function(1), []))
        #expect(s.rules(for: "foot").count == 2 && s.rules(for: "").count == 2)
    }
}
