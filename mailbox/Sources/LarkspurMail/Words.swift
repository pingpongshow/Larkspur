import Foundation
import LarkspurPages

/// Words in the head of a message, which can only hold ASCII (RFC 2047 and 2231).
public enum HeadWords {
    public static func decode(_ text: String) -> String {
        guard text.contains("=?") else { return text }
        var out = "", rest = Substring(text), pending: (charset: String, data: Data)?, gap = ""
        func flush() { if let p = pending { out += Charset.decode(p.data, hint: p.charset, looksInside: false); pending = nil } }
        while let start = rest.range(of: "=?") {
            let before = rest[..<start.lowerBound]
            let parts = rest[start.upperBound...].split(separator: "?", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, parts[1].count == 1, parts[3].first == "=", !parts[0].isEmpty, let data = word(parts[1].lowercased(), parts[2]) else {
                flush(); out += gap + before + "=?"; gap = ""; rest = rest[start.upperBound...]; continue
            }
            // Space between two such words is only there to part them.
            if pending != nil, before.allSatisfy(\.isWhitespace) {} else { flush(); out += gap + before }
            gap = ""
            let charset = String(parts[0].split(separator: "*").first ?? "")
            // A letter may be cut in two between words.
            if let p = pending, p.charset.lowercased() == charset.lowercased() { pending = (p.charset, p.data + data) } else { flush(); pending = (charset, data) }
            rest = parts[3].dropFirst()
        }
        flush()
        return out + rest
    }
    private static func word(_ kind: String, _ text: Substring) -> Data? {
        switch kind {
        case "b": return Coding.base64(Array(text.utf8))
        case "q": return Coding.quoted(Array(text.utf8), isHead: true)
        default: return nil
        }
    }
    /// The other way round, in pieces of a length that every server takes.
    public static func encode(_ text: String) -> String {
        let text = String(text.map { $0.isNewline ? " " : $0 })
        if text.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }), !text.contains("=?") { return text }
        var out: [String] = [], piece = ""
        for c in text {
            if (piece + String(c)).utf8.count > 42 { out.append(piece); piece = "" }
            piece.append(c)
        }
        out.append(piece)
        return out.map { "=?utf-8?B?" + Data($0.utf8).base64EncodedString() + "?=" }.joined(separator: "\r\n ")
    }
    /// A value with what is said after it, as in `text/plain; charset="utf-8"`.
    public static func parameters(_ text: String) -> (value: String, rest: [String: String]) {
        var pieces: [String] = [], now = "", isQuoted = false, isEscaped = false, depth = 0
        for c in text {
            if isEscaped { now.append(c); isEscaped = false; continue }
            if c == "\\", isQuoted { isEscaped = true; continue }
            if c == "\"" { isQuoted.toggle(); continue }
            if !isQuoted {
                if c == "(" { depth += 1; continue }
                if c == ")", depth > 0 { depth -= 1; continue }
                if depth > 0 { continue }
                if c == ";" { pieces.append(now); now = ""; continue }
            }
            now.append(c)
        }
        pieces.append(now)
        var plain: [String: String] = [:], long: [String: [(Int, Bool, String)]] = [:]
        for p in pieces.dropFirst() {
            guard let at = p.firstIndex(of: "=") else { continue }
            let name = p[..<at].trimmingCharacters(in: .whitespaces).lowercased(), value = p[p.index(after: at)...].trimmingCharacters(in: .whitespaces)
            guard name.contains("*") else { if plain[name] == nil { plain[name] = value }; continue }
            let marks = name.split(separator: "*", omittingEmptySubsequences: false), isCoded = name.hasSuffix("*")
            long[String(marks[0]), default: []].append((marks.count > 1 ? Int(marks[1]) ?? 0 : 0, isCoded, value))
        }
        for (name, all) in long {
            var charset = "utf-8", data = Data()
            for (i, (_, isCoded, value)) in all.sorted(by: { $0.0 < $1.0 }).enumerated() {
                var v = value
                if i == 0, isCoded { let q = v.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false); if q.count == 3 { if !q[0].isEmpty { charset = String(q[0]) }; v = String(q[2]) } }
                data += isCoded ? Coding.percent(Array(v.utf8)) : Data(v.utf8)
            }
            plain[name] = Charset.decode(data, hint: charset, looksInside: false)
        }
        return (pieces[0].trimmingCharacters(in: .whitespaces).lowercased(), plain.mapValues(decode))
    }
}

