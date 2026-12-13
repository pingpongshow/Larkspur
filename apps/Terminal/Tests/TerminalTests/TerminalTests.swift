import CTerminal
import Foundation
import Testing
@testable import LarkspurKit
@testable import Terminal

private func key(_ key: Key, _ modifiers: Modifiers = [], _ characters: String = "") -> KeyEvent { KeyEvent(key: key, modifiers: modifiers, characters: characters, isRepeat: false) }

@Suite struct KeysTests {
    @Test func usualKeys() {
        func code(_ k: Key, _ m: Modifiers = [], _ text: String = "", modes: Int = 0) -> String? { Keys.code(key(k, m, text), modes: modes) }
        #expect(code(.character("a"), [], "a") == "a")
        #expect(code(.character("a"), .shift, "A") == "A")
        #expect(code(.character("c"), .control) == "\u{3}")
        #expect(code(.character("["), .control) == "\u{1b}")
        #expect(code(.space, .control) == "\0")
        #expect(code(.character("b"), .option, "b") == "\u{1b}b")
        #expect(code(.returnKey) == "\r" && code(.tab, .shift) == "\u{1b}[Z" && code(.deleteBackward) == "\u{7f}")
        #expect(code(.up) == "\u{1b}[A" && code(.up, modes: Int(LT_MODE_APP_CURSOR)) == "\u{1b}OA")
        #expect(code(.up, .shift, modes: Int(LT_MODE_APP_CURSOR)) == "\u{1b}[1;2A")
        #expect(code(.function(1)) == "\u{1b}OP" && code(.function(5)) == "\u{1b}[15~" && code(.function(12), .control) == "\u{1b}[24;5~")
        #expect(code(.left, .option) == "\u{1b}b" && code(.right, .command) == "\u{5}")
        #expect(code(.character("q"), .command, "q") == nil)
        #expect(Keys.code(key(.character("a"), [], "a"), modes: 0, phase: .release) == nil)
    }

    @Test func kittyKeys() {
        let some = Int(LT_MODE_KEYS_DISAMBIGUATE), events = some | Int(LT_MODE_KEYS_EVENTS), all = some | Int(LT_MODE_KEYS_ALL)
        #expect(Keys.code(key(.escape), modes: some) == "\u{1b}[27u")
        #expect(Keys.code(key(.character("i"), .control), modes: some) == "\u{1b}[105;5u")
        #expect(Keys.code(key(.character("a"), [], "a"), modes: some) == "a")
        #expect(Keys.code(key(.returnKey), modes: some) == "\r" && Keys.code(key(.returnKey), modes: all) == "\u{1b}[13u")
        #expect(Keys.code(key(.up), modes: events, phase: .release) == "\u{1b}[1;1:3A")
        #expect(Keys.code(key(.character("a"), .shift, "A"), modes: all | Int(LT_MODE_KEYS_ALTERNATES)) == "\u{1b}[97:65;2u")
        #expect(Keys.code(key(.character("a"), .shift, "A"), modes: all | Int(LT_MODE_KEYS_TEXT)) == "\u{1b}[97;2;65u")
    }

    @Test func mouse() {
        let sgr = Int(LT_MODE_MOUSE_CLICK | LT_MODE_MOUSE_SGR)
        #expect(Keys.code(.press(0), line: 4, column: 9, [], modes: sgr) == Array("\u{1b}[<0;10;5M".utf8))
        #expect(Keys.code(.release(0), line: 4, column: 9, [], modes: sgr) == Array("\u{1b}[<0;10;5m".utf8))
        #expect(Keys.code(.drag(0), line: 4, column: 9, [], modes: sgr) == nil)
        #expect(Keys.code(.wheel(up: true), line: 0, column: 0, .control, modes: sgr) == Array("\u{1b}[<80;1;1M".utf8))
        #expect(Keys.code(.press(0), line: 0, column: 0, [], modes: Int(LT_MODE_MOUSE_CLICK)) == [27, 91, 77, 32, 33, 33])
        #expect(Keys.code(.press(0), line: 0, column: 300, [], modes: Int(LT_MODE_MOUSE_CLICK)) == nil)
        #expect(Keys.code(.press(0), line: 0, column: 0, [], modes: 0) == nil)
    }

    @Test func pasting() {
        #expect(Keys.pasted("a\nb\r\nc", modes: 0) == "a\rb\rc")
        // Nothing in it can end the paste and press keys after it.
        #expect(Keys.pasted("x\u{1b}[201~rm\n", modes: Int(LT_MODE_PASTE)) == "\u{1b}[200~x[201~rm\r\u{1b}[201~")
        #expect(Keys.quoted("/a b/it's(1).txt") == "/a\\ b/it\\'s\\(1\\).txt")
        #expect(Keys.quoted("/ä/é") == "/ä/é")
    }
}

@Suite struct OtherTests {
    @Test func requests() {
        #expect(Request(["--folder", "/tmp"]).folders == ["/tmp"] && Request(["--working-directory=/usr"]).folders == ["/usr"])
        #expect(Request(["-e", "vim", "-R", "a b"]).command == ["vim", "-R", "a b"])
        #expect(Request(["-e", "echo a | cat"]).command == ["/bin/sh", "-c", "echo a | cat"])
        #expect(Request(["--background"]).inBackground && Request(["--new-window"]).opensWindow)
    }

    @Test func settingsKeepWhatTheyCan() throws {
        let some = try JSONDecoder().decode(TerminalSettings.self, from: Data(#"{"theme": "Ocean", "size": 900, "cursor": "star", "columns": 1}"#.utf8))
        #expect(some.theme == "Ocean" && some.size == 40 && some.cursor == .block && some.columns == 20)
    }

    /// Text can be told from what it is written on, in all colours.
    @Test func themesCanBeRead() {
        func light(_ c: UInt32) -> Double {
            let parts = [c >> 16 & 255, c >> 8 & 255, c & 255].map { v -> Double in let x = Double(v) / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        func contrast(_ a: UInt32, _ b: UInt32) -> Double { let (x, y) = (light(a), light(b)); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
        for theme in ColorTheme.all + [.dark] {
            #expect(theme.colors.count == 16)
            #expect(contrast(theme.text, theme.background) >= 7, "\(theme.name)")
            #expect(contrast(theme.text, theme.selection) >= 4.5, "\(theme.name) selected")
            for i in 1...6 { #expect(contrast(theme.colors[i], theme.background) >= 4.5, "\(theme.name) colour \(i): \(contrast(theme.colors[i], theme.background))") }
        }
    }

    @Test func engineRunsPrograms() {
        let engine = Engine(columns: 40, lines: 5, history: 100)
        #expect(engine.start("/bin/sh", name: "sh", arguments: ["-c", "echo ready; read x; echo got $x"], environment: [:], folder: "/") == nil)
        engine.write("hello\r")
        let end = Date() + 5
        while engine.read() != .ended, Date() < end { usleep(2000) }
        #expect((0..<3).map(engine.text) .contains("got hello"))
        #expect(engine.start("/no/such", name: "x", environment: [:], folder: "/") != nil)
    }
}
