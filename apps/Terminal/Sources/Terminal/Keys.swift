import CTerminal
import LarkspurKit

/// What keys and the mouse send to programs: the codes of xterm, and those of
/// kitty for programs that ask for them.
enum Keys {
    private static func number(_ m: Modifiers) -> Int {
        1 + (m.contains(.shift) ? 1 : 0) + (m.contains(.option) ? 2 : 0) + (m.contains(.control) ? 4 : 0) + (m.contains(.command) ? 8 : 0)
    }
    enum Phase: Int { case press = 1, again, release }

    /// Nil for keys that mean nothing here. `modes` are those of the engine.
    static func code(_ event: KeyEvent, modes: Int, phase: Phase? = nil) -> String? {
        let phase = phase ?? (event.isRepeat ? .again : .press)
        if modes & Int(LT_MODE_KEYS_DISAMBIGUATE | LT_MODE_KEYS_EVENTS | LT_MODE_KEYS_ALTERNATES | LT_MODE_KEYS_ALL | LT_MODE_KEYS_TEXT) != 0 {
            return modern(event, modes, phase)
        }
        return phase == .release ? nil : usual(event, modes)
    }

    private static func usual(_ event: KeyEvent, _ modes: Int) -> String? {
        let m = event.modifiers, escape = m.contains(.option) ? "\u{1b}" : ""
        switch (event.key, m) {
        // As on a Mac: by words with Option, to the ends of the line with Command.
        case (.left, .option): return "\u{1b}b"
        case (.right, .option): return "\u{1b}f"
        case (.left, .command): return "\u{1}"
        case (.right, .command): return "\u{5}"
        case (.deleteBackward, .command): return "\u{15}"
        case (.deleteForward, .option): return "\u{1b}d"
        default: break
        }
        guard !m.contains(.command) else { return nil }
        if let letter = letter(event.key) {
            if m.isEmpty { return (modes & Int(LT_MODE_APP_CURSOR) != 0 && !isF(event.key) ? "\u{1b}O" : isF(event.key) ? "\u{1b}O" : "\u{1b}[") + letter }
            return "\u{1b}[1;\(number(m))\(letter)"
        }
        if let n = tilde(event.key) { return m.isEmpty ? "\u{1b}[\(n)~" : "\u{1b}[\(n);\(number(m))~" }
        switch event.key {
        case .returnKey: return escape + "\r"
        case .tab: return m.contains(.shift) ? "\u{1b}[Z" : escape + "\t"
        case .escape: return escape + "\u{1b}"
        case .deleteBackward: return escape + (m.contains(.control) ? "\u{8}" : "\u{7f}")
        case .space where m.contains(.control): return escape + "\0"
        case .character(let c) where m.contains(.control): return control(c, shift: m.contains(.shift)).map { escape + $0 }
        default: return event.characters.isEmpty ? nil : escape + event.characters
        }
    }

    private static func isF(_ key: Key) -> Bool { if case .function = key { true } else { false } }
    private static func letter(_ key: Key) -> String? {
        switch key {
        case .up: "A"
        case .down: "B"
        case .right: "C"
        case .left: "D"
        case .home: "H"
        case .end: "F"
        case .function(let n) where n <= 4: ["P", "Q", "R", "S"][n - 1]
        default: nil
        }
    }
    private static func tilde(_ key: Key) -> Int? {
        switch key {
        case .deleteForward: 3
        case .pageUp: 5
        case .pageDown: 6
        case .function(let n) where (5...12).contains(n): [15, 17, 18, 19, 20, 21, 23, 24][n - 5]
        default: nil
        }
    }
    private static func control(_ c: Character, shift: Bool) -> String? {
        guard let value = c.asciiValue else { return nil }
        let code: UInt8? = switch c {
        case "a"..."z": value & 0x1f
        case "[", "\\", "]": value & 0x1f
        case "2", "`": 0
        case "3": 27
        case "4": 28
        case "5": 29
        case "6": 30
        case "7", "-", "/": 31
        case "8": 127
        default: nil
        }
        return code.map { String(UnicodeScalar($0)) } ?? String(c)
    }