/// Bytes written as letters.
public enum Coding {
    private static let values: [UInt8] = {
        var t = [UInt8](repeating: 255, count: 256)
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8.enumerated() { t[Int(c)] = UInt8(i) }
        return t
    }()
    public static func base64<B: Collection>(_ d: B) -> Data where B.Element == UInt8 {
        var out = Data(), n: UInt32 = 0, bits = 0
        out.reserveCapacity(d.count * 3 / 4)
        for c in d {
            if c == 0x3d { n = 0; bits = 0; continue }
            let v = values[Int(c)]
            if v == 255 { continue }
            n = n << 6 | UInt32(v); bits += 6
            if bits >= 8 { bits -= 8; out.append(UInt8(truncatingIfNeeded: n >> UInt32(bits))) }
        }
        return out
    }
    static func hex(_ c: UInt8) -> UInt8? {
        switch c { case 0x30...0x39: c - 0x30; case 0x41...0x46: c - 0x37; case 0x61...0x66: c - 0x57; default: nil }
    }
    public static func quoted<B: RandomAccessCollection>(_ d: B, isHead: Bool = false) -> Data where B.Element == UInt8, B.Index == Int {
        var out = Data(), i = d.startIndex
        out.reserveCapacity(d.count)
        while i < d.endIndex {
            let c = d[i]
            if c == 0x5f, isHead { out.append(0x20); i += 1; continue }
            guard c == 0x3d else { out.append(c); i += 1; continue }
            if i + 2 < d.endIndex + 0, let a = hex(d[i + 1]), let b = hex(d[i + 2]) { out.append(a << 4 | b); i += 3; continue }
            // A line that goes on.
            var j = i + 1
            while j < d.endIndex, d[j] == 0x20 || d[j] == 0x09 { j += 1 }
            if j >= d.endIndex { break }
            if d[j] == 0x0d || d[j] == 0x0a { if d[j] == 0x0d, j + 1 < d.endIndex, d[j + 1] == 0x0a { j += 1 }; i = j + 1; continue }
            out.append(c); i += 1
        }
        return out
    }
    static func percent(_ d: [UInt8]) -> Data {
        var out = Data(), i = 0
        while i < d.count {
            if d[i] == 0x25, i + 2 < d.count, let a = hex(d[i + 1]), let b = hex(d[i + 2]) { out.append(a << 4 | b); i += 3 } else { out.append(d[i]); i += 1 }
        }
        return out
    }
    /// Text for the way, in lines that are short enough.
    public static func toQuoted(_ text: String) -> String {
        var out = "", lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        while let line = lines.popFirst() {
            var now = "", bytes = Array(line.utf8)[...]
            while let b = bytes.popFirst() {
                let isLast = bytes.isEmpty
                let piece = b == 0x3d || b > 0x7e || b < 0x20 && b != 9 || isLast && (b == 0x20 || b == 9) || now.isEmpty && (b == 0x2e || b == 0x46) ? String(format: "=%02X", b) : String(UnicodeScalar(b))
                if now.utf8.count + piece.utf8.count > 75 { out += now + "=\r\n"; now = "" }
                now += piece
            }
            out += now + (lines.isEmpty ? "" : "\r\n")
        }
        return out
    }
    public static func toBase64(_ data: Data) -> String {
        let all = Array(data.base64EncodedData())
        var out = ""
        out.reserveCapacity(all.count * 78 / 76 + 2)
        for at in stride(from: 0, to: all.count, by: 76) { out += String(decoding: all[at..<min(all.count, at + 76)], as: UTF8.self) + "\r\n" }
        return out
    }
}