    private static func modern(_ event: KeyEvent, _ modes: Int, _ phase: Phase) -> String? {
        let m = event.modifiers, all = modes & Int(LT_MODE_KEYS_ALL) != 0, events = modes & Int(LT_MODE_KEYS_EVENTS) != 0
        if m.contains(.command) { return phase == .release ? nil : usual(event, modes) }
        if phase == .release, !events { return nil }
        let tail = events && phase != .press ? ":\(phase.rawValue)" : "", plain = m.isEmpty && tail.isEmpty
        if let letter = letter(event.key) {
            // F3 would look like the answer to a question about the cursor.
            if event.key == .function(3) { return plain ? "\u{1b}[13~" : "\u{1b}[13;\(number(m))\(tail)~" }
            if plain, modes & Int(LT_MODE_APP_CURSOR) != 0 || isF(event.key) { return "\u{1b}O" + letter }
            return plain ? "\u{1b}[\(letter)" : "\u{1b}[1;\(number(m))\(tail)\(letter)"
        }
        if let n = tilde(event.key) { return plain ? "\u{1b}[\(n)~" : "\u{1b}[\(n);\(number(m))\(tail)~" }
        let code: UInt32
        switch event.key {
        case .escape: code = 27
        case .returnKey, .tab, .deleteBackward:
            code = event.key == .returnKey ? 13 : event.key == .tab ? 9 : 127
            // So that one can still type `reset` after a program has crashed.
            if !all { if phase == .release { return nil }; if m.isEmpty { return usual(event, modes) } }
        case .space: code = 32
        case .character(let c): code = c.unicodeScalars.first!.value
        default:
            // A letter of a layout without any Latin ones.
            guard let scalar = event.characters.unicodeScalars.first else { return nil }
            code = scalar.value
        }
        let isText = !m.contains(.control) && !m.contains(.option) && code != 27 && code != 13 && code != 9 && code != 127
        if isText, !all { return phase == .release || event.characters.isEmpty ? nil : event.characters }
        var out = "\u{1b}[\(code)"
        if modes & Int(LT_MODE_KEYS_ALTERNATES) != 0, m.contains(.shift), let typed = event.characters.unicodeScalars.first?.value, typed != code { out += ":\(typed)" }
        let text = modes & Int(LT_MODE_KEYS_TEXT) != 0 && all && isText && phase != .release ? event.characters.unicodeScalars.map { String($0.value) }.joined(separator: ":") : ""
        if !m.isEmpty || !tail.isEmpty || !text.isEmpty { out += ";\(number(m))\(tail)" }
        if !text.isEmpty { out += ";\(text)" }
        return out + "u"
    }

    // MARK: The mouse

    enum Mouse { case press(Int), release(Int), drag(Int), move, wheel(up: Bool) }
    /// Nil if the program does not want to know. Lines and columns count from 0.
    static func code(_ mouse: Mouse, line: Int, column: Int, _ modifiers: Modifiers, modes: Int) -> [UInt8]? {
        let motion = modes & Int(LT_MODE_MOUSE_MOTION) != 0
        var button: Int, isRelease = false
        switch mouse {
        case .press(let b): button = b
        case .release(let b): (button, isRelease) = (b, true)
        case .drag(let b):
            guard motion || modes & Int(LT_MODE_MOUSE_DRAG) != 0 else { return nil }
            button = b + 32
        case .move:
            guard motion else { return nil }
            button = 35
        case .wheel(let up): button = up ? 64 : 65
        }
        guard motion || modes & Int(LT_MODE_MOUSE_CLICK | LT_MODE_MOUSE_DRAG) != 0 else { return nil }
        let extra = (modifiers.contains(.shift) ? 4 : 0) + (modifiers.contains(.option) ? 8 : 0) + (modifiers.contains(.control) ? 16 : 0)
        if modes & Int(LT_MODE_MOUSE_SGR) != 0 {
            return Array("\u{1b}[<\(button + extra);\(column + 1);\(line + 1)\(isRelease ? "m" : "M")".utf8)
        }
        // The old way does not tell which button it was, nor places far out.
        if isRelease { button = 3 }
        var out: [UInt8] = [0x1b, 0x5b, 0x4d, UInt8(32 + button + extra)]
        for at in [column, line] {
            if modes & Int(LT_MODE_MOUSE_UTF8) != 0 {
                guard at + 33 < 2048 else { return nil }
                out += Array(String(UnicodeScalar(UInt32(at + 33))!).utf8)
            } else {
                guard at + 33 < 256 else { return nil }
                out.append(UInt8(at + 33))
            }
        }
        return out
    }

    /// Text from the clipboard must not be able to press keys.
    static func pasted(_ text: String, modes: Int) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        let clean = String(String.UnicodeScalarView(lines.unicodeScalars.filter { $0 == "\t" || $0 == "\r" || $0.value >= 32 && !(127..<160).contains($0.value) }))
        return modes & Int(LT_MODE_PASTE) != 0 ? "\u{1b}[200~\(clean)\u{1b}[201~" : clean
    }
    /// A file as the shell reads it.
    static func quoted(_ path: String) -> String {
        path.unicodeScalars.map { $0.properties.isAlphabetic || "0123456789_-+=:,./@%".unicodeScalars.contains($0) ? String($0) : $0 == "\n" ? "$'\\n'" : "\\" + String($0) }.joined()
    }
}