/// Somebody who writes or is written to.
public struct Address: Codable, Hashable, Sendable {
    public var name: String, email: String
    public init(name: String = "", email: String) { (self.name, self.email) = (name, email) }
    /// What to call them.
    public var title: String { name.isEmpty ? email : name }
    /// As one would type it.
    public var text: String {
        guard !name.isEmpty, name != email else { return email }
        let isPlain = name.allSatisfy { $0.isLetter || $0.isNumber || " -'’".contains($0) }
        return (isPlain ? name : "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"") + " <\(email)>"
    }
    /// For the head of a message.
    var head: String {
        guard !name.isEmpty, name != email else { return email }
        return (name.utf8.allSatisfy { $0 < 0x7f && $0 >= 0x20 } ? "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" : HeadWords.encode(name)) + " <\(email)>"
    }
    /// One that mail can be sent to.
    public var isValid: Bool {
        let p = email.split(separator: "@", omittingEmptySubsequences: false)
        guard p.count == 2, !p[0].isEmpty, !p[1].isEmpty, !p[1].hasPrefix("."), !p[1].hasSuffix("."), !p[1].contains("..") else { return false }
        return email.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7f && !"<>,;:\"()[]\\".unicodeScalars.contains($0) }
    }
    public static func == (a: Address, b: Address) -> Bool { a.email.lowercased() == b.email.lowercased() && a.name == b.name }
    public func hash(into h: inout Hasher) { h.combine(email.lowercased()); h.combine(name) }

    /// From a line such as `Jane <jane@example.org>, "Doe, John" <john@example.org>`.
    public static func list(_ text: String) -> [Address] {
        var out: [Address] = [], name = "", email: String?, isQuoted = false, isEscaped = false, depth = 0, inside = false, comment = ""
        func end() {
            var n = HeadWords.decode(name).trimmingCharacters(in: .whitespacesAndNewlines)
            var e = (email ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if email == nil { e = n; n = HeadWords.decode(comment).trimmingCharacters(in: .whitespaces) }
            if e.hasPrefix("mailto:") { e = String(e.dropFirst(7)) }
            if n.count > 1, n.first == "'", n.last == "'" { n = String(n.dropFirst().dropLast()) }
            // Control characters and the like would only mislead.
            n = String(n.unicodeScalars.filter { $0.value >= 0x20 && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value) })
            if !e.isEmpty { out.append(Address(name: n == e ? "" : n, email: e.filter { !$0.isWhitespace })) }
            (name, email, comment) = ("", nil, "")
        }
        for c in text {
            if isEscaped { if depth > 0 { comment.append(c) } else { name.append(c) }; isEscaped = false; continue }
            if c == "\\", isQuoted || depth > 0 { isEscaped = true; continue }
            if isQuoted { if c == "\"" { isQuoted = false } else { name.append(c) }; continue }
            if inside { if c == ">" { inside = false } else { email!.append(c) }; continue }
            if depth > 0 { if c == ")" { depth -= 1 } else if c == "(" { depth += 1 } else { comment.append(c) }; continue }
            switch c {
            case "\"": isQuoted = true
            case "(": depth = 1
            case "<": inside = true; email = ""
            case ",", ";": end()
            // The name of a group says nothing about those in it.
            case ":" where !name.contains("@") && !name.lowercased().hasSuffix("mailto"): name = ""
            case "\n", "\r", "\r\n", "\t": name.append(" ")
            default: name.append(c)
            }
        }
        end()
        return out
    }
}

/// “Re:” and “Fwd:” in many languages.
public enum Subject {
    private static let marks: Set<String> = ["re", "aw", "antw", "sv", "vs", "ref", "res", "rif", "odp", "ynt", "fwd", "fw", "wg", "tr", "rv", "enc", "vl", "vb", "doorst", "i"]
    /// Without any of them.
    public static func base(_ subject: String) -> String {
        var s = Substring(subject).drop(while: \.isWhitespace)
        while let at = s.firstIndex(of: ":"), s.distance(from: s.startIndex, to: at) < 12 {
            let word = s[..<at].lowercased().prefix { $0.isLetter }
            let rest = s[..<at].dropFirst(word.count)
            guard marks.contains(String(word)), word != "i" || rest.isEmpty, rest.allSatisfy({ $0.isNumber || "[]()^ ".contains($0) }) else { break }
            s = s[s.index(after: at)...].drop(while: \.isWhitespace)
        }
        return String(s)
    }
    public static func isAnswer(_ subject: String) -> Bool { base(subject).count < subject.trimmingCharacters(in: .whitespaces).count }
}
